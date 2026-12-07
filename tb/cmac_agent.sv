package cmac_agent_pkg;
    import cmac_config_obj_pkg::*;
    import cmac_driver_pkg::*;
    import cmac_monitor_pkg::*;
    import cmac_seq_item_pkg::*;
    import cmac_sequencer_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    class cmac_agent extends uvm_agent;
        `uvm_component_utils(cmac_agent)

        cmac_config_obj cmac_cfg;
        cmac_driver     drv;
        cmac_monitor    mon;
        cmac_sequencer  sqr;

        uvm_analysis_port #(cmac_seq_item) agt_ap;

        function new (string name = "cmac_agent", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db #(cmac_config_obj)::get(this, "", "CFG", cmac_cfg)) begin
                `uvm_fatal("build_phase", "agent error")
            end
            // the monitor is always built, the driver and the sequencer only when the agent is active
            mon    = cmac_monitor::type_id::create("mon", this);
            agt_ap = new("agt_ap", this);
            if (cmac_cfg.is_active == UVM_ACTIVE) begin
                drv = cmac_driver::type_id::create("drv", this);
                sqr = cmac_sequencer::type_id::create("sqr", this);
            end
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            mon.cmac_vif = cmac_cfg.cmac_vif;
            mon.mon_ap.connect(agt_ap);
            if (cmac_cfg.is_active == UVM_ACTIVE) begin
                drv.cmac_vif = cmac_cfg.cmac_vif;
                drv.seq_item_port.connect(sqr.seq_item_export);
            end
        endfunction
    endclass
endpackage
