import uvm_pkg::*;
`include "uvm_macros.svh"
import cmac_test_pkg::*;

module tb_top();
    // build under test: SIMD-4M by default, the other builds come from run.do (-G)
    parameter int MULT_ARCH = 0;      // 0 = 4M, 1 = 3M
    parameter bit CPLX_ONLY = 0;

    bit clk;
    initial forever #5 clk = ~clk;

    // the three interfaces live here, at the top
    cmac_if     cmacif (clk);   // streams + reset   (active agent)
    csr_if      csrif  (clk);   // AXI4-Lite         (active agent)
    cmac_int_if intif  (clk);   // internal signals  (passive agent)

    cmac_top #(.MULT_ARCH(MULT_ARCH), .CPLX_ONLY(CPLX_ONLY)) DUT (
        .aclk         (clk),
        .aresetn      (cmacif.aresetn),
        // operands in
        .s_axis_tvalid(cmacif.s_tvalid),
        .s_axis_tready(cmacif.s_tready),
        .s_axis_tdata (cmacif.s_tdata),
        .s_axis_tlast (cmacif.s_tlast),
        // results out
        .m_axis_tvalid(cmacif.m_tvalid),
        .m_axis_tready(cmacif.m_tready),
        .m_axis_tdata (cmacif.m_tdata),
        .m_axis_tuser (cmacif.m_tuser),
        .m_axis_tlast (cmacif.m_tlast),
        // registers
        .s_axi_awvalid(csrif.awvalid),
        .s_axi_awready(csrif.awready),
        .s_axi_awaddr (csrif.awaddr),
        .s_axi_awprot (csrif.awprot),
        .s_axi_wvalid (csrif.wvalid),
        .s_axi_wready (csrif.wready),
        .s_axi_wdata  (csrif.wdata),
        .s_axi_wstrb  (csrif.wstrb),
        .s_axi_bvalid (csrif.bvalid),
        .s_axi_bready (csrif.bready),
        .s_axi_bresp  (csrif.bresp),
        .s_axi_arvalid(csrif.arvalid),
        .s_axi_arready(csrif.arready),
        .s_axi_araddr (csrif.araddr),
        .s_axi_arprot (csrif.arprot),
        .s_axi_rvalid (csrif.rvalid),
        .s_axi_rready (csrif.rready),
        .s_axi_rdata  (csrif.rdata),
        .s_axi_rresp  (csrif.rresp)
    );

    // the register agent needs to see the reset too
    assign csrif.aresetn = cmacif.aresetn;

    // internal signals, only read by the passive agent (coverage)
    assign intif.aresetn     = cmacif.aresetn;
    assign intif.m_tready    = cmacif.m_tready;
    assign intif.in_pkt      = DUT.in_pkt;
    assign intif.inflight    = DUT.inflight;
    assign intif.fifo_count  = DUT.fifo_count;
    assign intif.set_ovf     = DUT.set_ovf;
    assign intif.clr_ovf     = DUT.clr_ovf;
    assign intif.set_len_err = DUT.set_len_err;
    assign intif.clr_len_err = DUT.clr_len_err;
    assign intif.wr_busy     = DUT.u_csr.aw_held | DUT.u_csr.w_held | DUT.s_axi_bvalid;
    assign intif.rd_busy     = DUT.s_axi_rvalid;

    // pin assertions; the white-box ones are inside the RTL (compiled with +define+SIM)
    bind cmac_top cmac_SVA cmac_assertions (.*);

    initial begin
        uvm_config_db #(virtual cmac_if)    ::set(null, "uvm_test_top", "CMAC_IF",   cmacif);
        uvm_config_db #(virtual csr_if)     ::set(null, "uvm_test_top", "CSR_IF",    csrif);
        uvm_config_db #(virtual cmac_int_if)::set(null, "uvm_test_top", "INT_IF",    intif);
        uvm_config_db #(int)                ::set(null, "uvm_test_top", "MULT_ARCH", MULT_ARCH);
        uvm_config_db #(bit)                ::set(null, "uvm_test_top", "CPLX_ONLY", CPLX_ONLY);
        run_test("cmac_test");
    end
endmodule
