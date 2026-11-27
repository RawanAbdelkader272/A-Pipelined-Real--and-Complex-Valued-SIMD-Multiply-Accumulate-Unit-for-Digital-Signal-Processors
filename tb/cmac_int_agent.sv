package cmac_int_agent_pkg;
    import cmac_int_config_obj_pkg::*;
    import cmac_int_monitor_pkg::*;
    import cmac_int_seq_item_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    // passive agent on the internal signals: a monitor only (there is nothing to drive)
    class cmac_int_agent extends uvm_agent;
        `uvm_component_utils(cmac_int_agent)

        cmac_int_config_obj int_cfg;
        cmac_int_monitor    mon;

        uvm_analysis_port #(cmac_int_seq_item) agt_ap;

        function new (string name = "cmac_int_agent", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db #(cmac_int_config_obj)::get(this, "", "CFG_INT", int_cfg)) begin
                `uvm_fatal("build_phase", "agent error")
            end
            mon    = cmac_int_monitor::type_id::create("mon", this);
            agt_ap = new("agt_ap", this);
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            mon.int_vif = int_cfg.int_vif;
            mon.mon_ap.connect(agt_ap);
        endfunction
    endclass
endpackage
