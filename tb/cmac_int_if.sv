// Interface of CMAC internal signals (assigned in tb_top). Only read by the passive internal
// agent, for coverage that the pins cannot give: FIFO level, results in flight, the STATUS
// set/clear collision and the state of the DUT when a reset arrives.
interface cmac_int_if (input bit clk);

    logic       aresetn;
    logic       m_tready;
    logic       in_pkt;        // a packet is open
    logic [4:0] inflight;      // results in the pipeline
    logic [4:0] fifo_count;    // results in the output FIFO
    logic       set_ovf, clr_ovf, set_len_err, clr_len_err;
    logic       wr_busy, rd_busy;  // an AXI4-Lite write / read is in progress

endinterface : cmac_int_if
