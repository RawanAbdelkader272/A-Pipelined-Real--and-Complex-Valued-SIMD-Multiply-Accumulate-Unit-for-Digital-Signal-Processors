package cmac_pkt_item_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import cmac_shared_pkg::*;

// One packet as the scoreboard saw it: its configuration snapshot, its beats and the
// golden model's result. Sent to the packet coverage collector once the result is checked.
class cmac_pkt_item extends uvm_sequence_item;
    `uvm_object_utils(cmac_pkt_item)

    // configuration snapshot (PK-02, PK-03)
    mode_e           mode;
    rnd_e            rnd;
    bit              sat_en;
    bit [5:0]        shift;

    // the packet
    bit [127:0]      beats [$];        // the first 256 beats (enough for operand coverage)
    int unsigned     n_beats;
    longint unsigned first_cyc;        // cycle its first beat was taken
    longint unsigned tlast_cyc;        // cycle its TLAST beat was taken
    int unsigned     idle_cycles;      // cycles inside the packet with no beat taken
    bit              b2b;              // first beat right after the previous TLAST (PK-05)
    int              cfg_delta;        // first-beat cycle minus the nearest CFG write's BVALID cycle
    bit              cfg_delta_valid;  // a CFG write was within 3 cycles of the first beat
    bit              cfg_write_inside; // a CFG write took effect while the packet was open

    // golden model result
    bit [63:0]       exp_tdata;
    bit [4:0]        exp_tuser;        // {LEN_ERR, OVF[3:0]}
    longint          w  [4];           // exact wide results
    longint          yw [4];           // rounded values before saturation

    function new(string name = "cmac_pkt_item");
        super.new(name);
    endfunction

    function bit len_err();
        return exp_tuser[4];
    endfunction

    function int unsigned fields_used();
        case (mode)
            REAL4:   return 4;
            DOT4:    return 1;
            default: return 2;
        endcase
    endfunction

    function string convert2string();
        return $sformatf("%s %s rnd = %s sat = %0b shift = %0d, N = %0d (cycles %0d..%0d), expected tdata = 0x%016h tuser = 0b%05b",
                         super.convert2string(), mode.name(), rnd.name(), sat_en, shift, n_beats,
                         first_cyc, tlast_cyc, exp_tdata, exp_tuser);
    endfunction
endclass
endpackage
