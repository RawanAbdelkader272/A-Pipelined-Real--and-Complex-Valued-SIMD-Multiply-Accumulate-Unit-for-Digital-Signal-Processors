package csr_config_obj_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    class csr_config_obj extends uvm_object;
        `uvm_object_utils(csr_config_obj)

        uvm_active_passive_enum is_active;

        // virtual interface
        virtual csr_if csr_vif;

        function new(string name = "csr_config_obj");
            super.new(name);
        endfunction
    endclass
endpackage
