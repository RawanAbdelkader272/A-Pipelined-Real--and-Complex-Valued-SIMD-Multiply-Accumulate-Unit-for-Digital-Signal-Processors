package cmac_int_seq_item_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

class cmac_int_seq_item extends uvm_sequence_item;
    `uvm_object_utils(cmac_int_seq_item)

    // internal signals of one clock cycle (read only)
    logic       aresetn;
    logic       m_tready;
    logic       in_pkt;
    logic [4:0] inflight;
    logic [4:0] fifo_count;
    logic       set_ovf, clr_ovf, set_len_err, clr_len_err;
    logic       wr_busy, rd_busy;

    function new(string name = "cmac_int_seq_item");
        super.new(name);
    endfunction

    function string convert2string();
        return $sformatf("%s aresetn = %0b, in_pkt = %0b, inflight = %0d, fifo_count = %0d, set/clr ovf = %0b/%0b, set/clr len_err = %0b/%0b",
                         super.convert2string(), aresetn, in_pkt, inflight, fifo_count, set_ovf, clr_ovf, set_len_err, clr_len_err);
    endfunction
endclass
endpackage
