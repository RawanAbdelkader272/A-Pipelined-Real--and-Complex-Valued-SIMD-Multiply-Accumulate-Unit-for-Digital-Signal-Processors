package csr_reg_adapter_pkg;
    import csr_seq_item_pkg::*;
    import cmac_shared_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    // Register layer <-> csr_seq_item. Every RAL read()/write() becomes one csr access.
    class csr_reg_adapter extends uvm_reg_adapter;
        `uvm_object_utils(csr_reg_adapter)

        function new(string name = "csr_reg_adapter");
            super.new(name);
            supports_byte_enable = 1;   // field writes honour WSTRB (RG-03)
            provides_responses   = 0;   // the driver fills in the item before item_done()
        endfunction

        virtual function uvm_sequence_item reg2bus(const ref uvm_reg_bus_op rw);
            csr_seq_item item = csr_seq_item::type_id::create("item");
            item.op       = (rw.kind == UVM_WRITE) ? CSR_WRITE : CSR_READ;
            item.addr     = rw.addr[11:0];
            item.data     = rw.data[31:0];
            item.strb     = (rw.kind == UVM_WRITE) ? rw.byte_en[3:0] : 4'h0;
            // register accesses get a little random channel timing too
            item.aw_delay = $urandom_range(2, 0);
            item.w_delay  = $urandom_range(2, 0);
            item.ar_delay = $urandom_range(2, 0);
            item.b_delay  = $urandom_range(2, 0);
            item.r_delay  = $urandom_range(2, 0);
            return item;
        endfunction

        virtual function void bus2reg(uvm_sequence_item bus_item, ref uvm_reg_bus_op rw);
            csr_seq_item item;
            if (!$cast(item, bus_item)) begin
                `uvm_fatal("bus2reg", "not a csr_seq_item")
                return;
            end
            rw.kind    = (item.op == CSR_READ) ? UVM_READ : UVM_WRITE;
            rw.addr    = {item.addr[11:2], 2'b00};         // address bits [1:0] are ignored (spec 4.1)
            rw.data    = (item.op == CSR_READ) ? item.read_data : item.data;
            rw.byte_en = (item.op == CSR_READ) ? 'hF : item.strb;
            rw.status  = (!item.aborted && ((item.op == CSR_READ) ? item.rd_resp : item.wr_resp) == 2'b00)
                         ? UVM_IS_OK : UVM_NOT_OK;
        endfunction
    endclass
endpackage
