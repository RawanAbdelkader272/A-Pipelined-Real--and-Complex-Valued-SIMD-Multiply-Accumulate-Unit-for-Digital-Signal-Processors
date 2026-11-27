package cmac_config_obj_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    class cmac_config_obj extends uvm_object;
        `uvm_object_utils(cmac_config_obj)

        uvm_active_passive_enum is_active;

        // virtual interface
        virtual cmac_if cmac_vif;

        // build under test (tb_top parameters), needed by the scoreboard's model
        int mult_arch;   // 0 = 4M, 1 = 3M
        bit cplx_only;

        function new(string name = "cmac_config_obj");
            super.new(name);
        endfunction
    endclass
endpackage
