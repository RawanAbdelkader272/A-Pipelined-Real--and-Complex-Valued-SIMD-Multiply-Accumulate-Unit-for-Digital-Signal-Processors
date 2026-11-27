package csr_seq_item_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import cmac_shared_pkg::*;

class csr_seq_item extends uvm_sequence_item;
    `uvm_object_utils(csr_seq_item)

    // one register access (driver and register layer)
    rand csr_op_e     op;          // read, write, or a write and a read at the same time
    rand bit [11:0]   addr;        // write address (CSR_WRITE, CSR_WRITE_READ) or read address (CSR_READ)
    rand bit [11:0]   raddr;       // read address of a CSR_WRITE_READ
    rand bit [31:0]   data;        // write data
    rand bit [3:0]    strb;        // write strobes
    rand int unsigned aw_delay, w_delay, ar_delay;   // cycles before each VALID goes high
    rand int unsigned b_delay, r_delay;              // cycles before BREADY / RREADY go high
    rand bit          overlap;     // a second access of the same kind follows while the first response waits
    rand bit [11:0]   addr2;       // address of the second access (overlap)
    rand bit [31:0]   data2;       // write data of the second access (overlap)
    // results, written by the driver
    bit [31:0]        read_data;
    bit [1:0]         wr_resp, rd_resp;
    bit [31:0]        read_data2;  // second access of an overlap item
    bit [1:0]         wr_resp2, rd_resp2;
    bit               aborted;     // a reset hit the access

    // pins, sampled by the monitor in one clock cycle
    logic        aresetn;
    logic        awvalid, awready, wvalid, wready, bvalid, bready;
    logic        arvalid, arready, rvalid, rready;
    logic [11:0] awaddr, araddr;
    logic [31:0] wdata, rdata;
    logic [3:0]  wstrb;
    logic [1:0]  bresp, rresp;

    function new(string name = "csr_seq_item");
        super.new(name);
        delay_c.constraint_mode(0);   // no channel delays by default
    endfunction

    function string convert2string();
        return $sformatf("%s aresetn = %0b, aw = %0b/%0b 0x%03h, w = %0b/%0b 0x%08h %04b, b = %0b/%0b %02b, ar = %0b/%0b 0x%03h, r = %0b/%0b 0x%08h %02b",
                         super.convert2string(), aresetn, awvalid, awready, awaddr, wvalid, wready, wdata, wstrb,
                         bvalid, bready, bresp, arvalid, arready, araddr, rvalid, rready, rdata, rresp);
    endfunction

    function string convert2string_stimulus();
        string s = $sformatf("%s addr = 0x%03h, raddr = 0x%03h, data = 0x%08h, strb = %04b -> read_data = 0x%08h, wr_resp = %02b, rd_resp = %02b",
                             op.name(), addr, raddr, data, strb, read_data, wr_resp, rd_resp);
        if (overlap) s = {s, $sformatf(", then addr2 = 0x%03h, data2 = 0x%08h -> read_data2 = 0x%08h, wr_resp2 = %02b, rd_resp2 = %02b",
                                       addr2, data2, read_data2, wr_resp2, rd_resp2)};
        return {s, aborted ? " (aborted by reset)" : ""};
    endfunction

//------------------------------ constraints start ------------------------\\

    // 1- mapped, word-aligned addresses (turned off to reach the unmapped space)
    constraint mapped_c {
        addr[1:0]  == 2'b00;  addr[11:2]  <= 5;
        raddr[1:0] == 2'b00;  raddr[11:2] <= 5;
        addr2[1:0] == 2'b00;  addr2[11:2] <= 5;
    }

    // 2- full-word writes (turned off to exercise WSTRB)
    constraint strb_c { strb == 4'hF; }

    // 3- no channel delays (turned off together with turning delay_c on)
    constraint no_delay_c {
        aw_delay == 0;  w_delay == 0;  ar_delay == 0;  b_delay == 0;  r_delay == 0;
    }

    // 4- channel delays: mostly none, some short, a few long (AW and W in either order)
    constraint delay_c {
        aw_delay dist {0 := 60, [1:3] :/ 30, [4:8] :/ 10};
        w_delay  dist {0 := 60, [1:3] :/ 30, [4:8] :/ 10};
        ar_delay dist {0 := 60, [1:3] :/ 30, [4:8] :/ 10};
        b_delay  dist {0 := 60, [1:3] :/ 30, [4:8] :/ 10};
        r_delay  dist {0 := 60, [1:3] :/ 30, [4:8] :/ 10};
    }

    // 5- operation mix
    constraint op_c { op dist {CSR_WRITE := 45, CSR_READ := 45, CSR_WRITE_READ := 10}; }

    // 6- one access per item (turned off by csr_corner_sequence for back-to-back accesses,
    //    which are two writes or two reads, never a CSR_WRITE_READ)
    constraint no_overlap_c { overlap == 0; }
    constraint overlap_op_c { overlap -> op != CSR_WRITE_READ; }

//------------------------------ constraints end ---------------------------\\

endclass
endpackage
