package cmac_sequencer_pkg;
    import cmac_seq_item_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    class cmac_sequencer extends uvm_sequencer #(cmac_seq_item);
        `uvm_component_utils(cmac_sequencer)

        function new (string name = "cmac_sequencer", uvm_component parent = null);
            super.new(name, parent);
        endfunction
    endclass
endpackage
