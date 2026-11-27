package cmac_coverage_collector_pkg;
    import cmac_seq_item_pkg::*;
    import cmac_shared_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    // Stream pins, one item per clock cycle: reset, handshakes and backpressure
    class cmac_coverage_collector extends uvm_component;
        `uvm_component_utils(cmac_coverage_collector)

        uvm_analysis_export   #(cmac_seq_item) cov_export;
        uvm_tlm_analysis_fifo #(cmac_seq_item) cov_fifo;

        cmac_seq_item item_cov;

        //---------------- flow tracking (one item = one clock cycle) ----------------//
        int unsigned since_rst;      // cycles since the last reset
        int unsigned stall_run;      // current run of m_tready low
        int unsigned stall_len;      // length of the run that just ended
        bit          stall_end;      // a run of m_tready low just ended in this cycle
        bit          in_hs;          // an operand beat is taken in this cycle
        bit          pkt_open;       // a packet is open (beats taken, no TLAST yet)
        bit          first_beat;     // the beat taken in this cycle starts a packet
        bit          prev_tlast_hs;  // a TLAST beat was taken in the previous cycle

        //-------------------------------- covergroup --------------------------------//
        covergroup cmac_flow_cg;

            // 1) reset: asserted for one cycle and for longer (cp_reset_len)
            cp_rst : coverpoint item_cov.rst_n {
                bins asserted     = {0};
                bins deasserted   = {1};
                bins reset_1cycle = (1 => 0 => 1);
                bins reset_long   = (1 => 0[*2:20] => 1);
            }

            // 2) operand handshake: transfer, stalled (TVALID without TREADY), idle
            cp_in : coverpoint {item_cov.s_tvalid, item_cov.s_tready} iff (item_cov.rst_n) {
                bins transfer = {2'b11};
                bins stalled  = {2'b10};
                bins idle     = {2'b00, 2'b01};
            }

            // 3) s_tready dropped by the credit logic (FC-04)
            cp_in_ready_low : coverpoint item_cov.s_tready iff (item_cov.rst_n && since_rst > 2) {
                bins low = {0};
            }

            // 4) runs of m_tready low (backpressure, FC-03)
            cp_stall_len : coverpoint stall_len iff (stall_end) {
                bins len_1     = {1};
                bins len_2_5   = {[2:5]};
                bins len_6_15  = {[6:15]};
                bins len_16_63 = {[16:63]};
                bins len_64_up = {[64:$]};
            }

            // 5) an operand beat taken while the results are blocked
            cp_in_while_out_stalled : coverpoint (in_hs && !item_cov.m_tready) iff (item_cov.rst_n) {
                bins hit = {1};
            }

            // 6) packets back to back: a first beat right after a TLAST beat (PK-05)
            cp_b2b : coverpoint prev_tlast_hs iff (first_beat) {
                bins after_gap    = {0};
                bins back_to_back = {1};
            }

            // 7) results: taken, and held while m_tready is low (IF-01)
            cp_out : coverpoint {item_cov.m_tvalid, item_cov.m_tready} iff (item_cov.rst_n) {
                bins transfer = {2'b11};
                bins stalled  = {2'b10};
            }

        endgroup
        //----------------------------------------------------------------------------//

        function new(string name = "cmac_coverage_collector", uvm_component parent = null);
            super.new(name, parent);
            cmac_flow_cg = new();
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            cov_export = new("cov_export", this);
            cov_fifo   = new("cov_fifo", this);
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            cov_export.connect(cov_fifo.analysis_export);
        endfunction

        task run_phase(uvm_phase phase);
            super.run_phase(phase);
            forever begin
                cov_fifo.get(item_cov);
                track_flow(item_cov);
                cmac_flow_cg.sample();
                prev_tlast_hs = in_hs && item_cov.s_tlast;
            end
        endtask

        function void track_flow(cmac_seq_item item);
            stall_end  = 0;
            in_hs      = item.rst_n && item.s_tvalid && (item.s_tready === 1'b1);
            first_beat = in_hs && !pkt_open;
            if (!item.rst_n) begin
                since_rst = 0;
                stall_run = 0;
                pkt_open  = 0;
                return;
            end
            since_rst++;
            if (item.m_tready !== 1'b1) stall_run++;
            else if (stall_run != 0) begin
                stall_end = 1;
                stall_len = stall_run;
                stall_run = 0;
            end
            if (in_hs) pkt_open = !item.s_tlast;
        endfunction

    endclass
endpackage
