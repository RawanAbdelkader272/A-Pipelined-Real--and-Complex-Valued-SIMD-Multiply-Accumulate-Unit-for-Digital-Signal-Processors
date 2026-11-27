# =============================================================================
# vivado_ooc.tcl - out-of-context synthesis + implementation of CMAC (PPA)
#
# Linux:   ./run_vivado.sh [build ...]      Windows: run_vivado.bat [build ...]
#          (either one works from any folder)
# Vivado Tcl Shell, in this folder:
#   vivado -mode batch -source vivado_ooc.tcl                         all four builds
#   vivado -mode batch -source vivado_ooc.tcl -tclargs simd3m cplx3m  only these
#
# Builds: simd4m | simd3m | cplx4m | cplx3m
# Part:   xczu7ev-ffvc1156-2-e (ZCU104)      Clock: aclk, 3.333 ns (300 MHz)
#
# Output: out/<build>/   reports (*.rpt), checkpoints (*.dcp), result.tcl
#         out/ppa_summary.md   one row per build that has a result.tcl, so a
#         out/ppa_summary.csv  single-build rerun keeps the other rows
#
# Columns:
#   DSP48E2      DSPs used (report_utilization "DSPs")
#   M+P regs     DSPs with MREG = 1 and PREG = 1 after synthesis: the multiplier
#                and the accumulator loop are inside the DSP (IM-01, spec C-3)
#   LUT / LUTRAM / FF / BRAM / Latch   report_utilization after route
#   WNS / WHS    worst setup / hold slack after route (both >= 0: timing met)
#   Fmax         1000 / (3.333 - WNS)
#   Dynamic / Total power   report_power, vectorless (default toggle rate 12.5 %,
#                static probability 0.5). Device static power is that of the whole
#                XCZU7EV, so compare builds on the dynamic number.
#
# RTL is read from ../rtl/cmac.f (paths relative to the CMAC_sim root), so the
# script works from any working directory as long as syn/ and rtl/ stay side by side.
# =============================================================================
set ::CMAC_SYN_DIR [file dirname [file normalize [info script]]]
set ::CMAC_ROOT    [file normalize [file join $::CMAC_SYN_DIR ..]]
set ::CMAC_PART    xczu7ev-ffvc1156-2-e
set ::CMAC_PERIOD  3.333
set ::CMAC_BUILDS  {simd4m simd3m cplx4m cplx3m}

# RTL files in compile order, from rtl/cmac.f (// comments and blank lines skipped)
proc cmac_rtl_files {} {
  set f [file join $::CMAC_ROOT rtl cmac.f]
  set files {}
  if {[file exists $f]} {
    set fh [open $f r]
    foreach line [split [read $fh] "\n"] {
      set line [string trim $line]
      if {$line eq "" || [string match "//*" $line] || [string match "#*" $line]} { continue }
      lappend files [file join $::CMAC_ROOT $line]
    }
    close $fh
  }
  if {[llength $files] == 0} {
    foreach m {cmac_pkg cmac_lane cmac_router cmac_combine cmac_round cmac_fifo cmac_csr cmac_top} {
      lappend files [file join $::CMAC_ROOT rtl $m.sv]
    }
  }
  foreach p $files {
    if {![file exists $p]} { error "RTL file not found: $p" }
  }
  return $files
}

# first number after "| <label> |" in a Vivado table, or "?"
proc cmac_table_value {text label} {
  set v ?
  regexp "\\|\\s*${label}\\s*\\|\\s*(\[0-9.\]+)" $text -> v
  return $v
}

proc cmac_slack {kind} {
  set p [get_timing_paths -delay_type $kind -max_paths 1 -nworst 1]
  if {[llength $p] == 0} { return ? }
  return [get_property SLACK $p]
}

