package csr_monitor_pkg;
    import csr_seq_item_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    class csr_monitor extends uvm_monitor;
        `uvm_component_utils(csr_monitor)

        virtual csr_if csr_vif;
        csr_seq_item   rsp_seq_item;
        uvm_analysis_port #(csr_seq_item) mon_ap;

        function new(string name = "csr_monitor", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            mon_ap = new("mon_ap", this);
        endfunction

        // one item per clock cycle, sampled at the rising edge (the handshake edge),
        // the same edge as cmac_monitor, so the scoreboard can pair the two streams
        task run_phase(uvm_phase phase);
            super.run_phase(phase);
            forever begin
                @(posedge csr_vif.clk);
                rsp_seq_item = csr_seq_item::type_id::create("rsp_seq_item");
                rsp_seq_item.aresetn = csr_vif.aresetn;
                rsp_seq_item.awvalid = csr_vif.awvalid;
                rsp_seq_item.awready = csr_vif.awready;
                rsp_seq_item.awaddr  = csr_vif.awaddr;
                rsp_seq_item.wvalid  = csr_vif.wvalid;
                rsp_seq_item.wready  = csr_vif.wready;
                rsp_seq_item.wdata   = csr_vif.wdata;
                rsp_seq_item.wstrb   = csr_vif.wstrb;
                rsp_seq_item.bvalid  = csr_vif.bvalid;
                rsp_seq_item.bready  = csr_vif.bready;
                rsp_seq_item.bresp   = csr_vif.bresp;
                rsp_seq_item.arvalid = csr_vif.arvalid;
                rsp_seq_item.arready = csr_vif.arready;
                rsp_seq_item.araddr  = csr_vif.araddr;
                rsp_seq_item.rvalid  = csr_vif.rvalid;
                rsp_seq_item.rready  = csr_vif.rready;
                rsp_seq_item.rdata   = csr_vif.rdata;
                rsp_seq_item.rresp   = csr_vif.rresp;
                mon_ap.write(rsp_seq_item);
                `uvm_info("run_phase", rsp_seq_item.convert2string(), UVM_DEBUG)
            end
        endtask
    endclass
endpackage
