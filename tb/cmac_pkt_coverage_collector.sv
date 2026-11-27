package cmac_pkt_coverage_collector_pkg;
    import cmac_pkt_item_pkg::*;
    import cmac_shared_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    // Checked packets, one item per packet (from the scoreboard): configuration,
    // operands, packet shape and results (vplan 7.1)
    class cmac_pkt_coverage_collector extends uvm_component;
        `uvm_component_utils(cmac_pkt_coverage_collector)

        uvm_analysis_export   #(cmac_pkt_item) cov_export;
        uvm_tlm_analysis_fifo #(cmac_pkt_item) cov_fifo;

        cmac_pkt_item pkt;

        //---------------- values sampled per field / per beat ----------------//
        int unsigned field;          // operand field 0..7 = A0..A3, B0..B3
        int          value;          // its value
        int          ar, ai, br, bi; // complex operands of one beat
        bit          cplx;           // the packet is in a complex mode
        longint      w, yw;          // wide and rounded value of one result field
        int          y;              // the 16-bit result field
        int unsigned tie_cls;        // 0 no tie, 1 exact tie with q even, 2 with q odd
        bit          round_ovf;      // overflow caused only by the rounding increment
        int unsigned mag_cls;        // |w| class
        int unsigned gap_cls;        // 0 no idle cycle, 1 some, 2 mostly idle

        //-------------------------------- covergroups --------------------------------//

        // 1) configuration, once per packet
        covergroup cfg_cg;
            cp_mode : coverpoint pkt.mode {
                bins real4     = {REAL4};
                bins dot4      = {DOT4};
                bins complex      = {CPLX};
                bins complex_conj = {CPLX_CONJ};
            }
            cp_rnd : coverpoint pkt.rnd {
                bins trunc     = {TRUNC};
                bins half_up   = {HALF_UP};
                bins half_even = {HALF_EVEN};
                bins half_away = {HALF_AWAY};
            }
            cp_sat : coverpoint pkt.sat_en {
                bins wrap     = {0};
                bins saturate = {1};
            }
            cp_shift : coverpoint pkt.shift {
                bins s0 = {0};   bins s1 = {1};   bins s2_13 = {[2:13]};   bins s14 = {14};
                bins s15 = {15}; bins s16 = {16}; bins s17_30 = {[17:30]}; bins s31 = {31};
                bins s32_47 = {[32:47]}; bins s48_50 = {[48:50]}; bins s51_63 = {[51:63]};
            }
            cx_mode_rnd_sat : cross cp_mode, cp_rnd, cp_sat;
            cx_mode_shift   : cross cp_mode, cp_shift;
            // mode of each packet after the mode of the previous one
            cp_mode_trans : coverpoint pkt.mode {
                bins trans[] = (REAL4, DOT4, CPLX, CPLX_CONJ => REAL4, DOT4, CPLX, CPLX_CONJ);
            }
        endgroup

        // 2) operand values, once per beat and used field
        covergroup operand_cg;
            cp_field : coverpoint field { bins f[] = {[0:7]}; }
            cp_value : coverpoint value {
                bins min     = {-32768};
                bins neg_big = {[-32767:-16385]};
                bins neg     = {[-16384:-2]};
                bins m1      = {-1};
                bins zero    = {0};
                bins p1      = {1};
                bins pos     = {[2:16383]};
                bins pos_big = {[16384:32766]};
                bins max     = {32767};
            }
            cp_mode : coverpoint pkt.mode;
            cx_field_value_mode : cross cp_field, cp_value, cp_mode {
                // the complex modes use only A0, A1, B0, B1
                ignore_bins unused = binsof(cp_field) intersect {2, 3, 6, 7} &&
                                     binsof(cp_mode)  intersect {CPLX, CPLX_CONJ};
            }
        endgroup

        // 3) special complex beats: the v0 bug case and the 3M pre-adder limits
        covergroup beat_cg;
            cp_all_min : coverpoint (cplx && ar == -32768 && ai == -32768 && br == -32768 && bi == -32768) {
                bins hit = {1};                                  // EX-3
            }
            cp_ar_plus_ai : coverpoint (cplx && (ar + ai) == -65536) { bins min = {1}; }
            cp_br_plus_bi : coverpoint (cplx && (br + bi) == -65536) { bins min = {1}; }
            cp_bi_minus_br : coverpoint (cplx ? (bi - br) : 0) {
                bins pos_max = {65535};
                bins neg_max = {-65535};
            }
            cp_br_minus_bi : coverpoint (cplx ? (br - bi) : 0) {
                bins pos_max = {65535};
                bins neg_max = {-65535};
            }
        endgroup

        // 4) packet shape, once per packet
        covergroup packet_cg;
            cp_len : coverpoint pkt.n_beats {
                bins len_1          = {1};
                bins len_2          = {2};
                bins len_3_7        = {[3:7]};
                bins len_8_63       = {[8:63]};
                bins len_64_1023    = {[64:1023]};
                bins len_1024_65534 = {[1024:65534]};
                bins len_max        = {65535};        // MAX_LEN
                bins len_err        = {[65536:$]};    // LEN_ERR
            }
            cp_gaps : coverpoint gap_cls {
                bins no_gap = {0};
                bins some   = {1};
                bins mostly = {2};
            }
            cp_b2b : coverpoint pkt.b2b {
                bins after_gap    = {0};
                bins back_to_back = {1};
            }
            cp_mode : coverpoint pkt.mode;
            cx_len_mode : cross cp_len, cp_mode {
                // MAX_LEN and LEN_ERR packets are covered by cp_len alone (long packet phase)
                ignore_bins long = binsof(cp_len.len_max) || binsof(cp_len.len_err);
            }
        endgroup

        // 5) results, once per used field
        covergroup result_cg;
            cp_ovf : coverpoint ((yw > 32767) ? 2 : ((yw < -32768) ? 1 : 0)) {
                bins none = {0};
                bins neg  = {1};
                bins pos  = {2};
            }
            cp_sat  : coverpoint pkt.sat_en;
            cp_mode : coverpoint pkt.mode;
            cx_ovf_sat_mode : cross cp_ovf, cp_sat, cp_mode;

            cp_tie : coverpoint tie_cls {
                bins tie_q_even = {1};
                bins tie_q_odd  = {2};
            }
            cp_rnd    : coverpoint pkt.rnd;
            cp_w_sign : coverpoint (w < 0) {
                bins pos = {0};
                bins neg = {1};
            }
            cx_tie_rnd_sign : cross cp_tie, cp_rnd, cp_w_sign;

            // overflow caused only by the rounding increment, for each mode that can increment
            cp_round_ovf : coverpoint pkt.rnd iff (round_ovf) {
                bins half_up   = {HALF_UP};
                bins half_even = {HALF_EVEN};
                bins half_away = {HALF_AWAY};
            }
            // the accumulator's guard bits really used
            cp_w_mag : coverpoint mag_cls {
                bins lt_2_15 = {0};
                bins lt_2_31 = {1};
                bins lt_2_40 = {2};
                bins lt_2_46 = {3};
                bins ge_2_46 = {4};
            }
            cp_y_sign : coverpoint ((y < 0) ? 0 : ((y == 0) ? 1 : 2)) {
                bins neg  = {0};
                bins zero = {1};
                bins pos  = {2};
            }
        endgroup

        // 6) CFG writes against packets (PK-02, PK-03)
        covergroup cfg_pkt_cg;
            // first beat 1 cycle before, in, or 1 cycle after a CFG write's first BVALID cycle
            cp_boundary : coverpoint pkt.cfg_delta iff (pkt.cfg_delta_valid) {
                bins early  = {-1};
                bins same   = {0};
                bins after  = {1};
            }
            // a CFG write took effect while the packet was open
            cp_write_inside : coverpoint pkt.cfg_write_inside {
                bins inside_pkt = {1};
            }
        endgroup

        //----------------------------------------------------------------------------//

        function new(string name = "cmac_pkt_coverage_collector", uvm_component parent = null);
            super.new(name, parent);
            cfg_cg     = new();
            operand_cg = new();
            beat_cg    = new();
            packet_cg  = new();
            result_cg  = new();
            cfg_pkt_cg = new();
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            cov_export = new("cov_export", this);
            cov_fifo   = new("cov_fifo", this);
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            cov_export.connect(cov_fifo.analysis_export);
        endfunction

        task run_phase(uvm_phase phase);
            super.run_phase(phase);
            forever begin
                cov_fifo.get(pkt);
                sample_packet();
            end
        endtask

        function void sample_packet();
            cplx = (pkt.mode inside {CPLX, CPLX_CONJ});

            cfg_cg.sample();
            cfg_pkt_cg.sample();

            if (pkt.idle_cycles == 0)                                gap_cls = 0;
            else if (2 * pkt.idle_cycles < pkt.n_beats + pkt.idle_cycles) gap_cls = 1;
            else                                                     gap_cls = 2;
            packet_cg.sample();

            // operands: every used field of every stored beat
            foreach (pkt.beats[k]) begin
                for (int f = 0; f < 8; f++) begin
                    if (cplx && (f % 4) >= 2) continue;   // ignored by the complex modes
                    field = f;
                    value = int'($signed(pkt.beats[k][16*f +: 16]));
                    operand_cg.sample();
                end
                ar = int'($signed(pkt.beats[k][15:0]));
                ai = int'($signed(pkt.beats[k][31:16]));
                br = int'($signed(pkt.beats[k][79:64]));
                bi = int'($signed(pkt.beats[k][95:80]));
                beat_cg.sample();
            end

            // results: their data is unspecified for LEN_ERR packets (ER-02)
            if (pkt.len_err()) return;
            for (int i = 0; i < int'(pkt.fields_used()); i++) begin
                w  = pkt.w[i];
                yw = pkt.yw[i];
                y  = int'($signed(pkt.exp_tdata[16*i +: 16]));
                classify();
                result_cg.sample();
            end
        endfunction

        // tie class, rounding-only overflow and |w| class of one result field
        function void classify();
            int unsigned s   = (pkt.shift > 51) ? 51 : pkt.shift;
            longint      mag = (w < 0) ? -w : w;
            longint      q, r;
            q       = w >>> s;                       // floor(w / 2^s)
            tie_cls = 0;
            if (s >= 1) begin
                r = w - (q <<< s);
                if (r == (longint'(1) <<< (s - 1))) tie_cls = q[0] ? 2 : 1;
            end
            round_ovf = (q >= -32768 && q <= 32767) && (yw > 32767 || yw < -32768);
            if      (mag < (longint'(1) << 15)) mag_cls = 0;
            else if (mag < (longint'(1) << 31)) mag_cls = 1;
            else if (mag < (longint'(1) << 40)) mag_cls = 2;
            else if (mag < (longint'(1) << 46)) mag_cls = 3;
            else                                mag_cls = 4;
        endfunction

    endclass
endpackage