proc cmac_ooc {build} {
  set part   $::CMAC_PART
  set period $::CMAC_PERIOD
  switch -- $build {
    simd4m  { set ma 0; set co 0 }
    simd3m  { set ma 1; set co 0 }
    cplx4m  { set ma 0; set co 1 }
    cplx3m  { set ma 1; set co 1 }
    default { error "unknown build '$build' (use: $::CMAC_BUILDS)" }
  }
  set out [file join $::CMAC_SYN_DIR out $build]
  file mkdir $out
  file delete -force [file join $out result.tcl]
  puts "================ CMAC $build: MULT_ARCH=$ma CPLX_ONLY=$co ================"

  create_project -in_memory -part $part
  read_verilog -sv [cmac_rtl_files]
  read_xdc -mode out_of_context [file join $::CMAC_SYN_DIR cmac_ooc.xdc]

  # ---------------- synthesis ----------------
  # Keep the hierarchy so utilization can be read per lane
  synth_design -top cmac_top -part $part -mode out_of_context \
               -generic MULT_ARCH=$ma -generic CPLX_ONLY=1'b$co \
               -flatten_hierarchy rebuilt
  write_checkpoint -force $out/post_synth.dcp
  report_utilization              -file $out/utilization_synth.rpt
  report_utilization -hierarchical -file $out/utilization_synth_hier.rpt

  # IM-01 / spec C-3: what did each DSP48E2 absorb?
  set dsps   [get_cells -hier -quiet -filter {REF_NAME == DSP48E2}]
  set mp_ok  0
  set fh [open $out/dsp_cells.rpt w]
  puts $fh "DSP48E2 cells after synthesis and their pipeline register settings ($build)"
  puts $fh "IM-01 expects MREG=1 and PREG=1 on every lane DSP; 3M lanes 0..2 also use the pre-adder (ADREG=1)"
  puts $fh ""
  foreach c $dsps {
    set props {}
    foreach p {AREG BREG DREG ADREG MREG PREG INMODEREG OPMODEREG AMULTSEL PREADDINSEL USE_MULT} {
      if {[catch {lappend props "$p=[get_property $p $c]"}]} { lappend props "$p=?" }
    }
    if {[get_property MREG $c] == 1 && [get_property PREG $c] == 1} { incr mp_ok }
    puts $fh "$c : [join $props {  }]"
  }
  puts $fh ""
  puts $fh "DSP48E2 with MREG=1 and PREG=1: $mp_ok of [llength $dsps]"
  close $fh

  # ---------------- implementation ----------------
  opt_design
  place_design
  phys_opt_design
  route_design
  if {[cmac_slack max] ne "?" && [cmac_slack max] < 0} {
    puts "CMAC $build: WNS < 0 after route, running post-route phys_opt_design"
    phys_opt_design
  }
  write_checkpoint -force $out/post_route.dcp

  report_timing_summary -max_paths 10 -report_unconstrained -file $out/timing_summary.rpt
  report_utilization               -file $out/utilization.rpt
  report_utilization -hierarchical -file $out/utilization_hier.rpt
  report_methodology -file $out/methodology.rpt
  report_drc         -file $out/drc.rpt
  # optional extras: a Vivado version without these options only loses the extra report
  if {[catch {report_design_analysis -logic_level_distribution -file $out/logic_levels.rpt} e]} {
    puts "CMAC $build: logic_levels.rpt skipped ($e)"
  }

  # vectorless power, the defaults written out so the run is reproducible
  if {[catch {set_switching_activity -default_toggle_rate 12.5 -default_static_probability 0.5} e]} {
    puts "CMAC $build: set_switching_activity skipped, Vivado defaults used ($e)"
  }
  report_power -file $out/power.rpt
  if {[catch {report_power -hierarchical_depth 3 -file $out/power_hier.rpt} e]} {
    puts "CMAC $build: power_hier.rpt skipped ($e)"
  }

  # ---------------- numbers for the PPA table ----------------
  set wns [cmac_slack max]
  set whs [cmac_slack min]
  if {$wns eq "?"} { set fmax ? } else { set fmax [format "%.1f" [expr {1000.0 / ($period - $wns)}]] }

  set util [report_utilization -return_string]
  set pwr  [report_power -return_string]
  set r [dict create \
    build   $build \
    dsp     [cmac_table_value $util {DSPs}] \
    dsp_mp  "$mp_ok/[llength $dsps]" \
    lut     [cmac_table_value $util {CLB LUTs\*?}] \
    lutram  [cmac_table_value $util {LUT as Memory}] \
    ff      [cmac_table_value $util {CLB Registers}] \
    bram    [cmac_table_value $util {Block RAM Tile}] \
    latch   [cmac_table_value $util {Register as Latch}] \
    wns     [expr {$wns eq "?" ? "?" : [format %.3f $wns]}] \
    whs     [expr {$whs eq "?" ? "?" : [format %.3f $whs]}] \
    fmax    $fmax \
    pdyn    [cmac_table_value $pwr {Dynamic \(W\)}] \
    ptot    [cmac_table_value $pwr {Total On-Chip Power \(W\)}] \
    vivado  [version -short] \
    date    [clock format [clock seconds] -format {%Y-%m-%d %H:%M}]]

  set fh [open [file join $out result.tcl] w]
  puts $fh [list set result $r]
  close $fh
  puts "CMAC $build: [dict get $r dsp] DSP ([dict get $r dsp_mp] with M+P regs), [dict get $r lut] LUT,\
        [dict get $r ff] FF, WNS [dict get $r wns] ns, WHS [dict get $r whs] ns, Fmax [dict get $r fmax] MHz,\
        dynamic [dict get $r pdyn] W"
  close_project
}

# ---------------- summary of every build that has a result ----------------
proc cmac_summary {} {
  set out [file join $::CMAC_SYN_DIR out]
  file mkdir $out
  set md  [open [file join $out ppa_summary.md] w]
  set csv [open [file join $out ppa_summary.csv] w]
  puts $md "CMAC out-of-context PPA, part $::CMAC_PART, clock $::CMAC_PERIOD ns (300 MHz)."
  puts $md "Power is vectorless (12.5 % toggle rate); compare builds on dynamic power."
  puts $md ""
  puts $md "| Build | DSP48E2 | DSP with M+P regs | LUT | LUTRAM | FF | BRAM | Latch | WNS (ns) | WHS (ns) | Fmax (MHz) | Dynamic (W) | Total (W) | Vivado | Date |"
  puts $md "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"
  set keys {build dsp dsp_mp lut lutram ff bram latch wns whs fmax pdyn ptot vivado date}
  puts $csv [join $keys ,]
  foreach b $::CMAC_BUILDS {
    set f [file join $out $b result.tcl]
    if {![file exists $f]} {
      if {[info exists ::cmac_failed($b)]} {
        puts $md "| $b | failed: see out/vivado.log | | | | | | | | | | | | | |"
      }
      continue
    }
    source $f
    set row {}
    foreach k $keys { lappend row [dict get $result $k] }
    puts $md "| [join $row { | }] |"
    puts $csv [join $row ,]
  }
  close $md
  close $csv
  puts "PPA summary: [file join $out ppa_summary.md] (and .csv)"
}

# ---------------- run: the builds from -tclargs, or all four ----------------
set builds $::CMAC_BUILDS
if {[info exists argv] && [llength $argv] > 0} { set builds $argv }
foreach b $builds {
  if {[catch {cmac_ooc $b} err]} {
    puts "CMAC $b FAILED: $err"
    set ::cmac_failed($b) 1
    catch {close_project}
  }
}
cmac_summary
