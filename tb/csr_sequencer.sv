package csr_sequencer_pkg;
    import csr_seq_item_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    class csr_sequencer extends uvm_sequencer #(csr_seq_item);
        `uvm_component_utils(csr_sequencer)

        function new (string name = "csr_sequencer", uvm_component parent = null);
            super.new(name, parent);
        endfunction
    endclass
endpackage
