# =============================================================================
# finish_cplx3m.do - Run only the 4th build (CPLX-3M) and merge all 4 UCDBs
# =============================================================================

# Run only CPLX-3M (since simd4m, simd3m, and cplx4m already passed)
echo "================ CMAC regression: cplx3m ================"
vsim -GMULT_ARCH=1 -GCPLX_ONLY=1 -sv_lib cmac_model work.tb_top -classdebug -uvmcontrol=all -coverage -onfinish stop -l cplx3m.log
run -all
coverage save cplx3m.ucdb
quit -sim

# Merge all 4 builds into one UCDB and generate the detailed report
echo "================ Merging all 4 UCDBs ================"
vcover merge cmac_merged.ucdb simd4m.ucdb simd3m.ucdb cplx4m.ucdb cplx3m.ucdb
vcover report cmac_merged.ucdb -details -annotate -output cmac_merged.txt

# Print pass/fail summary across all 4 builds
echo "================ CMAC regression summary ================"
foreach b {simd4m simd3m cplx4m cplx3m} {
    quietly set nerr ?
    quietly set nfat ?
    if {![catch {open $b.log r} fh]} {
        quietly set txt [read $fh]
        close $fh
        regexp {UVM_ERROR\s*:\s*(\d+)} $txt -> nerr
        regexp {UVM_FATAL\s*:\s*(\d+)} $txt -> nfat
    }
    echo [format "%-8s  UVM_ERROR = %s  UVM_FATAL = %s" $b $nerr $nfat]
}
echo "merged coverage report: cmac_merged.txt"