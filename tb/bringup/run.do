vlib work
vlog -f src_files.list +define+SIM
vsim -voptargs=+acc work.cmac_bringup_tb +seed=1 +pkts=400
## other builds: add -GMULT_ARCH=1 and/or -GCPLX_ONLY=1;  more traffic: +pkts=2000;  MAX_LEN packets: +long
run -all
