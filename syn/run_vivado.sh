#!/usr/bin/env bash
# =============================================================================
# run_vivado.sh - CMAC out-of-context PPA runs on Linux (Vivado batch mode)
#
#   ./run_vivado.sh                  all four builds: simd4m simd3m cplx4m cplx3m
#   ./run_vivado.sh simd3m cplx3m    only the builds named
#
# Results: out/ppa_summary.md, out/ppa_summary.csv, out/<build>/*.rpt
# Log:     out/vivado.log
# Needs vivado on the PATH: source Vivado's settings64.sh first, for example
#   source /tools/Xilinx/Vivado/<version>/settings64.sh
# =============================================================================
set -euo pipefail

# run from this folder, so .Xil/ and the Vivado scratch files land in syn/
cd "$(dirname "$(readlink -f "$0")")"

if ! command -v vivado >/dev/null 2>&1; then
    echo "vivado is not on the PATH. Source Vivado's settings script first, for example:"
    echo "    source /tools/Xilinx/Vivado/<version>/settings64.sh"
    exit 1
fi

mkdir -p out

if [ "$#" -eq 0 ]; then
    vivado -mode batch -nojournal -log out/vivado.log -source vivado_ooc.tcl
else
    vivado -mode batch -nojournal -log out/vivado.log -source vivado_ooc.tcl -tclargs "$@"
fi

echo
if [ -f out/ppa_summary.md ]; then cat out/ppa_summary.md; fi
