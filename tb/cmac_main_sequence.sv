package cmac_main_sequence_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import cmac_seq_item_pkg::*;
    import cmac_shared_pkg::*;
    import cmac_reg_block_pkg::*;

    class cmac_main_sequence extends uvm_sequence #(cmac_seq_item);
        `uvm_object_utils(cmac_main_sequence)

        cmac_seq_item  seq_item;
        cmac_reg_block ral;            // CFG writes between packets go through the register model
        bit            cplx_only;      // the build accepts only the complex modes

        // knobs of this run (vplan 5); ready_mode/ready_pct may be changed while it runs
        int unsigned   num_packets    = 200;   // packets to complete (a reset-aborted packet does not count)
        int unsigned   cfg_change_pct = 30;    // % of packets preceded by a random CFG write
        len_mode_e     len_mode       = LEN_MIXED;
        ready_mode_e   ready_mode     = READY_ALWAYS;
        int unsigned   ready_pct      = 90;
        int unsigned   gap_pct        = 30;
        bit            corner         = 0;     // corner-value operands (80%)
        bit            random_reset   = 0;     // rare random resets

        function new(string name = "cmac_main_sequence");
            super.new(name);
        endfunction

        task body();
            bit cfg_decided = 0;   // the CFG change before the next packet has been decided

            seq_item = cmac_seq_item::type_id::create("seq_item");
            seq_item.len_mode = len_mode;
            seq_item.gap_pct  = gap_pct;
            seq_item.operand_c.constraint_mode(!corner);
            seq_item.corner_c.constraint_mode(corner);
            seq_item.reset_c.constraint_mode(random_reset);
            seq_item.no_reset_c.constraint_mode(!random_reset);
            update_mode_hint();

            while (seq_item.packets_done < num_packets) begin
                // between packets (nothing open, nothing pending): maybe a new configuration
                if (!seq_item.packet_open && !seq_item.hold && !cfg_decided) begin
                    cfg_decided = 1;
                    if (ral != null && $urandom_range(99, 0) < cfg_change_pct) write_random_cfg();
                end

                seq_item.ready_mode = ready_mode;
                seq_item.ready_pct  = ready_pct;
                start_item(seq_item);
                assert(seq_item.randomize());
                finish_item(seq_item);
                seq_item.update_state();     // the driver told us whether the beat was taken

                if (seq_item.packet_open) cfg_decided = 0;
            end

            // end at a packet boundary, with the bus idle
            send_idle();
        endtask

        // one cycle with no beat offered and m_tready high: the pins stay like this
        // while no sequence is running on this sequencer
        task send_idle();
            start_item(seq_item);
            seq_item.rst_n    = 1;
            seq_item.s_tvalid = 0;
            seq_item.s_tlast  = 0;
            seq_item.m_tready = 1;
            finish_item(seq_item);
            seq_item.update_state();
        endtask

        // a random CFG value (vplan 5): SHIFT is 15 in 40% of the cases
        task write_random_cfg();
            uvm_status_e status;
            bit [1:0]    mode, rnd;
            bit          sat;
            bit [5:0]    shift;
            bit          use15;

            send_idle();   // nothing on the bus while the register write is in flight
            assert(std::randomize(mode, rnd, sat, shift, use15) with {
                use15 dist {1 := 40, 0 := 60};
                use15 -> shift == 15;
                cplx_only -> mode[1] == 1'b1;
            });
            ral.cfg.write(status, {18'd0, shift, 3'd0, sat, rnd, mode}, .parent(this));
            update_mode_hint();
        endtask

        // the item randomizes the fields the current mode ignores fully (FMT-01)
        function void update_mode_hint();
            if (ral != null) seq_item.cfg_mode = mode_e'(ral.cfg.get_mirrored_value() & 2'b11);
        endfunction
    endclass
endpackage
