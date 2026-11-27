# =============================================================================
# cov_exclusions.do - apply the reviewed code-coverage exclusions to a merged UCDB
#
#   do cov_exclusions.do                       uses cmac_merged.ucdb
#   do cov_exclusions.do <merged.ucdb>         any merged database
#
# Output: cmac_final.ucdb  (merged + exclusions, comments stored in the UCDB)
#         cmac_merged.txt  (vcover report -details -annotate of cmac_final.ucdb;
#                           every excluded item is listed with its comment)
#
# regress.do calls this file after the merge. It can also be run on its own on an
# existing cmac_merged.ucdb: no simulation is needed to apply exclusions.
#
# Rule (docs/coverage_exclusions.md): exclude only what cannot happen in any build,
# or what the spec says has no function. "Hard to hit" is not a reason: reachable
# holes get stimulus instead. Each entry below says why the item cannot be reached.
#
# IDs X-1, X-8 are the ones predicted in docs/coverage_exclusions.md; X-9 .. X-17 and
# W-1 were found in the merged 4-build report of 2026-11-25.
#
# Reachable holes that were NOT excluded, closed with stimulus instead (needs a rerun):
#   - g_field[2]/u_round expressions, cmac_round.sv lines 63-64 (exact ties, HALF_EVEN with
#     even q, HALF_AWAY positive): cmac_directed_sequence::rounding() now forces REAL4 on
#     every 4th SHIFT and field0_beat copies the tie into all four fields.
#   - u_csr rdata_d / s_axi_rdata bits 15 and 17: only BEAT_CNT drives them, and the counters
#     were never read while they were large. cmac_test phase 11 now reads them during the
#     long packets.
# =============================================================================
quietly set ucdb_in cmac_merged.ucdb
if {$argc > 0} { quietly set ucdb_in $1 }
if {![file exists $ucdb_in]} {
    echo "cov_exclusions.do: $ucdb_in not found - run regress.do first"
    return
}

vsim -viewcov $ucdb_in

quietly set ::excl_ok   0
quietly set ::excl_fail {}

# One exclusion; a command that this Questa version rejects is reported, not fatal.
# {*} hands every argument over unchanged, so paths with [] need no extra quoting.
proc excl {args} {
    if {[catch {coverage exclude {*}$args} msg]} {
        lappend ::excl_fail "coverage exclude $args\n      -> $msg"
    } else {
        incr ::excl_ok
    }
}
# Toggle exclusion of bits lo..hi of a vector, one bit at a time
proc excl_bits {scope node lo hi comment} {
    for {set b $lo} {$b <= $hi} {incr b} {
        excl -scope $scope -togglenode "${node}\[$b\]" -comment $comment
    }
}
# Toggle exclusion of a list of single bits of a vector
proc excl_bitlist {scope node bits comment} {
    foreach b $bits {
        excl -scope $scope -togglenode "${node}\[$b\]" -comment $comment
    }
}
proc excl_node {scope node comment} {
    excl -scope $scope -togglenode $node -comment $comment
}

quietly set TOP  /tb_top/DUT
quietly set CSR  /tb_top/DUT/u_csr
quietly set RTR  /tb_top/DUT/u_router
quietly set L0   {/tb_top/DUT/g_lane[0]/g_on/u_lane}
quietly set L3   {/tb_top/DUT/g_lane[3]/g_on/u_lane}

# -----------------------------------------------------------------------------
# Expression / branch
# -----------------------------------------------------------------------------
# X-9  cmac_top.sv 395-399, p_lane3_idle (SIMD-3M only, `ifdef SIM). This is the
#      expression of an assertion, not design logic. The 9 missing FEC rows need
#      sN_en[3] = 1 for a complex beat, which is exactly what a_lane3_idle proves
#      never happens (0 failures). Unreachable by design.
excl -scope $TOP -linerange 395-399 -code e \
     -comment {X-9 SVA-only expression (p_lane3_idle): missing rows are the forbidden state a_lane3_idle checks}

# X-10 cmac_lane.sv 62, lane 0, branch item 1 = the "sub1 ?" (D - A) arm of the
#      pre-adder. Questa folds the constant `if (USE_PREADD)`; the two bins on this
#      line are the ternary. cmac_router never sets sub[0] (L0 = br*(ar+ai) always
#      adds, router line 55), so lane 0 never subtracts. Lanes 1 and 2 cover both arms.
#      If this Questa version has no -item, the whole line is excluded in lane 0 only;
#      its other arm (D + A) is hit on every 3M beat, so nothing reachable is hidden.
if {[catch {coverage exclude -scope $L0 -linerange 62 -item b 1 \
            -comment {X-10 lane 0 never subtracts: cmac_router ties sub[0] = 0 (L0 = br*(ar+ai))}}]} {
    excl -scope $L0 -linerange 62 -code b \
         -comment {X-10 lane 0 never subtracts: cmac_router ties sub[0] = 0 (whole line, -item not supported)}
} else {
    incr ::excl_ok
}

# -----------------------------------------------------------------------------
# Toggle: constants by construction
# -----------------------------------------------------------------------------
# X-1  unused_prot = ^{awprot, arprot}: a lint sink for inputs the spec ignores (4.1);
#      the testbench drives prot = 0 as a real master usually does. No function.
excl_node $TOP unused_prot {X-1 lint sink for the ignored AxPROT inputs (spec 4.1)}

# X-11 m_axis_tlast is tied to 1: every result is a one-beat packet (IF-02)
excl_node $TOP m_axis_tlast {X-11 tied to 1, one-beat result packets (IF-02)}

