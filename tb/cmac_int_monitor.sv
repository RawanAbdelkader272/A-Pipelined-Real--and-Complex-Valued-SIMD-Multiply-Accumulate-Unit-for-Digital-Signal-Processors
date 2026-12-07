package cmac_int_monitor_pkg;
    import cmac_int_seq_item_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    class cmac_int_monitor extends uvm_monitor;
        `uvm_component_utils(cmac_int_monitor)

        virtual cmac_int_if int_vif;
        cmac_int_seq_item   rsp_seq_item;
        uvm_analysis_port #(cmac_int_seq_item) mon_ap;

        function new(string name = "cmac_int_monitor", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            mon_ap = new("mon_ap", this);
        endfunction

        task run_phase(uvm_phase phase);
            super.run_phase(phase);
            forever begin
                @(posedge int_vif.clk);
                rsp_seq_item = cmac_int_seq_item::type_id::create("rsp_seq_item");
                rsp_seq_item.aresetn     = int_vif.aresetn;
                rsp_seq_item.m_tready    = int_vif.m_tready;
                rsp_seq_item.in_pkt      = int_vif.in_pkt;
                rsp_seq_item.inflight    = int_vif.inflight;
                rsp_seq_item.fifo_count  = int_vif.fifo_count;
                rsp_seq_item.set_ovf     = int_vif.set_ovf;
                rsp_seq_item.clr_ovf     = int_vif.clr_ovf;
                rsp_seq_item.set_len_err = int_vif.set_len_err;
                rsp_seq_item.clr_len_err = int_vif.clr_len_err;
                rsp_seq_item.wr_busy     = int_vif.wr_busy;
                rsp_seq_item.rd_busy     = int_vif.rd_busy;
                mon_ap.write(rsp_seq_item);
                `uvm_info("run_phase", rsp_seq_item.convert2string(), UVM_DEBUG)
            end
        endtask
    endclass
endpackage
