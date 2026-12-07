# wave.do - CMAC (streams, registers, pipeline, assertions)
# open the Wave window first (it may not exist yet)
view wave
catch {delete wave *}

# ---- clock and reset ----
add wave -noupdate -divider {CLOCK / RESET}
add wave -noupdate -label clk     -color Gray70 /tb_top/cmacif/clk
add wave -noupdate -label aresetn -color Orange /tb_top/cmacif/aresetn

# ---- operands in (what the driver applies) ----
add wave -noupdate -divider {OPERANDS IN (s_axis)}
add wave -noupdate -label s_tvalid -color Yellow /tb_top/cmacif/s_tvalid
add wave -noupdate -label s_tready -color Cyan   /tb_top/cmacif/s_tready
add wave -noupdate -label s_tlast  -color Yellow /tb_top/cmacif/s_tlast
add wave -noupdate -label s_tdata  -radix hexadecimal /tb_top/cmacif/s_tdata

# ---- results out vs golden model ----
add wave -noupdate -divider {RESULTS OUT (m_axis) / GOLDEN MODEL}
add wave -noupdate -label m_tvalid    -color Cyan  /tb_top/cmacif/m_tvalid
add wave -noupdate -label m_tready    -color Yellow /tb_top/cmacif/m_tready
add wave -noupdate -label m_tdata     -color Cyan  -radix hexadecimal /tb_top/cmacif/m_tdata
add wave -noupdate -label m_tdata_ref -color Green -radix hexadecimal /tb_top/cmacif/m_tdata_ref
add wave -noupdate -label m_tuser     -color Cyan  -radix binary /tb_top/cmacif/m_tuser
add wave -noupdate -label m_tuser_ref -color Green -radix binary /tb_top/cmacif/m_tuser_ref
add wave -noupdate -label MISMATCH    -color Red   /tb_top/cmacif/mismatch

# ---- registers (AXI4-Lite) ----
add wave -noupdate -divider {REGISTERS (s_axi)}
add wave -noupdate -label awvalid /tb_top/csrif/awvalid
add wave -noupdate -label awready /tb_top/csrif/awready
add wave -noupdate -label awaddr  -radix hexadecimal /tb_top/csrif/awaddr
add wave -noupdate -label wvalid  /tb_top/csrif/wvalid
add wave -noupdate -label wready  /tb_top/csrif/wready
add wave -noupdate -label wdata   -radix hexadecimal /tb_top/csrif/wdata
add wave -noupdate -label wstrb   -radix binary /tb_top/csrif/wstrb
add wave -noupdate -label bvalid  /tb_top/csrif/bvalid
add wave -noupdate -label bready  /tb_top/csrif/bready
add wave -noupdate -label bresp   /tb_top/csrif/bresp
add wave -noupdate -label arvalid /tb_top/csrif/arvalid
add wave -noupdate -label arready /tb_top/csrif/arready
add wave -noupdate -label araddr  -radix hexadecimal /tb_top/csrif/araddr
add wave -noupdate -label rvalid  /tb_top/csrif/rvalid
add wave -noupdate -label rready  /tb_top/csrif/rready
add wave -noupdate -label rdata   -radix hexadecimal /tb_top/csrif/rdata
add wave -noupdate -label rresp   /tb_top/csrif/rresp
add wave -noupdate -label CFG /tb_top/DUT/u_csr/cfg
add wave -noupdate -label STATUS_ovf     /tb_top/DUT/u_csr/status_ovf
add wave -noupdate -label STATUS_len_err /tb_top/DUT/u_csr/status_len_err

# ---- pipeline internals ----
add wave -noupdate -divider {PIPELINE}
add wave -noupdate -label s0_v       /tb_top/DUT/s0_v
add wave -noupdate -label packet_cfg /tb_top/DUT/s0_cfg
add wave -noupdate -label packet_mode /tb_top/DUT/u_router/mode
add wave -noupdate -label s4_v       /tb_top/DUT/s4_v
add wave -noupdate -label s5_v       /tb_top/DUT/s5_v
add wave -noupdate -label s7_v       /tb_top/DUT/s7_v
add wave -noupdate -label lane_p     -radix decimal  /tb_top/DUT/lane_p
add wave -noupdate -label inflight   -radix unsigned /tb_top/DUT/inflight
add wave -noupdate -label fifo_count -radix unsigned /tb_top/DUT/fifo_count

# ---- pin assertions (cmac_SVA, bound in tb_top) ----
add wave -noupdate -divider {PIN ASSERTIONS}
add wave -label a_reset_outputs_low    /tb_top/DUT/cmac_assertions/a_reset_outputs_low
add wave -label a_ready_after_reset    /tb_top/DUT/cmac_assertions/a_ready_after_reset
add wave -label a_out_hold             /tb_top/DUT/cmac_assertions/a_out_hold
add wave -label a_first_result_latency /tb_top/DUT/cmac_assertions/a_first_result_latency
add wave -label a_full_throughput      /tb_top/DUT/cmac_assertions/a_full_throughput
add wave -label a_no_deadlock          /tb_top/DUT/cmac_assertions/a_no_deadlock
add wave -label a_result_count         /tb_top/DUT/cmac_assertions/a_result_count
add wave -label a_b_after_aw_w         /tb_top/DUT/cmac_assertions/a_b_after_aw_w

# ---- white-box assertions (inside the RTL, compiled with +define+SIM) ----
add wave -noupdate -divider {WHITE-BOX ASSERTIONS}
add wave -label a_fifo_no_overflow    /tb_top/DUT/a_fifo_no_overflow
add wave -label a_credit_bound        /tb_top/DUT/a_credit_bound
add wave -label a_inflight_consistent /tb_top/DUT/a_inflight_consistent
add wave -label a_cfg_snapshot_stable /tb_top/DUT/a_cfg_snapshot_stable
add wave -label a_status_set_wins_ovf /tb_top/DUT/u_csr/a_status_set_wins_ovf

# ---- window settings ----
configure wave -namecolwidth 200
configure wave -valuecolwidth 120
configure wave -justifyvalue left
configure wave -timelineunits ns
update
