package cmac_int_config_obj_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    class cmac_int_config_obj extends uvm_object;
        `uvm_object_utils(cmac_int_config_obj)

        uvm_active_passive_enum is_active;   // always UVM_PASSIVE: nothing to drive

        // virtual interface
        virtual cmac_int_if int_vif;

        function new(string name = "cmac_int_config_obj");
            super.new(name);
        endfunction
    endclass
endpackage
