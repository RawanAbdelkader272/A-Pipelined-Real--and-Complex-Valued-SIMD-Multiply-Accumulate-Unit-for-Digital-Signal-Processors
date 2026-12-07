package csr_cfg_sequence_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import csr_seq_item_pkg::*;
    import cmac_shared_pkg::*;
    import cmac_reg_block_pkg::*;

    // Random CFG writes through the register model at random moments, run in parallel
    // with traffic: they land inside open packets (PK-02) and right at first beats (PK-03)
    class csr_cfg_sequence extends uvm_sequence #(csr_seq_item);
        `uvm_object_utils(csr_cfg_sequence)

        cmac_reg_block ral;
        virtual csr_if csr_vif;      // only to wait clock cycles between writes
        bit            cplx_only;

        int num_writes = 100;
        int max_gap    = 20;         // idle cycles between two writes: 0..max_gap

        function new(string name = "csr_cfg_sequence");
            super.new(name);
        endfunction

        task body();
            uvm_status_e status;
            bit [1:0]    mode, rnd;
            bit          sat;
            bit [5:0]    shift;
            repeat (num_writes) begin
                repeat ($urandom_range(max_gap, 0)) @(negedge csr_vif.clk);
                assert(std::randomize(mode, rnd, sat, shift) with {
                    shift dist {15 := 40, [0:14] :/ 30, [16:63] :/ 30};
                    cplx_only -> mode[1] == 1'b1;
                });
                ral.cfg.write(status, {18'd0, shift, 3'd0, sat, rnd, mode}, .parent(this));
            end
        endtask
    endclass
endpackage
