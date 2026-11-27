package cmac_env_pkg;
    import cmac_config_obj_pkg::*;
    import cmac_agent_pkg::*;
    import csr_agent_pkg::*;
    import csr_reg_adapter_pkg::*;
    import cmac_reg_block_pkg::*;
    import cmac_int_agent_pkg::*;
    import cmac_scoreboard_pkg::*;
    import cmac_coverage_collector_pkg::*;
    import cmac_pkt_coverage_collector_pkg::*;
    import csr_coverage_collector_pkg::*;
    import cmac_int_coverage_collector_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    class cmac_env extends uvm_env;
        `uvm_component_utils (cmac_env)

        // streams + reset (active)
        cmac_agent                  cmac_agt;
        cmac_scoreboard             cmac_sb;
        cmac_coverage_collector     cmac_cov;
        cmac_pkt_coverage_collector pkt_cov;

        // registers (active) and their register model
        csr_agent                   csr_agt;
        csr_coverage_collector      csr_cov;
        cmac_reg_block              ral;
        csr_reg_adapter             adapter;

        // internal signals (passive: coverage only)
        cmac_int_agent              int_agt;
        cmac_int_coverage_collector int_cov;

        cmac_config_obj             cmac_cfg;   // the build under test, for the register model

        // construction
        function new (string name = "cmac_env", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        function void build_phase (uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db #(cmac_config_obj)::get(this, "", "CFG_ENV", cmac_cfg))
                `uvm_fatal("build_phase", "env error")
            // streams
            cmac_agt = cmac_agent::type_id::create("cmac_agt", this);
            cmac_sb  = cmac_scoreboard::type_id::create("cmac_sb", this);
            cmac_cov = cmac_coverage_collector::type_id::create("cmac_cov", this);
            pkt_cov  = cmac_pkt_coverage_collector::type_id::create("pkt_cov", this);
            // registers
            csr_agt  = csr_agent::type_id::create("csr_agt", this);
            csr_cov  = csr_coverage_collector::type_id::create("csr_cov", this);
            ral      = cmac_reg_block::type_id::create("ral");
            ral.set_build(cmac_cfg.mult_arch, cmac_cfg.cplx_only);
            ral.build();
            ral.reset();
            adapter  = csr_reg_adapter::type_id::create("adapter");
            // internal signals
            int_agt  = cmac_int_agent::type_id::create("int_agt", this);
            int_cov  = cmac_int_coverage_collector::type_id::create("int_cov", this);
        endfunction

        function void connect_phase (uvm_phase phase);
            // the register model reaches the DUT through the csr agent, and its mirror
            // follows the accesses it makes itself (auto prediction)
            ral.default_map.set_sequencer(csr_agt.sqr, adapter);
            ral.default_map.set_auto_predict(1);

            cmac_agt.agt_ap.connect(cmac_sb.sb_export);
            cmac_agt.agt_ap.connect(cmac_cov.cov_export);
            csr_agt.agt_ap.connect(cmac_sb.csr_export);
            csr_agt.agt_ap.connect(csr_cov.cov_export);
            cmac_sb.pkt_ap.connect(pkt_cov.cov_export);
            int_agt.agt_ap.connect(int_cov.cov_export);
        endfunction
    endclass
endpackage
