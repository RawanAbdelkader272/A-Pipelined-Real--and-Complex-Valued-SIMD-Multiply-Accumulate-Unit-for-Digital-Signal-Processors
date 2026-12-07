# =============================================================================
# regress.do - run cmac_test on the four builds, merge the coverage, apply the
# reviewed exclusions, write one report
#
# Recommended (no GUI, avoids the vish crash seen on 2026-11-25): regress.bat
# From the QuestaSim transcript, in this folder:
#   do regress.do                      all four builds: SIMD-4M, SIMD-3M, CPLX-4M, CPLX-3M
#   do regress.do simd4m simd3m        only the builds named (the merge still uses
#                                      every <build>.ucdb present - see the dates printed)
#
# Output per build:  <build>.ucdb, <build>.log
# Merged:            cmac_merged.ucdb (raw merge)
#                    cmac_final.ucdb  (merge + exclusions, cov_exclusions.do)
#                    cmac_merged.txt  (vcover report -details -annotate of cmac_final.ucdb)
# run.do stays the single-build flow with waveforms.
# =============================================================================
quietly set all_builds {simd4m simd3m cplx4m cplx3m}
quietly set builds $all_builds
if {$argc > 0} {
    quietly set builds {}
    for {set i 1} {$i <= $argc} {incr i} {
        quietly set b [set $i]
        if {[lsearch -exact $all_builds $b] < 0} {
            echo "regress.do: unknown build '$b' (use: $all_builds)"
            return
        }
        lappend builds $b
    }
}
quietly array set gen {
    simd4m {}
    simd3m {-GMULT_ARCH=1}
    cplx4m {-GCPLX_ONLY=1}
    cplx3m {-GMULT_ARCH=1 -GCPLX_ONLY=1}
}

vlib work
vlog -f src_files.list +define+SIM +cover -covercells

foreach b $builds {
    echo "================ CMAC regression: $b ================"
    eval vsim $gen($b) -sv_lib cmac_model work.tb_top -classdebug -uvmcontrol=all -coverage -onfinish stop -l $b.log
    run -all
    coverage save $b.ucdb
    quit -sim
}

# merge every build that has a database, so a partial rerun still gives a 4-build report
quietly set ucdbs {}
foreach b $all_builds {
    if {[file exists $b.ucdb]} { lappend ucdbs $b.ucdb }
}
eval vcover merge cmac_merged.ucdb $ucdbs

# exclusions + final report (cmac_merged.txt)
do cov_exclusions.do cmac_merged.ucdb

# pass/fail per build, from the UVM report summary at the end of each log
echo "================ CMAC regression summary ================"
foreach b $all_builds {
    quietly set nerr ?
    quietly set nfat ?
    quietly set when "no database"
    if {![catch {open $b.log r} fh]} {
        quietly set txt [read $fh]
        close $fh
        regexp {UVM_ERROR\s*:\s*(\d+)} $txt -> nerr
        regexp {UVM_FATAL\s*:\s*(\d+)} $txt -> nfat
    }
    if {[file exists $b.ucdb]} {
        quietly set when [clock format [file mtime $b.ucdb] -format {%Y-%m-%d %H:%M}]
    }
    quietly set ran [expr {[lsearch -exact $builds $b] >= 0 ? "ran now" : "reused"}]
    echo [format "%-8s  UVM_ERROR = %s  UVM_FATAL = %s   ucdb %s (%s)" $b $nerr $nfat $when $ran]
}
echo "merged coverage report (with exclusions): cmac_merged.txt"
