vlib work
vlog -f src_files.list +define+SIM +cover -covercells
vsim -sv_lib cmac_model -voptargs=+acc work.tb_top -classdebug -uvmcontrol=all -cover
## other builds: add -GMULT_ARCH=1 (SIMD-3M), -GCPLX_ONLY=1 (CPLX-4M), or both (CPLX-3M) to the vsim line
do wave.do
run -all
wave zoom range 0ns 2000ns
coverage save cmac.ucdb -onexit
## vcover report cmac.ucdb -details -annotate -output cmac.txt