package csr_corner_sequence_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import csr_seq_item_pkg::*;
    import cmac_shared_pkg::*;

    // Directed AXI4-Lite accesses for the corners the other CSR sequences cannot reach:
    //   CSR_BACK_TO_BACK  two writes / two reads back to back: the second request waits while the
    //                     DUT's READY is low (IF-03: c_aw_hold, c_w_hold, c_ar_hold)
    //   CSR_HELD_WRITE    one write whose BREADY is held low for hold_cycles: a reset in that time
    //                     lands during a write (cp_rst_axil_wr)
    //   CSR_HELD_AW       one write whose AW is taken and whose W comes hold_cycles later: the
    //                     DUT holds the address alone (cp_rst_axil_wr, aw_held)
    //   CSR_HELD_READ     one read whose RREADY is held low for hold_cycles (cp_rst_axil_rd)
    //   CSR_W1C_LEN_ERR   waits for W1C_EVENT, then clears STATUS.LEN_ERR at once, in the cycle a
    //                     LEN_ERR result sets it (RG-07: c_status_set_wins_len_err)
    // Raw accesses, not through the register model: CSR_BACK_TO_BACK writes CFG behind its back,
    // so the test resets the DUT and the model after it.
    class csr_corner_sequence extends uvm_sequence #(csr_seq_item);
        `uvm_object_utils(csr_corner_sequence)

        csr_seq_item seq_item;
        csr_corner_e kind        = CSR_BACK_TO_BACK;
        int unsigned hold_cycles = 12;   // CSR_HELD_*: how long the access stays open
        int unsigned num_b2b     = 40;   // CSR_BACK_TO_BACK: overlap items (each one = two accesses)

        function new(string name = "csr_corner_sequence");
            super.new(name);
        endfunction

        task body();
            seq_item = csr_seq_item::type_id::create("seq_item");
            case (kind)
                CSR_BACK_TO_BACK: back_to_back();
                CSR_HELD_WRITE:   held_access(CSR_WRITE, 0);
                CSR_HELD_AW:      held_access(CSR_WRITE, 1);
                CSR_HELD_READ:    held_access(CSR_READ,  0);
                CSR_W1C_LEN_ERR:  w1c_len_err();
            endcase
        endtask

        task back_to_back();
            // the first response waits 0..6 cycles; first and second access to any register
            // (unmapped included), so every response combination shows up on the second access
            seq_item.no_overlap_c.constraint_mode(0);
            seq_item.mapped_c.constraint_mode(0);
            seq_item.no_delay_c.constraint_mode(0);
            repeat (num_b2b) begin
                start_item(seq_item);
                assert(seq_item.randomize() with {
                    overlap == 1;
                    op inside {CSR_WRITE, CSR_READ};
                    addr[1:0] == 2'b00;   addr[11:2]  dist {[0:5] :/ 85, [6:1023] :/ 15};
                    addr2[1:0] == 2'b00;  addr2[11:2] dist {[0:5] :/ 85, [6:1023] :/ 15};
                    // STATUS writes: clear nothing, the flags stay as the traffic left them
                    (op == CSR_WRITE && addr[11:2]  == STATUS_ADDR[11:2]) -> data[1:0]  == 2'b00;
                    (op == CSR_WRITE && addr2[11:2] == STATUS_ADDR[11:2]) -> data2[1:0] == 2'b00;
                    aw_delay == 0;  w_delay == 0;  ar_delay == 0;
                    b_delay inside {[0:6]};
                    r_delay inside {[0:6]};
                });
                finish_item(seq_item);
                `uvm_info("back_to_back", seq_item.convert2string_stimulus(), UVM_HIGH)
            end
            seq_item.no_delay_c.constraint_mode(1);
            seq_item.mapped_c.constraint_mode(1);
            seq_item.no_overlap_c.constraint_mode(1);
        endtask

        // one access kept open for hold_cycles; a reset is expected to cut it short
        task held_access(csr_op_e op, bit late_w);
            start_item(seq_item);
            seq_item.no_delay_c.constraint_mode(0);
            assert(seq_item.randomize() with {
                op == local::op;
                addr == ((op == CSR_WRITE) ? STATUS_ADDR : BEAT_CNT_ADDR);
                data == 32'd0;                      // a STATUS write of 0 changes nothing
                aw_delay == 0;  ar_delay == 0;
                w_delay  == (late_w ? hold_cycles : 0);
                b_delay  == (late_w ? 0 : hold_cycles);
                r_delay  == hold_cycles;
            });
            seq_item.no_delay_c.constraint_mode(1);
            finish_item(seq_item);
            if (!seq_item.aborted)
                `uvm_warning("held_access", $sformatf("%s was not cut by a reset: %s", kind.name(), seq_item.convert2string_stimulus()))
        endtask

        // W1C of LEN_ERR, started in the cycle the stream sequence picked (no delays: AW and W are
        // taken at the next rising edge, the clear is in that cycle)
        task w1c_len_err();
            uvm_event ev = uvm_event_pool::get_global(W1C_EVENT);
            ev.wait_trigger();
            start_item(seq_item);
            assert(seq_item.randomize() with { op == CSR_WRITE; addr == STATUS_ADDR; data == 32'h2; strb == 4'hF; });
            finish_item(seq_item);
        endtask
    endclass
endpackage
