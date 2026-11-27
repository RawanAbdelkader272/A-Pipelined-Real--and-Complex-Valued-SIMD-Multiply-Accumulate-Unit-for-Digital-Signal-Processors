package csr_access_sequence_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import csr_seq_item_pkg::*;
    import cmac_shared_pkg::*;

    // Direct AXI4-Lite accesses, without the register model, for what it cannot express:
    // unmapped addresses, WSTRB patterns, channel order and delays, a read during a write.
    class csr_access_sequence extends uvm_sequence #(csr_seq_item);
        `uvm_object_utils(csr_access_sequence)

        csr_seq_item seq_item;

        int num_random = 200;   // random accesses at the end

        function new(string name = "csr_access_sequence");
            super.new(name);
        endfunction

        task body();
            bit [11:0] addrs [$]  = {ID_ADDR, HWCFG_ADDR, CFG_ADDR, STATUS_ADDR, BEAT_CNT_ADDR, RESULT_CNT_ADDR,
                                     12'h018, 12'h100, 12'h7F0, 12'hFFC};
            bit [3:0]  strbs [$]  = {4'h0, 4'h1, 4'h2, 4'h4, 4'h8, 4'h3, 4'h5, 4'h6, 4'h9, 4'hC, 4'hF};

            seq_item = csr_seq_item::type_id::create("seq_item");

            // 1) every register and the unmapped space: read, write, read back
            //    (RO registers ignore the write, unmapped addresses answer SLVERR: RG-02, RG-04)
            seq_item.mapped_c.constraint_mode(0);
            foreach (addrs[i]) begin
                access(CSR_READ,  addrs[i]);
                access(CSR_WRITE, addrs[i]);
                access(CSR_READ,  addrs[i]);
            end
            // address bits [1:0] are ignored (spec 4.1)
            access(CSR_READ,  12'h00B);
            access(CSR_WRITE, 12'h00A);
            access(CSR_READ,  CFG_ADDR);

            // 2) WSTRB patterns on CFG and STATUS, WSTRB = 0 included (RG-03)
            seq_item.strb_c.constraint_mode(0);
            foreach (strbs[i]) begin
                start_item(seq_item);
                assert(seq_item.randomize() with { op == CSR_WRITE; addr == CFG_ADDR; strb == strbs[i]; });
                finish_item(seq_item);
                access(CSR_READ, CFG_ADDR);
                start_item(seq_item);
                assert(seq_item.randomize() with { op == CSR_WRITE; addr == STATUS_ADDR; strb == strbs[i]; });
                finish_item(seq_item);
                access(CSR_READ, STATUS_ADDR);
            end
            seq_item.strb_c.constraint_mode(1);
            seq_item.mapped_c.constraint_mode(1);

            // 3) channel delays: AW and W in either order, late BREADY / RREADY (IF-03)
            seq_item.no_delay_c.constraint_mode(0);
            seq_item.delay_c.constraint_mode(1);
            repeat (60) begin
                start_item(seq_item);
                assert(seq_item.randomize() with { op inside {CSR_READ, CSR_WRITE}; });
                finish_item(seq_item);
            end

            // 4) a write and a read in progress at the same time (IF-04)
            repeat (40) begin
                start_item(seq_item);
                assert(seq_item.randomize() with { op == CSR_WRITE_READ; });
                finish_item(seq_item);
            end

            // 5) everything random, unmapped addresses and partial strobes included
            seq_item.mapped_c.constraint_mode(0);
            seq_item.strb_c.constraint_mode(0);
            repeat (num_random) begin
                start_item(seq_item);
                assert(seq_item.randomize() with {
                    addr[11:2]  dist {[0:5] :/ 85, [6:1023] :/ 15};
                    raddr[11:2] dist {[0:5] :/ 85, [6:1023] :/ 15};
                    strb dist {4'hF := 70, [4'h0:4'hE] :/ 30};
                });
                finish_item(seq_item);
            end
            seq_item.mapped_c.constraint_mode(1);
            seq_item.strb_c.constraint_mode(1);
            seq_item.delay_c.constraint_mode(0);
            seq_item.no_delay_c.constraint_mode(1);
        endtask

        // one access with random data and no delays
        task access(csr_op_e op, bit [11:0] a);
            start_item(seq_item);
            assert(seq_item.randomize() with { op == local::op; addr == a; });
            finish_item(seq_item);
        endtask
    endclass
endpackage
