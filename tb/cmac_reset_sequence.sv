package cmac_reset_sequence_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import cmac_seq_item_pkg::*;
    import cmac_shared_pkg::*;

    class cmac_reset_sequence extends uvm_sequence #(cmac_seq_item);
        `uvm_object_utils(cmac_reset_sequence)

        cmac_seq_item seq_item;

        function new(string name = "cmac_reset_sequence");
            super.new(name);
        endfunction

        task body();
            seq_item = cmac_seq_item::type_id::create("seq_item");

            // reset is forced here, not randomized
            seq_item.no_reset_c.constraint_mode(0);
            seq_item.reset_c.constraint_mode(0);

            repeat (2) begin
                start_item(seq_item);
                assert(seq_item.randomize() with { rst_n == 0; });
                finish_item(seq_item);
            end

            // leave the bus idle and out of reset: no beat offered, results free to leave
            start_item(seq_item);
            seq_item.rst_n    = 1;
            seq_item.s_tvalid = 0;
            seq_item.s_tlast  = 0;
            seq_item.m_tready = 1;
            finish_item(seq_item);
        endtask
    endclass
endpackage
