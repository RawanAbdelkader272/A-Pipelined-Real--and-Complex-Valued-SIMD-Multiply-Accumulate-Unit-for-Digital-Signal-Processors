package cmac_monitor_pkg;
    import cmac_seq_item_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    class cmac_monitor extends uvm_monitor;
        `uvm_component_utils(cmac_monitor)

        virtual cmac_if cmac_vif;
        cmac_seq_item   rsp_seq_item;
        uvm_analysis_port #(cmac_seq_item) mon_ap;

        function new(string name = "cmac_monitor", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            mon_ap = new("mon_ap", this);
        endfunction

        // One item per clock cycle, sampled at the rising edge: that is the edge at which
        // a TVALID/TREADY handshake happens. The driver changes the inputs at the negedge and
        // the DUT outputs change after the edge, so every value read here is the one the DUT
        // saw at this edge.
        task run_phase(uvm_phase phase);
            super.run_phase(phase);
            forever begin
                @(posedge cmac_vif.clk);
                rsp_seq_item = cmac_seq_item::type_id::create("rsp_seq_item");
                rsp_seq_item.rst_n    = cmac_vif.aresetn;
                rsp_seq_item.s_tvalid = cmac_vif.s_tvalid;
                rsp_seq_item.s_tready = cmac_vif.s_tready;
                rsp_seq_item.s_tdata  = cmac_vif.s_tdata;
                rsp_seq_item.s_tlast  = cmac_vif.s_tlast;
                rsp_seq_item.m_tvalid = cmac_vif.m_tvalid;
                rsp_seq_item.m_tready = cmac_vif.m_tready;
                rsp_seq_item.m_tdata  = cmac_vif.m_tdata;
                rsp_seq_item.m_tuser  = cmac_vif.m_tuser;
                rsp_seq_item.m_tlast  = cmac_vif.m_tlast;
                mon_ap.write(rsp_seq_item);
                `uvm_info("run_phase", rsp_seq_item.convert2string(), UVM_DEBUG)
            end
        endtask
    endclass
endpackage
