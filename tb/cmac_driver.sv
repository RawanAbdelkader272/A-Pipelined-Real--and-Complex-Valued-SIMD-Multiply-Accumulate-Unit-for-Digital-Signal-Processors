package cmac_driver_pkg;
    import cmac_seq_item_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    class cmac_driver extends uvm_driver #(cmac_seq_item);
        `uvm_component_utils(cmac_driver)

        virtual cmac_if cmac_vif;       // virtual interface
        cmac_seq_item   stim_seq_item;  // sequence item

        function new(string name = "cmac_driver", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            super.run_phase(phase);
            forever begin
                stim_seq_item = cmac_seq_item::type_id::create("stim_seq_item");
                seq_item_port.get_next_item(stim_seq_item);

                // one item = one clock cycle: the reset and every stream input are driven together
                cmac_vif.aresetn  = stim_seq_item.rst_n;
                cmac_vif.s_tvalid = stim_seq_item.s_tvalid;
                cmac_vif.s_tdata  = stim_seq_item.s_tdata;
                cmac_vif.s_tlast  = stim_seq_item.s_tlast;
                cmac_vif.m_tready = stim_seq_item.m_tready;

                // s_tready is a flip-flop: the value seen now is the one the next rising edge
                // samples, so the sequence learns here whether this beat will be taken
                stim_seq_item.accepted = stim_seq_item.rst_n && stim_seq_item.s_tvalid &&
                                         (cmac_vif.s_tready === 1'b1);

                `uvm_info("run_phase", stim_seq_item.convert2string_stimulus(), UVM_HIGH)

                @(negedge cmac_vif.clk);
                seq_item_port.item_done();
            end
        endtask
    endclass
endpackage
