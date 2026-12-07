package cmac_int_coverage_collector_pkg;
    import cmac_int_seq_item_pkg::*;
    import cmac_shared_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    // Internal signals, one item per clock cycle: what the pins cannot show
    class cmac_int_coverage_collector extends uvm_component;
        `uvm_component_utils(cmac_int_coverage_collector)

        uvm_analysis_export   #(cmac_int_seq_item) cov_export;
        uvm_tlm_analysis_fifo #(cmac_int_seq_item) cov_fifo;

        cmac_int_seq_item item_cov;

        bit prev_aresetn;   // reset input in the previous cycle
        bit reset_edge;     // this is the first cycle of a reset

        //-------------------------------- covergroup --------------------------------//
        covergroup cmac_int_cg;

            // 1) FIFO level (FC-04): it must really fill up
            cp_fifo_level : coverpoint item_cov.fifo_count iff (item_cov.aresetn) {
                bins low       = {[0:3]};
                bins mid       = {[4:11]};
                bins near_full = {[FIFO_DEPTH-2:FIFO_DEPTH]};
            }

            // 2) results in flight inside the pipeline (one per stage at most: 8)
            cp_inflight : coverpoint item_cov.inflight iff (item_cov.aresetn) {
                bins none = {0};
                bins some = {[1:7]};
                bins full = {8};
            }

            // 3) a STATUS flag set by hardware in the same cycle software clears it (RG-07)
            cp_w1c_collision : coverpoint ((item_cov.set_ovf && item_cov.clr_ovf) ||
                                           (item_cov.set_len_err && item_cov.clr_len_err)) iff (item_cov.aresetn) {
                bins collision = {1};
            }

            // 4) state of the DUT when a reset arrives (RS-02, cp_reset_state)
            cp_rst_idle : coverpoint (!item_cov.in_pkt && item_cov.inflight == 0 && item_cov.fifo_count == 0 &&
                                      !item_cov.wr_busy && !item_cov.rd_busy) iff (reset_edge) {
                bins idle = {1};
            }
            cp_rst_pkt_open : coverpoint item_cov.in_pkt iff (reset_edge) {
                bins packet_open = {1};
            }
            cp_rst_in_pipe : coverpoint (item_cov.inflight != 0) iff (reset_edge) {
                bins results_in_pipeline = {1};
            }
            cp_rst_fifo : coverpoint (item_cov.fifo_count != 0) iff (reset_edge) {
                bins fifo_not_empty = {1};
            }
            cp_rst_fifo_full : coverpoint (item_cov.fifo_count >= FIFO_DEPTH - 2 && !item_cov.m_tready) iff (reset_edge) {
                bins fifo_near_full_stalled = {1};
            }
            cp_rst_axil_wr : coverpoint item_cov.wr_busy iff (reset_edge) {
                bins write_in_progress = {1};
            }
            cp_rst_axil_rd : coverpoint item_cov.rd_busy iff (reset_edge) {
                bins read_in_progress = {1};
            }

        endgroup
        //----------------------------------------------------------------------------//

        function new(string name = "cmac_int_coverage_collector", uvm_component parent = null);
            super.new(name, parent);
            cmac_int_cg = new();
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
                // the item sampled at the first reset edge still shows the state before the reset
                // (the very first reset, at time 0, is skipped: the DUT is not initialized yet)
                reset_edge = (item_cov.aresetn === 1'b0) && prev_aresetn;
                if (!$isunknown({item_cov.aresetn, item_cov.in_pkt, item_cov.inflight, item_cov.fifo_count}))
                    cmac_int_cg.sample();
                prev_aresetn = (item_cov.aresetn === 1'b1);
            end
        endtask

    endclass
endpackage
