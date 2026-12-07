package cmac_test_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import cmac_shared_pkg::*;
    import cmac_config_obj_pkg::*;
    import csr_config_obj_pkg::*;
    import cmac_int_config_obj_pkg::*;
    import cmac_env_pkg::*;
    import cmac_reg_block_pkg::*;
    import cmac_reset_sequence_pkg::*;
    import cmac_main_sequence_pkg::*;
    import cmac_directed_sequence_pkg::*;
    import csr_access_sequence_pkg::*;
    import csr_cfg_sequence_pkg::*;
    import csr_status_sequence_pkg::*;
    import csr_corner_sequence_pkg::*;

    class cmac_test extends uvm_test;
        `uvm_component_utils(cmac_test)

        cmac_env            env;

        // one config object per agent: the stream and register agents are active,
        // the internal agent only watches
        cmac_config_obj     cmac_cfg;
        csr_config_obj      csr_cfg;
        cmac_int_config_obj int_cfg;

        cmac_reset_sequence         reset_seq;
        cmac_main_sequence          main_seq;
        cmac_directed_sequence      directed_seq;
        csr_access_sequence         access_seq;
        csr_cfg_sequence            cfg_seq;
        csr_status_sequence         status_seq;
        csr_corner_sequence         corner_seq;     // back-to-back accesses, accesses held open, timed W1C
        uvm_reg_hw_reset_seq        hw_reset_seq;   // RAL built-in: reset value of every register
        uvm_reg_single_bit_bash_seq bit_bash_seq;   // RAL built-in: walks 1 and 0 through CFG

        int unsigned ready_pcts [3] = '{90, 50, 10};  // phase 7: % of cycles with m_tready high
        csr_corner_e held_kinds [3] = '{CSR_HELD_WRITE, CSR_HELD_AW, CSR_HELD_READ};  // phase 14

        function new(string name = "cmac_test", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);

            env          = cmac_env::type_id::create("env", this);
            cmac_cfg     = cmac_config_obj::type_id::create("cmac_cfg");
            csr_cfg      = csr_config_obj::type_id::create("csr_cfg");
            int_cfg      = cmac_int_config_obj::type_id::create("int_cfg");

            reset_seq    = cmac_reset_sequence::type_id::create("reset_seq");
            main_seq     = cmac_main_sequence::type_id::create("main_seq");
            directed_seq = cmac_directed_sequence::type_id::create("directed_seq");
            access_seq   = csr_access_sequence::type_id::create("access_seq");
            cfg_seq      = csr_cfg_sequence::type_id::create("cfg_seq");
            status_seq   = csr_status_sequence::type_id::create("status_seq");
            corner_seq   = csr_corner_sequence::type_id::create("corner_seq");
            hw_reset_seq = uvm_reg_hw_reset_seq::type_id::create("hw_reset_seq");
            bit_bash_seq = uvm_reg_single_bit_bash_seq::type_id::create("bit_bash_seq");

            // virtual interfaces and the build under test, set by tb_top
            if (!uvm_config_db #(virtual cmac_if)::get(this, "", "CMAC_IF", cmac_cfg.cmac_vif))
                `uvm_fatal("build_phase", "Test - Unable to get the virtual interface of the CMAC streams from the uvm_config_db")
            if (!uvm_config_db #(virtual csr_if)::get(this, "", "CSR_IF", csr_cfg.csr_vif))
                `uvm_fatal("build_phase", "Test - Unable to get the virtual interface of the registers from the uvm_config_db")
            if (!uvm_config_db #(virtual cmac_int_if)::get(this, "", "INT_IF", int_cfg.int_vif))
                `uvm_fatal("build_phase", "Test - Unable to get the virtual interface of the internal signals from the uvm_config_db")
            if (!uvm_config_db #(int)::get(this, "", "MULT_ARCH", cmac_cfg.mult_arch))
                `uvm_fatal("build_phase", "Test - Unable to get MULT_ARCH from the uvm_config_db")
            if (!uvm_config_db #(bit)::get(this, "", "CPLX_ONLY", cmac_cfg.cplx_only))
                `uvm_fatal("build_phase", "Test - Unable to get CPLX_ONLY from the uvm_config_db")

            cmac_cfg.is_active = UVM_ACTIVE;
            csr_cfg.is_active  = UVM_ACTIVE;
            int_cfg.is_active  = UVM_PASSIVE;

            // the keys are the ones each component asks for in its build_phase
            uvm_config_db #(cmac_config_obj)    ::set(this, "env.cmac_agt", "CFG",     cmac_cfg);
            uvm_config_db #(cmac_config_obj)    ::set(this, "env.cmac_sb",  "CFG_SB",  cmac_cfg);   // scoreboard: model + debug signals
            uvm_config_db #(cmac_config_obj)    ::set(this, "env",          "CFG_ENV", cmac_cfg);   // env: register model of this build
            uvm_config_db #(csr_config_obj)     ::set(this, "env.csr_agt",  "CFG_CSR", csr_cfg);
            uvm_config_db #(cmac_int_config_obj)::set(this, "env.int_agt",  "CFG_INT", int_cfg);
        endfunction

        task run_phase(uvm_phase phase);
            super.run_phase(phase);
            phase.raise_objection(this);

            // the sequences that write CFG go through the register model
            main_seq.ral          = env.ral;
            main_seq.cplx_only    = cmac_cfg.cplx_only;
            directed_seq.ral      = env.ral;
            directed_seq.cplx_only = cmac_cfg.cplx_only;
            cfg_seq.ral           = env.ral;
            cfg_seq.csr_vif       = csr_cfg.csr_vif;
            cfg_seq.cplx_only     = cmac_cfg.cplx_only;
            status_seq.ral        = env.ral;
            status_seq.csr_vif    = csr_cfg.csr_vif;

            // 1) reset: every block starts from a known state
            `uvm_info("run_phase", "Phase 1: reset", UVM_LOW)
            do_reset();

            // 2) registers: reset values, bit-bash of CFG, every access type (RG-01..RG-11), then
            //    two writes / two reads back to back, the second one waiting for READY (IF-03)
            `uvm_info("run_phase", "Phase 2: registers (reset values, bit-bash, access types, back to back)", UVM_LOW)
            hw_reset_seq.model = env.ral;
            hw_reset_seq.start(null);
            bit_bash_seq.rg = env.ral.cfg;
            bit_bash_seq.start(null);
            access_seq.start(env.csr_agt.sqr);
            corner_seq.kind = CSR_BACK_TO_BACK;
            corner_seq.start(env.csr_agt.sqr);
            do_reset();      // CSR_BACK_TO_BACK wrote CFG past the register model

            // 3) spec Appendix A: EX-1, EX-2, EX-3
            `uvm_info("run_phase", "Phase 3: spec examples", UVM_LOW)
            directed_seq.kind = SPEC_EXAMPLES;
            directed_seq.start(env.cmac_agt.sqr);

            // 4) random traffic in every mode, CFG changing between packets
            `uvm_info("run_phase", "Phase 4: random traffic", UVM_LOW)
            set_traffic(200, 30, LEN_MIXED, READY_ALWAYS, 30, 0);
            main_seq.start(env.cmac_agt.sqr);

            // 5) corner operands (80%), short packets
            `uvm_info("run_phase", "Phase 5: corner operands", UVM_LOW)
            set_traffic(300, 50, LEN_SHORT, READY_ALWAYS, 20, 1);
            main_seq.start(env.cmac_agt.sqr);

            // 6) rounding: exact ties, overflow caused by rounding, saturation limits, every SHIFT
            `uvm_info("run_phase", "Phase 6: rounding, saturation, every SHIFT", UVM_LOW)
            directed_seq.kind = ROUNDING;
            directed_seq.start(env.cmac_agt.sqr);
            directed_seq.kind = SHIFT_SWEEP;
            directed_seq.start(env.cmac_agt.sqr);

            // 7) backpressure: m_tready random (90%, 50%, 10%), bursty, then a full stall
            `uvm_info("run_phase", "Phase 7: backpressure", UVM_LOW)
            foreach (ready_pcts[i]) begin
                set_traffic(100, 30, LEN_SHORT, READY_RANDOM, 20, 0);
                main_seq.ready_pct = ready_pcts[i];
                main_seq.start(env.cmac_agt.sqr);
            end
            set_traffic(100, 30, LEN_MIXED, READY_BURSTY, 20, 0);
            main_seq.start(env.cmac_agt.sqr);
            repeat (3) begin
                // m_tready held low: the FIFO fills, s_tready must drop (FC-04), then recover (FC-05)
                set_traffic(40, 0, LEN_ONE, READY_STALL, 0, 0);
                fork
                    main_seq.start(env.cmac_agt.sqr);
                    begin
                        repeat ($urandom_range(250, 60)) @(negedge cmac_cfg.cmac_vif.clk);
                        main_seq.ready_mode = READY_ALWAYS;
                    end
                join
            end

            // 8) throughput: a 1-beat packet in every cycle, then long packets back to back (FC-01, PK-05)
            `uvm_info("run_phase", "Phase 8: throughput", UVM_LOW)
            set_traffic(1000, 0, LEN_ONE, READY_ALWAYS, 0, 0);
            main_seq.start(env.cmac_agt.sqr);
            set_traffic(40, 0, LEN_MIXED, READY_ALWAYS, 0, 0);
            main_seq.start(env.cmac_agt.sqr);

            // 9) CFG writes during traffic: inside packets and at first beats (PK-02, PK-03)
            `uvm_info("run_phase", "Phase 9: CFG writes during traffic", UVM_LOW)
            set_traffic(400, 0, LEN_SHORT, READY_ALWAYS, 10, 0);
            fork
                main_seq.start(env.cmac_agt.sqr);
                cfg_seq.start(env.csr_agt.sqr);
            join

            // 10) STATUS and counters under traffic: many overflow results (SHIFT 0) and W1C clears
            `uvm_info("run_phase", "Phase 10: STATUS and counters", UVM_LOW)
            write_cfg({18'd0, 6'd0, 3'd0, 1'b1, 2'b00, cmac_cfg.cplx_only ? 2'b10 : 2'b00});
            set_traffic(300, 0, LEN_SHORT, READY_RANDOM, 30, 1);
            main_seq.ready_pct = 70;
            fork
                main_seq.start(env.cmac_agt.sqr);
                status_seq.start(env.csr_agt.sqr);
            join

            // 11) long packets: MAX_LEN - 1, MAX_LEN, MAX_LEN + 1 (LEN_ERR)
            //     with STATUS / BEAT_CNT / RESULT_CNT read across the whole phase: these are the
            //     largest counter values of the test (BEAT_CNT passes 2^17), and the reads are
            //     what makes RDATA bits 15 and 17 toggle (no other register drives them)
            `uvm_info("run_phase", "Phase 11: long packets", UVM_LOW)
            directed_seq.kind       = LONG_PACKETS;
            status_seq.num_accesses = 150;
            status_seq.max_gap      = 4000;     // ~300k cycles on average; the phase is ~459k (CPLX)
                                                // to ~721k (SIMD) cycles, so the reads stay inside it
            fork
                directed_seq.start(env.cmac_agt.sqr);
                status_seq.start(env.csr_agt.sqr);
            join
            status_seq.num_accesses = 150;      // back to the class defaults for phase 13
            status_seq.max_gap      = 30;

            // 12) a LEN_ERR result and a W1C clear of LEN_ERR in the same cycle: the set wins (RG-07)
            `uvm_info("run_phase", "Phase 12: LEN_ERR set and W1C clear in the same cycle", UVM_LOW)
            directed_seq.kind = LEN_ERR_W1C;
            corner_seq.kind   = CSR_W1C_LEN_ERR;
            fork
                directed_seq.start(env.cmac_agt.sqr);
                corner_seq.start(env.csr_agt.sqr);
            join

            // 13) random resets during traffic and register reads (RS-01..RS-04)
            `uvm_info("run_phase", "Phase 13: random resets", UVM_LOW)
            set_traffic(300, 30, LEN_SHORT, READY_RANDOM, 30, 0);
            main_seq.ready_pct    = 60;
            main_seq.random_reset = 1;
            fork
                main_seq.start(env.cmac_agt.sqr);
                status_seq.start(env.csr_agt.sqr);
            join
            main_seq.random_reset = 0;

            // 14) resets at chosen moments (RS-02): results inside the pipeline, FIFO full with
            //     m_tready low, and during an AXI4-Lite write (B held, or AW taken and W late) or read
            `uvm_info("run_phase", "Phase 14: reset corners", UVM_LOW)
            directed_seq.kind = RESET_CORNERS;
            directed_seq.start(env.cmac_agt.sqr);
            foreach (held_kinds[i]) begin
                corner_seq.kind        = held_kinds[i];
                corner_seq.hold_cycles = 12;
                fork
                    corner_seq.start(env.csr_agt.sqr);     // the access is taken at the next edge
                    begin
                        repeat (4) @(negedge cmac_cfg.cmac_vif.clk);
                        do_reset();                         // lands while the access is still open
                    end
                join
            end

            // 15) let the last results reach the scoreboard, then read the counters once more
            `uvm_info("run_phase", "Phase 15: drain", UVM_LOW)
            repeat (LATENCY + FIFO_DEPTH + 10) @(negedge cmac_cfg.cmac_vif.clk);
            status_seq.num_accesses = 3;
            status_seq.max_gap      = 0;
            status_seq.start(env.csr_agt.sqr);

            `uvm_info("run_phase", "Stimulus Generation End", UVM_LOW)
            phase.drop_objection(this);
        endtask

        // the knobs of main_seq for the next phase
        function void set_traffic(int unsigned packets, int unsigned cfg_change_pct, len_mode_e len_mode,
                                  ready_mode_e ready_mode, int unsigned gap_pct, bit corner);
            main_seq.num_packets    = packets;
            main_seq.cfg_change_pct = cfg_change_pct;
            main_seq.len_mode       = len_mode;
            main_seq.ready_mode     = ready_mode;
            main_seq.gap_pct        = gap_pct;
            main_seq.corner         = corner;
        endfunction

        // reset the DUT, and the register model with it
        task do_reset();
            reset_seq.start(env.cmac_agt.sqr);
            env.ral.reset();
        endtask

        // a CFG write from the test itself
        task write_cfg(bit [31:0] value);
            uvm_status_e status;
            env.ral.cfg.write(status, value);
        endtask
    endclass
endpackage
