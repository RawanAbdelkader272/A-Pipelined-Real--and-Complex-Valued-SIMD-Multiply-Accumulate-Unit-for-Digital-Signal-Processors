package cmac_directed_sequence_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import cmac_seq_item_pkg::*;
    import cmac_shared_pkg::*;
    import cmac_reg_block_pkg::*;

    // Directed packets with their own CFG values:
    //   SPEC_EXAMPLES  spec Appendix A: EX-1, EX-2, EX-3
    //   ROUNDING       exact ties for every SHIFT 1..31, overflow caused only by rounding,
    //                  the saturation and wrap limits (FN-06..08)
    //   SHIFT_SWEEP    every SHIFT 0..63 with random short packets (VP-09)
    //   LONG_PACKETS   MAX_LEN - 1, MAX_LEN and MAX_LEN + 1 beats of extreme operands (VP-06, VP-33)
    //   RESET_CORNERS  a reset 1..LATENCY-1 cycles after a TLAST (results inside the pipeline), and
    //                  a reset while m_tready is low and the FIFO is full (RS-02, cmac_int_cg)
    //   LEN_ERR_W1C    a MAX_LEN + 1 packet; W1C_EVENT is triggered so that csr_corner_sequence
    //                  clears STATUS.LEN_ERR in the very cycle the result sets it (RG-07)
    class cmac_directed_sequence extends uvm_sequence #(cmac_seq_item);
        `uvm_object_utils(cmac_directed_sequence)

        cmac_seq_item  seq_item;
        cmac_reg_block ral;
        bit            cplx_only;
        directed_e     kind = SPEC_EXAMPLES;

        // LEN_ERR_W1C: idle cycles between the sequence seeing the TLAST taken (at the negedge
        // after edge c) and the STATUS write going on the bus. The flag is set at edge
        // c + LATENCY - 1, when the result is written into the FIFO (end of S7), and the write
        // with no delays is taken at the edge after it starts, so LATENCY - 2 idle cycles.
        int unsigned   w1c_offset = LATENCY - 2;

        function new(string name = "cmac_directed_sequence");
            super.new(name);
        endfunction

        task body();
            seq_item = cmac_seq_item::type_id::create("seq_item");
            seq_item.gap_pct = 0;
            case (kind)
                SPEC_EXAMPLES: spec_examples();
                ROUNDING:      rounding();
                SHIFT_SWEEP:   shift_sweep();
                LONG_PACKETS:  long_packets();
                RESET_CORNERS: reset_corners();
                LEN_ERR_W1C:   len_err_w1c();
            endcase
            send_idle();
        endtask

        //------------------------------ the stimulus ------------------------------//

        task spec_examples();
            bit [127:0] beats [$];
            // EX-1: CPLX, 2 beats, SHIFT 15, any RND and SAT_EN -> Y0 = 0x0800, Y1 = 0xE800
            for (int rnd = 0; rnd < 4; rnd++) begin
                for (int sat = 0; sat < 2; sat++) begin
                    write_cfg(CPLX, rnd_e'(rnd), sat, 15);
                    beats.delete();
                    beats.push_back(beat_cplx( 16384, 8192, 16384, -16384));   // 0x4000 0x2000 0x4000 0xC000
                    beats.push_back(beat_cplx(-24576, 16384,  8192,   8192));   // 0xA000 0x4000 0x2000 0x2000
                    send_packet(beats);
                end
            end
            // EX-2: REAL4 rounding ties, one beat tells the four modes apart
            if (!cplx_only) begin
                for (int rnd = 0; rnd < 4; rnd++) begin
                    write_cfg(REAL4, rnd_e'(rnd), 1, 15);
                    beats.delete();
                    beats.push_back({{4{16'h4000}}, 16'hFFFD, 16'hFFFF, 16'h0003, 16'h0001});
                    send_packet(beats);
                end
            end
            // EX-3: the v0 bug case, saturate then wrap -> Y1 = 0x7FFF / 0x0000, OVF1
            for (int sat = 1; sat >= 0; sat--) begin
                write_cfg(CPLX, TRUNC, sat, 15);
                beats.delete();
                beats.push_back(beat_cplx(-32768, -32768, -32768, -32768));
                send_packet(beats);
            end
        endtask

        task rounding();
            bit [127:0] beats [$];
            int         ks [$]  = {1, -1, 3, -3, 5, -5, 7, -7};
            longint     lim [$] = {32767, 32768, -32768, -32769, 65535, -65537};
            mode_e      m;

            // 1) exact ties w = k * 2^(s-1) with odd k: q even and odd, w positive and negative.
            //    Every 4th SHIFT is forced to REAL4 (SIMD builds): field0_beat copies the tie into
            //    all four fields there, so each cmac_round instance sees every kind of tie, not
            //    only field 0 (merged report: g_field[2] HALF_EVEN / HALF_AWAY tie rows were 0).
            for (int s = 1; s <= 31; s++) begin
                for (int rnd = 0; rnd < 4; rnd++) begin
                    m = (!cplx_only && (s % 4) == 1) ? REAL4 : random_mode();
                    write_cfg(m, rnd_e'(rnd), $urandom_range(1, 0), s);
                    foreach (ks[i]) begin
                        w_beats(longint'(ks[i]) <<< (s - 1), m, beats);
                        send_packet(beats);
                    end
                end
            end
            // 2) overflow caused only by rounding: w = (32767 + 1/2) * 2^s, and the
            //    negative tie w = (-32768 - 1/2) * 2^s
            for (int s = 1; s <= 16; s++) begin
                for (int rnd = 0; rnd < 4; rnd++) begin
                    for (int sat = 0; sat < 2; sat++) begin
                        m = random_mode();
                        write_cfg(m, rnd_e'(rnd), sat, s);
                        w_beats(longint'(65535) <<< (s - 1), m, beats);
                        send_packet(beats);
                        w_beats(-(longint'(65537) <<< (s - 1)), m, beats);
                        send_packet(beats);
                    end
                end
            end
            // 3) the saturation and wrap limits, exactly at the boundary
            for (int s = 0; s <= 15; s += 15) begin
                for (int sat = 0; sat < 2; sat++) begin
                    m = random_mode();
                    write_cfg(m, TRUNC, sat, s);
                    foreach (lim[i]) begin
                        w_beats(lim[i] <<< s, m, beats);
                        send_packet(beats);
                    end
                end
            end
        endtask

        task shift_sweep();
            for (int s = 0; s < 64; s++) begin
                write_cfg(random_mode(), rnd_e'($urandom_range(3, 0)), $urandom_range(1, 0), s);
                repeat (3) send_random_packet($urandom_range(8, 1));
            end
        endtask

        task long_packets();
            bit [127:0] all_min = {8{16'h8000}};                    // every product +2^30
            bit [127:0] mixed   = {{4{16'h7FFF}}, {4{16'h8000}}};   // a = -32768, b = +32767
            // the guard bits hold for MAX_LEN worst-case packets, in every mode
            for (int m = (cplx_only ? 2 : 0); m < 4; m++) begin
                write_cfg(mode_e'(m), HALF_EVEN, 1, 32);
                send_fixed_packet(MAX_LEN, all_min);
                write_cfg(mode_e'(m), HALF_AWAY, 0, 33);
                send_fixed_packet(MAX_LEN, mixed);
            end
            // MAX_LEN - 1
            write_cfg(cplx_only ? CPLX : REAL4, TRUNC, 1, 31);
            send_fixed_packet(MAX_LEN - 1, all_min);
            // one beat too many: still one result, with LEN_ERR (ER-02)
            write_cfg(CPLX, TRUNC, 1, 31);
            send_fixed_packet(MAX_LEN + 1, all_min);
            write_cfg(cplx_only ? CPLX_CONJ : DOT4, HALF_UP, 0, 20);
            send_fixed_packet(MAX_LEN + 1, mixed);
        endtask

        task reset_corners();
            int unsigned waited;
            // 1) reset k cycles after a TLAST: the result is still in S1..S7 (inflight != 0)
            for (int k = 1; k <= LATENCY - 1; k++) begin
                send_random_packet($urandom_range(4, 1));
                repeat (k - 1) send_idle();
                send_reset(2);
                send_idle();
            end
            // 2) m_tready low: 1-beat packets until the credits run out and the offered beat has
            //    waited long enough for every result to reach the FIFO (FIFO full), then a reset
            //    with m_tready still low (cp_rst_fifo_full)
            repeat (2) begin
                seq_item.ready_mode = READY_STALL;
                seq_item.fixed_len  = 1;
                waited = 0;
                while (waited < LATENCY + 3) begin
                    start_item(seq_item);
                    assert(seq_item.randomize());
                    finish_item(seq_item);
                    seq_item.update_state();
                    waited = seq_item.hold ? waited + 1 : 0;
                end
                send_reset(2);          // READY_STALL: m_tready stays low in the reset cycles
                seq_item.fixed_len  = 0;
                seq_item.ready_mode = READY_ALWAYS;
                send_idle();
            end
        endtask

        task len_err_w1c();
            uvm_event ev = uvm_event_pool::get_global(W1C_EVENT);
            write_cfg(cplx_only ? CPLX : REAL4, TRUNC, 1, 31);
            send_fixed_packet(MAX_LEN + 1, {8{16'h8000}});
            repeat (w1c_offset) send_idle();
            `uvm_info("len_err_w1c", $sformatf("STATUS.LEN_ERR clear starts %0d cycles after TLAST", w1c_offset + 1), UVM_MEDIUM)
            ev.trigger();
        endtask

        //------------------------------ helpers ------------------------------//

        // reset for n cycles: the item drops the open packet (post_randomize). The DUT forgets
        // CFG, so the register model and the mode hint go back to the reset values too.
        task send_reset(int unsigned n);
            seq_item.no_reset_c.constraint_mode(0);
            repeat (n) begin
                start_item(seq_item);
                assert(seq_item.randomize() with { rst_n == 0; });
                finish_item(seq_item);
                seq_item.update_state();
            end
            seq_item.no_reset_c.constraint_mode(1);
            if (ral != null) ral.reset();
            seq_item.cfg_mode = cplx_only ? CPLX : REAL4;
        endtask

        // one packet made of the given beats
        task send_packet(bit [127:0] beats [$]);
            int unsigned target = seq_item.packets_done + 1;
            seq_item.directed_beats = beats;
            do begin
                start_item(seq_item);
                assert(seq_item.randomize());
                finish_item(seq_item);
                seq_item.update_state();
            end while (seq_item.packets_done < target);
        endtask

        // one packet of random beats
        task send_random_packet(int unsigned len);
            int unsigned target = seq_item.packets_done + 1;
            seq_item.fixed_len = len;
            do begin
                start_item(seq_item);
                assert(seq_item.randomize());
                finish_item(seq_item);
                seq_item.update_state();
            end while (seq_item.packets_done < target);
            seq_item.fixed_len = 0;
        endtask

        // one packet of len copies of the same beat
        task send_fixed_packet(int unsigned len, bit [127:0] beat);
            seq_item.use_fixed  = 1;
            seq_item.fixed_beat = beat;
            send_random_packet(len);
            seq_item.use_fixed  = 0;
        endtask

        task send_idle();
            start_item(seq_item);
            seq_item.rst_n    = 1;
            seq_item.s_tvalid = 0;
            seq_item.s_tlast  = 0;
            seq_item.m_tready = 1;
            finish_item(seq_item);
            seq_item.update_state();
        endtask

        task write_cfg(mode_e mode, rnd_e rnd, bit sat, int unsigned shift);
            uvm_status_e status;
            send_idle();   // nothing on the bus while the register write is in flight
            if (cplx_only) mode = mode_e'(mode | 2'b10);
            ral.cfg.write(status, {18'd0, 6'(shift), 3'd0, sat, rnd, mode}, .parent(this));
            seq_item.cfg_mode = mode;
        endtask

        function mode_e random_mode();
            return cplx_only ? mode_e'($urandom_range(3, 2)) : mode_e'($urandom_range(3, 0));
        endfunction

        // a complex beat; the fields the complex modes ignore are random on purpose
        function bit [127:0] beat_cplx(int ar, int ai, int br, int bi);
            return {16'($urandom), 16'($urandom), 16'(bi), 16'(br),
                    16'($urandom), 16'($urandom), 16'(ai), 16'(ar)};
        endfunction

        // a * b = (neg ? -1 : +1) * 2^e for 0 <= e <= 29, with a and b in the Q1.15 range
        function void pow2_term(int e, bit neg, output int a, output int b);
            int y = (e > 14) ? 14 : e;
            int x = e - y;                                     // 0..15
            if (neg)          begin a = -(1 << x);  b = (1 << y);  end
            else if (x <= 14) begin a =  (1 << x);  b = (1 << y);  end
            else              begin a = -(1 << 15); b = -(1 << y); end   // (-2^15)(-2^14) = +2^29
        endfunction

        // a beat whose field-0 product is a*b, and whose other used fields leave w0 alone
        // (DOT4: A1..A3 = 0; complex modes: ai = 0, so re = sum of ar*br).
        // REAL4: every field gets the same a*b, so w0 = w1 = w2 = w3 and all four rounding
        // instances see the same directed value.
        function bit [127:0] field0_beat(int a, int b, mode_e mode);
            bit [127:0] v;
            for (int f = 0; f < 8; f++) v[16*f +: 16] = 16'($urandom);
            v[15:0]  = 16'(a);
            v[79:64] = 16'(b);
            if (mode == REAL4)
                for (int f = 1; f < 4; f++) begin
                    v[16*f      +: 16] = 16'(a);
                    v[64 + 16*f +: 16] = 16'(b);
                end
            if (mode == DOT4)                  v[63:16] = '0;
            if (mode inside {CPLX, CPLX_CONJ}) v[31:16] = '0;
            return v;
        endfunction

        // beats whose wide result w0 is exactly w (a sum of powers of two)
        function void w_beats(longint w, mode_e mode, ref bit [127:0] q [$]);
            q.delete();
            while (w != 0) begin
                longint mag = (w < 0) ? -w : w;
                bit     neg = (w < 0);
                int     e   = 0;
                int     a, b;
                while (e < 29 && (longint'(1) << (e + 1)) <= mag) e++;
                pow2_term(e, neg, a, b);
                q.push_back(field0_beat(a, b, mode));
                if (neg) w = w + (longint'(1) << e);
                else     w = w - (longint'(1) << e);
            end
        endfunction
    endclass
endpackage
