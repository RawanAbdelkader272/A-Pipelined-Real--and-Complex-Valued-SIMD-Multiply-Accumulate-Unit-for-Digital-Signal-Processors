package csr_agent_pkg;
    import csr_config_obj_pkg::*;
    import csr_driver_pkg::*;
    import csr_monitor_pkg::*;
    import csr_seq_item_pkg::*;
    import csr_sequencer_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    class csr_agent extends uvm_agent;
        `uvm_component_utils(csr_agent)

        csr_config_obj csr_cfg;
        csr_driver     drv;
        csr_monitor    mon;
        csr_sequencer  sqr;

        uvm_analysis_port #(csr_seq_item) agt_ap;

        function new (string name = "csr_agent", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db #(csr_config_obj)::get(this, "", "CFG_CSR", csr_cfg)) begin
                `uvm_fatal("build_phase", "agent error")
            end
            mon    = csr_monitor::type_id::create("mon", this);
            agt_ap = new("agt_ap", this);
            if (csr_cfg.is_active == UVM_ACTIVE) begin
                drv = csr_driver::type_id::create("drv", this);
                sqr = csr_sequencer::type_id::create("sqr", this);
            end
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            mon.csr_vif = csr_cfg.csr_vif;
            mon.mon_ap.connect(agt_ap);
            if (csr_cfg.is_active == UVM_ACTIVE) begin
                drv.csr_vif = csr_cfg.csr_vif;
                drv.seq_item_port.connect(sqr.seq_item_export);
            end
        endfunction
    endclass
endpackage