# X-12 inflight / inflight_d bit 4: inflight counts TLAST beats in S0..S7, at most 8
#      (p_inflight_consistent sums 8 terms), so bit 4 (value 16) cannot be set
excl_node $TOP {inflight[4]}   {X-12 inflight <= 8 (one TLAST per stage S0..S7)}
excl_node $TOP {inflight_d[4]} {X-12 inflight <= 8 (one TLAST per stage S0..S7)}

# X-13 lane enables 0..2 are constant 1: cmac_router only ever idles lane 3 (line 71)
foreach s {s0_en s1_en s2_en s3_en} {
    excl_bits $TOP $s 0 2 {X-13 constant 1: only lane 3 is ever idled}
}
excl_bits $RTR lane_en 0 2 {X-13 constant 1: only lane 3 is ever idled}

# X-14 lane 3 A operand and lane 0 / lane 3 subtract controls are constant 0:
#      in 4M lanes A = 0 (spec 12.3, X-7), lane 3 never pre-adds (X-8), and only
#      lanes 1 and 2 subtract (router lines 67, 69)
excl_bits $TOP {r_a[3]} 0 15 {X-14 lane 3 A operand is always 0 (spec 12.3)}
excl_bits $RTR {a[3]}   0 15 {X-14 lane 3 A operand is always 0 (spec 12.3)}
excl_bitlist $TOP r_sub {0 3} {X-14 only lanes 1 and 2 ever subtract}
excl_bitlist $RTR sub   {0 3} {X-14 only lanes 1 and 2 ever subtract}

# X-8  lane 3 never pre-adds: its A input register and subtract flag never change
excl_bits $L3 a1  0 15 {X-8 lane 3 never pre-adds (spec 12.3)}
excl_bits $L3 a1x 0 16 {X-8 lane 3 never pre-adds (spec 12.3)}
excl_node $L3 sub1     {X-8 lane 3 never pre-adds (spec 12.3)}
excl_node $L0 sub1     {X-14 lane 0 never subtracts (router sub[0] = 0)}

# X-15 cmac_round masks: SHIFT is clamped to 51 (SHIFT_CLAMP), so half_mask =
#      1 << (s-1) reaches bit 50 at most and low_mask = half_mask - 1 bit 49 at most
for {set f 0} {$f < 4} {incr f} {
    quietly set R "/tb_top/DUT/g_field\[$f\]/u_round"
    excl_node $R {half_mask[51]} {X-15 SHIFT <= 51: half_mask stops at bit 50}
    excl_bits $R low_mask 50 51  {X-15 SHIFT <= 51: low_mask stops at bit 49}
}

# X-16 BRESP[0] / RRESP[0]: the CSR answers only OKAY (00) or SLVERR (10); EXOKAY and
#      DECERR (bit 0 = 1) are never generated (spec 4.1, RG-04)
foreach sc [list $TOP $CSR] {
    excl_node $sc {s_axi_bresp[0]} {X-16 only OKAY / SLVERR responses, bit 0 is always 0}
    excl_node $sc {s_axi_rresp[0]} {X-16 only OKAY / SLVERR responses, bit 0 is always 0}
}

# X-17 the SVA checker module (cmac_SVA, instance cmac_assertions) is verification
#      code inside the DUT scope; its toggles are not design coverage. Its assertions
#      and cover directives are NOT excluded (-code t only).
excl -scope /tb_top/DUT/cmac_assertions -code t \
     -comment {X-17 SVA checker module: verification code, toggles not design coverage}

# -----------------------------------------------------------------------------
# Toggle: waiver (reachable in principle, not in simulation time)
# -----------------------------------------------------------------------------
# W-1  BEAT_CNT and RESULT_CNT are 32-bit counters with no clear (spec 10). One
#      regression reaches ~2^20 beats and ~2^13 results between resets; setting
#      bit 31 needs 2^31 beats. Each counter is one incrementer whose lower bits
#      toggle and whose every read is checked exactly by the scoreboard. RDATA bits
#      20, 21, 23, 26, 27, 29, 31 are 0 in ID, HWCFG, CFG and STATUS for every build,
#      so only these counter bits could drive them.
#      Bits 15 and 17 are deliberately NOT waived (see the header).
excl_bits $CSR beat_cnt   20 31 {W-1 counter bits above 2^20 beats: unreachable in simulation time}
excl_bits $CSR result_cnt 13 31 {W-1 counter bits above 2^13 results: unreachable in simulation time}
foreach sc [list $TOP $CSR] {
    if {$sc eq $CSR} {
        excl_bitlist $sc rdata_d {20 21 23 26 27 29 31} {W-1 RDATA bit driven only by counter bits >= 20}
    }
    excl_bitlist $sc s_axi_rdata {20 21 23 26 27 29 31} {W-1 RDATA bit driven only by counter bits >= 20}
}

# -----------------------------------------------------------------------------
coverage save cmac_final.ucdb
quit -sim

vcover report cmac_final.ucdb -details -annotate -output cmac_merged.txt

echo "================ coverage exclusions ================"
echo "applied: $::excl_ok"
if {[llength $::excl_fail] > 0} {
    echo "FAILED:  [llength $::excl_fail]  (check the syntax with: coverage exclude -help)"
    foreach f $::excl_fail { echo "  $f" }
} else {
    echo "failed:  0"
}
echo "report with exclusions: cmac_merged.txt  (database: cmac_final.ucdb)"
