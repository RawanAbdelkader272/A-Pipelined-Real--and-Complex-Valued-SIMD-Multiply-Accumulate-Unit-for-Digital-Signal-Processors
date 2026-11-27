package cmac_seq_item_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import cmac_shared_pkg::*;

class cmac_seq_item extends uvm_sequence_item;
    `uvm_object_utils(cmac_seq_item)

    // inputs (one item = one clock cycle)
    rand bit               rst_n;
    rand bit               s_tvalid;
    rand bit signed [15:0] a [4];        // A0..A3 of the beat (spec 5.1)
    rand bit signed [15:0] b [4];        // B0..B3 of the beat
    rand int unsigned      pkt_len;      // length of a packet that starts in this cycle
    rand bit               m_tready;
    bit         [127:0]    s_tdata;      // {B3,B2,B1,B0,A3,A2,A1,A0}, built in post_randomize()
    bit                    s_tlast;

    // outputs (filled in by the monitor)
    logic                  s_tready;
    logic                  m_tvalid, m_tlast;
    logic       [63:0]     m_tdata;
    logic       [4:0]      m_tuser;

    // written by the driver: the beat of this cycle is taken at the next rising edge
    bit                    accepted;

    // stimulus knobs (not rand, set by the sequences)
    mode_e         cfg_mode   = REAL4;           // mode the DUT is in (complex modes ignore A2/A3/B2/B3)
    len_mode_e     len_mode   = LEN_MIXED;
    ready_mode_e   ready_mode = READY_ALWAYS;
    int unsigned   ready_pct  = 90;              // READY_RANDOM: % of cycles with m_tready high
    int unsigned   gap_pct    = 30;              // % of cycles with no beat offered
    int unsigned   fixed_len  = 0;               // != 0: every packet has this length
    bit            use_fixed  = 0;               // every beat is fixed_beat
    bit [127:0]    fixed_beat;
    bit [127:0]    directed_beats [$];           // != empty: the next packet is exactly these beats

    // packet state (not rand, kept by the item across cycles)
    bit            packet_open  = 0;  // the first beat of a packet has been offered
    bit            hold         = 0;  // the beat offered in the last cycle was not taken
    int unsigned   beat_idx     = 0;  // beat of the open packet being offered
    int unsigned   cur_len      = 0;  // length of the open packet
    int unsigned   packets_done = 0;  // packets whose TLAST beat was accepted
    bit            burst_level  = 1;  // READY_BURSTY: current m_tready level
    int unsigned   burst_left   = 0;  // READY_BURSTY: cycles left at this level

    function new(string name = "cmac_seq_item");
        super.new(name);
        corner_c.constraint_mode(0);  // the random operand profile is the default
        reset_c.constraint_mode(0);   // no random resets by default
    endfunction

    function string convert2string();
        return $sformatf("%s rst_n = %0b, s_tvalid = %0b, s_tready = %0b, s_tlast = %0b, s_tdata = 0x%032h, m_tvalid = %0b, m_tready = %0b, m_tdata = 0x%016h, m_tuser = 0b%05b",
                         super.convert2string(), rst_n, s_tvalid, s_tready, s_tlast, s_tdata, m_tvalid, m_tready, m_tdata, m_tuser);
    endfunction

    function string convert2string_stimulus();
        return $sformatf("rst_n = %0b, s_tvalid = %0b, s_tlast = %0b, s_tdata = 0x%032h, m_tready = %0b",
                         rst_n, s_tvalid, s_tlast, s_tdata, m_tready);
    endfunction

//------------------------------ constraints start ------------------------\\

    // 1- reset: off, except in the random reset phase (reset_c on, no_reset_c off)
    constraint no_reset_c { rst_n == 1; }
    constraint reset_c    { rst_n dist {1 := 999, 0 := 1}; }

    // 2- idle cycles inside and between packets
    constraint valid_c { s_tvalid dist {1 := 100 - gap_pct, 0 := gap_pct}; }

    // 3- operands, random profile: 40% corner values, 20% small values, 40% uniform.
    //    The fields a complex mode ignores stay fully random, so a design that reads
    //    the wrong field is caught (FMT-01).
    constraint operand_c {
        foreach (a[i]) if (!(cfg_mode inside {CPLX, CPLX_CONJ} && i >= 2))
            a[i] dist {-32768 := 8, -32767 := 5, -1 := 5, 0 := 6, 1 := 5, 32766 := 5, 32767 := 6,
                       [-16:-2] :/ 10, [2:16] :/ 10, [-32766:-17] :/ 20, [17:32765] :/ 20};
        foreach (b[i]) if (!(cfg_mode inside {CPLX, CPLX_CONJ} && i >= 2))
            b[i] dist {-32768 := 8, -32767 := 5, -1 := 5, 0 := 6, 1 := 5, 32766 := 5, 32767 := 6,
                       [-16:-2] :/ 10, [2:16] :/ 10, [-32766:-17] :/ 20, [17:32765] :/ 20};
    }

    // 4- operands, corner profile: 80% corner values (used instead of operand_c)
    constraint corner_c {
        foreach (a[i]) if (!(cfg_mode inside {CPLX, CPLX_CONJ} && i >= 2))
            a[i] dist {-32768 := 16, -32767 := 10, -1 := 10, 0 := 12, 1 := 10, 32766 := 10, 32767 := 12,
                       [-16:-2] :/ 5, [2:16] :/ 5, [-32766:-17] :/ 5, [17:32765] :/ 5};
        foreach (b[i]) if (!(cfg_mode inside {CPLX, CPLX_CONJ} && i >= 2))
            b[i] dist {-32768 := 16, -32767 := 10, -1 := 10, 0 := 12, 1 := 10, 32766 := 10, 32767 := 12,
                       [-16:-2] :/ 5, [2:16] :/ 5, [-32766:-17] :/ 5, [17:32765] :/ 5};
    }

    // 5- packet length, chosen when a packet starts
    constraint len_c {
        if (fixed_len != 0)             pkt_len == fixed_len;
        else if (len_mode == LEN_ONE)   pkt_len == 1;
        else if (len_mode == LEN_SHORT) pkt_len dist {1 := 40, [2:7] :/ 40, [8:16] :/ 20};
        else                            pkt_len dist {1 := 20, [2:7] :/ 30, [8:63] :/ 30,
                                                      [64:1023] :/ 15, [1024:4096] :/ 5};
    }

    // 6- m_tready (backpressure on the results)
    constraint ready_c {
        if (ready_mode == READY_ALWAYS)      m_tready == 1;
        else if (ready_mode == READY_STALL)  m_tready == 0;
        else if (ready_mode == READY_RANDOM) m_tready dist {1 := ready_pct, 0 := 100 - ready_pct};
        else                                 m_tready == burst_level;   // READY_BURSTY
    }

//------------------------------ constraints end ---------------------------\\

    function void pre_randomize();
        // AXI4-Stream: a beat that was offered and not taken is offered again, unchanged
        s_tvalid.rand_mode(!hold);
        a.rand_mode(!hold);
        b.rand_mode(!hold);
        // the length is chosen only when a new packet can start
        pkt_len.rand_mode(!packet_open && !hold);
    endfunction

    function void post_randomize();
        if (!rst_n) begin
            // reset: the open packet and the beat on the bus are lost
            packet_open = 0;
            hold        = 0;
            beat_idx    = 0;
            s_tvalid    = 0;
            s_tlast     = 0;
        end
        else if (!hold && s_tvalid) begin
            // a new beat: a packet opens with its first beat
            if (!packet_open) begin
                packet_open = 1;
                beat_idx    = 0;
                cur_len     = (directed_beats.size() != 0) ? directed_beats.size() : pkt_len;
            end
            if (directed_beats.size() != 0) s_tdata = directed_beats[beat_idx];
            else if (use_fixed)            s_tdata = fixed_beat;
            else                           s_tdata = {b[3], b[2], b[1], b[0], a[3], a[2], a[1], a[0]};
            s_tlast = (beat_idx == cur_len - 1);
        end
        else if (!s_tvalid) begin
            s_tlast = 0;
        end

        // READY_BURSTY: runs of m_tready high (1..100 cycles) and low (16..200 cycles)
        if (ready_mode == READY_BURSTY) begin
            if (burst_left == 0) begin
                burst_level = !burst_level;
                burst_left  = burst_level ? $urandom_range(100, 1) : $urandom_range(200, 16);
            end
            burst_left--;
        end
    endfunction

    // Called by the sequence after the driver applied the item: moves the packet on
    // if the beat was taken, or holds it for the next cycle if it was not.
    function void update_state();
        if (!rst_n) return;
        hold = s_tvalid && !accepted;
        if (s_tvalid && accepted) begin
            if (s_tlast) begin
                packet_open = 0;
                packets_done++;
                directed_beats.delete();
            end
            else beat_idx++;
        end
    endfunction

endclass
endpackage
