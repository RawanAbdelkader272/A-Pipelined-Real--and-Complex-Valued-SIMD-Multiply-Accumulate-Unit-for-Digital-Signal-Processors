// Pin assertions of cmac_top (vplan AST-01..05, AST-10..16). Bound in tb_top with
// "bind cmac_top cmac_SVA cmac_assertions (.*);" - the ports have the names of the
// cmac_top ports, so .* connects them. The white-box assertions are inside the RTL,
// under `ifdef SIM (cmac_top, cmac_csr, cmac_lane).
module cmac_SVA #(parameter int FIFO_DEPTH = 16, parameter int LATENCY = 9) (
    input logic         aclk,
    input logic         aresetn,
    // operands in
    input logic         s_axis_tvalid,
    input logic         s_axis_tready,
    input logic [127:0] s_axis_tdata,
    input logic         s_axis_tlast,
    // results out
    input logic         m_axis_tvalid,
    input logic         m_axis_tready,
    input logic [63:0]  m_axis_tdata,
    input logic [4:0]   m_axis_tuser,
    input logic         m_axis_tlast,
    // registers
    input logic         s_axi_awvalid, s_axi_awready,
    input logic [11:0]  s_axi_awaddr,
    input logic         s_axi_wvalid,  s_axi_wready,
    input logic [31:0]  s_axi_wdata,
    input logic [3:0]   s_axi_wstrb,
    input logic         s_axi_bvalid,  s_axi_bready,
    input logic [1:0]   s_axi_bresp,
    input logic         s_axi_arvalid, s_axi_arready,
    input logic [11:0]  s_axi_araddr,
    input logic         s_axi_rvalid,  s_axi_rready,
    input logic [31:0]  s_axi_rdata,
    input logic [1:0]   s_axi_rresp
);

    //------------------------- helper counters (pins only) -------------------------//
    int pending;          // TLAST beats taken minus results taken
    int since_rst;        // cycles since the reset was released
    bit stalled;          // m_axis_tready was low at least once since the reset was released
    int ready_run;        // consecutive cycles with m_axis_tready high
    int aw_pend, w_pend;  // write address / data taken, response not taken yet
    int ar_pend;          // read address taken, data not taken yet

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            pending   <= 0;
            since_rst <= 0;
            stalled   <= 1'b0;
            ready_run <= 0;
            aw_pend   <= 0;
            w_pend    <= 0;
            ar_pend   <= 0;
        end
        else begin
            pending   <= pending + int'(s_axis_tvalid && s_axis_tready && s_axis_tlast)
                                 - int'(m_axis_tvalid && m_axis_tready);
            since_rst <= since_rst + 1;
            if (!m_axis_tready) stalled <= 1'b1;
            ready_run <= m_axis_tready ? ready_run + 1 : 0;
            aw_pend   <= aw_pend + int'(s_axi_awvalid && s_axi_awready) - int'(s_axi_bvalid && s_axi_bready);
            w_pend    <= w_pend  + int'(s_axi_wvalid  && s_axi_wready)  - int'(s_axi_bvalid && s_axi_bready);
            ar_pend   <= ar_pend + int'(s_axi_arvalid && s_axi_arready) - int'(s_axi_rvalid && s_axi_rready);
        end
    end

    //-------------------------------- properties --------------------------------//

    // 1) Reset: every VALID/READY output is low in the cycle after reset is sampled (RS-01)
    property p_reset_outputs_low;
        @(posedge aclk)
        !aresetn |=> !(s_axis_tready || m_axis_tvalid || s_axi_awready || s_axi_wready ||
                       s_axi_arready || s_axi_bvalid || s_axi_rvalid);
    endproperty

    // 2) s_axis_tready is high within 2 cycles of the reset release (RS-03)
    property p_ready_after_reset;
        @(posedge aclk)
        $rose(aresetn) |-> ##[1:2] s_axis_tready;
    endproperty

    // 3) every result beat has TLAST = 1 (IF-02)
    property p_out_tlast;
        @(posedge aclk) disable iff (!aresetn)
        m_axis_tvalid |-> m_axis_tlast;
    endproperty

    // 4) a result waiting for m_axis_tready keeps TVALID and its payload (IF-01)
    property p_out_hold;
        @(posedge aclk) disable iff (!aresetn)
        (m_axis_tvalid && !m_axis_tready) |=> m_axis_tvalid && $stable({m_axis_tdata, m_axis_tuser, m_axis_tlast});
    endproperty

    // 5) the testbench obeys the same rule on the operand stream (checks the driver)
    property p_in_hold;
        @(posedge aclk) disable iff (!aresetn)
        (s_axis_tvalid && !s_axis_tready) |=> s_axis_tvalid && $stable({s_axis_tdata, s_axis_tlast});
    endproperty

    // 6) no X on a VALID/READY output, none on a result while it is valid (IF-05)
    property p_no_x_handshake;
        @(posedge aclk) disable iff (!aresetn)
        !$isunknown({s_axis_tready, m_axis_tvalid, s_axi_awready, s_axi_wready, s_axi_bvalid, s_axi_arready, s_axi_rvalid});
    endproperty

    property p_no_x_result;
        @(posedge aclk) disable iff (!aresetn)
        m_axis_tvalid |-> !$isunknown({m_axis_tdata, m_axis_tuser, m_axis_tlast});
    endproperty

    // 7) with nothing pending, a TLAST beat taken in cycle c gives m_axis_tvalid
    //    low in c+1..c+LATENCY-1 and high in c+LATENCY (FC-02)
    property p_first_result_latency;
        @(posedge aclk) disable iff (!aresetn)
        (s_axis_tvalid && s_axis_tready && s_axis_tlast && pending == 0 && !m_axis_tvalid)
        |=> (!m_axis_tvalid)[*LATENCY-1] ##1 m_axis_tvalid;
    endproperty

    // 8) as long as m_axis_tready never dropped, s_axis_tready stays high (FC-01)
    property p_full_throughput;
        @(posedge aclk) disable iff (!aresetn)
        (!stalled && m_axis_tready && since_rst >= 2) |-> s_axis_tready;
    endproperty

    // 9) after FIFO_DEPTH + LATENCY cycles of m_axis_tready high, s_axis_tready is high (FC-05)
    property p_no_deadlock;
        @(posedge aclk) disable iff (!aresetn)
        (ready_run >= FIFO_DEPTH + LATENCY && since_rst >= 2) |-> s_axis_tready;
    endproperty

    // 10) results never outnumber packets, at most FIFO_DEPTH are pending (PK-01, FC-04)
    property p_result_count;
        @(posedge aclk) disable iff (!aresetn)
        (pending >= 0) && (pending <= FIFO_DEPTH) && (!m_axis_tvalid || pending >= 1);
    endproperty

    // 11) AXI4-Lite: every channel holds VALID and its payload until READY (IF-03)
    property p_aw_hold;
        @(posedge aclk) disable iff (!aresetn)
        (s_axi_awvalid && !s_axi_awready) |=> s_axi_awvalid && $stable(s_axi_awaddr);
    endproperty

    property p_w_hold;
        @(posedge aclk) disable iff (!aresetn)
        (s_axi_wvalid && !s_axi_wready) |=> s_axi_wvalid && $stable({s_axi_wdata, s_axi_wstrb});
    endproperty

    property p_ar_hold;
        @(posedge aclk) disable iff (!aresetn)
        (s_axi_arvalid && !s_axi_arready) |=> s_axi_arvalid && $stable(s_axi_araddr);
    endproperty

    property p_b_hold;
        @(posedge aclk) disable iff (!aresetn)
        (s_axi_bvalid && !s_axi_bready) |=> s_axi_bvalid && $stable(s_axi_bresp);
    endproperty

    property p_r_hold;
        @(posedge aclk) disable iff (!aresetn)
        (s_axi_rvalid && !s_axi_rready) |=> s_axi_rvalid && $stable({s_axi_rdata, s_axi_rresp});
    endproperty

    // 12) a response only after its request, one write and one read outstanding (IF-03, IF-04)
    property p_b_after_aw_w;
        @(posedge aclk) disable iff (!aresetn)
        s_axi_bvalid |-> (aw_pend > 0 && w_pend > 0);
    endproperty

    property p_r_after_ar;
        @(posedge aclk) disable iff (!aresetn)
        s_axi_rvalid |-> (ar_pend > 0);
    endproperty

    property p_one_outstanding;
        @(posedge aclk) disable iff (!aresetn)
        (aw_pend <= 1) && (w_pend <= 1) && (ar_pend <= 1);
    endproperty

    a_reset_outputs_low    : assert property (p_reset_outputs_low);
    a_ready_after_reset    : assert property (p_ready_after_reset);
    a_out_tlast            : assert property (p_out_tlast);
    a_out_hold             : assert property (p_out_hold);
    a_in_hold              : assert property (p_in_hold);
    a_no_x_handshake       : assert property (p_no_x_handshake);
    a_no_x_result          : assert property (p_no_x_result);
    a_first_result_latency : assert property (p_first_result_latency);
    a_full_throughput      : assert property (p_full_throughput);
    a_no_deadlock          : assert property (p_no_deadlock);
    a_result_count         : assert property (p_result_count);
    a_aw_hold              : assert property (p_aw_hold);
    a_w_hold               : assert property (p_w_hold);
    a_ar_hold              : assert property (p_ar_hold);
    a_b_hold               : assert property (p_b_hold);
    a_r_hold               : assert property (p_r_hold);
    a_b_after_aw_w         : assert property (p_b_after_aw_w);
    a_r_after_ar           : assert property (p_r_after_ar);
    a_one_outstanding      : assert property (p_one_outstanding);

    c_reset_outputs_low    : cover property (p_reset_outputs_low);
    c_ready_after_reset    : cover property (p_ready_after_reset);
    c_out_tlast            : cover property (p_out_tlast);
    c_out_hold             : cover property (p_out_hold);
    c_in_hold              : cover property (p_in_hold);
    c_no_x_handshake       : cover property (p_no_x_handshake);
    c_no_x_result          : cover property (p_no_x_result);
    c_first_result_latency : cover property (p_first_result_latency);
    c_full_throughput      : cover property (p_full_throughput);
    c_no_deadlock          : cover property (p_no_deadlock);
    c_result_count         : cover property (p_result_count);
    c_aw_hold              : cover property (p_aw_hold);
    c_w_hold               : cover property (p_w_hold);
    c_ar_hold              : cover property (p_ar_hold);
    c_b_hold               : cover property (p_b_hold);
    c_r_hold               : cover property (p_r_hold);
    c_b_after_aw_w         : cover property (p_b_after_aw_w);
    c_r_after_ar           : cover property (p_r_after_ar);
    c_one_outstanding      : cover property (p_one_outstanding);

    // the properties above only mean something if these situations really happen
    c_fifo_full_from_pins  : cover property (@(posedge aclk) disable iff (!aresetn) pending == FIFO_DEPTH);
    c_ready_recovers       : cover property (@(posedge aclk) disable iff (!aresetn)
                                             (!s_axis_tready && since_rst >= 2) ##1 s_axis_tready);
    c_aw_before_w          : cover property (@(posedge aclk) disable iff (!aresetn)
                                             s_axi_awvalid && s_axi_awready && w_pend == 0 && !(s_axi_wvalid && s_axi_wready));
    c_w_before_aw          : cover property (@(posedge aclk) disable iff (!aresetn)
                                             s_axi_wvalid && s_axi_wready && aw_pend == 0 && !(s_axi_awvalid && s_axi_awready));
    c_read_during_write    : cover property (@(posedge aclk) disable iff (!aresetn)
                                             ar_pend > 0 && (aw_pend > 0 || w_pend > 0));

endmodule
