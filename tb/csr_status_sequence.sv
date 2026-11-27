package csr_status_sequence_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import csr_seq_item_pkg::*;
    import cmac_shared_pkg::*;
    import cmac_reg_block_pkg::*;

    // STATUS, BEAT_CNT and RESULT_CNT read at random moments (the scoreboard checks every value
    // exactly) and W1C clears of the sticky flags, some of them landing in the same cycle as a
    // hardware set (RG-07). Run in parallel with traffic.
    class csr_status_sequence extends uvm_sequence #(csr_seq_item);
        `uvm_object_utils(csr_status_sequence)

        csr_seq_item   seq_item;
        cmac_reg_block ral;
        virtual csr_if csr_vif;      // only to wait clock cycles between accesses

        int num_accesses = 150;
        int max_gap      = 30;

        function new(string name = "csr_status_sequence");
            super.new(name);
        endfunction

        task body();
            uvm_status_e   status;
            uvm_reg_data_t value;
            seq_item = csr_seq_item::type_id::create("seq_item");
            repeat (num_accesses) begin
                repeat ($urandom_range(max_gap, 0)) @(negedge csr_vif.clk);
                randcase
                    3: ral.status.read(status, value, .parent(this));
                    2: ral.beat_cnt.read(status, value, .parent(this));
                    2: ral.result_cnt.read(status, value, .parent(this));
                    1: ral.cfg.read(status, value, .parent(this));
                    3: begin
                           // W1C: clear OVF, LEN_ERR, both, or write 0 (no effect)
                           start_item(seq_item);
                           assert(seq_item.randomize() with { op == CSR_WRITE; addr == STATUS_ADDR;
                                                              data[31:2] == 0; });
                           finish_item(seq_item);
                       end
                endcase
            end
        endtask
    endclass
endpackage
