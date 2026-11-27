package cmac_scoreboard_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import cmac_shared_pkg::*;
    import cmac_dpi_pkg::*;
    import cmac_config_obj_pkg::*;
    import cmac_seq_item_pkg::*;
    import csr_seq_item_pkg::*;
    import cmac_pkt_item_pkg::*;

    class cmac_scoreboard extends uvm_scoreboard;
        `uvm_component_utils(cmac_scoreboard)

        uvm_analysis_export   #(cmac_seq_item) sb_export;    // stream pins, one item per clock cycle
        uvm_tlm_analysis_fifo #(cmac_seq_item) sb_fifo;
        uvm_analysis_export   #(csr_seq_item)  csr_export;   // AXI4-Lite pins, one item per clock cycle
        uvm_tlm_analysis_fifo #(csr_seq_item)  csr_fifo;
        uvm_analysis_port     #(cmac_pkt_item) pkt_ap;       // checked packets, for coverage

        cmac_seq_item   seq_item_sb;
        csr_seq_item    csr_item_sb;
        cmac_config_obj cfg;

        //---------------- golden model state ----------------//
        // The arithmetic is the DPI-C reference model (model/c), validated against Python in
        // Phase 1. Around it this class models, cycle by cycle, what the spec defines at the pins:
        // packets, the CFG snapshot rule (PK-02/03), the registers (spec 10) and the result order.
        typedef struct {
            longint unsigned c;          // cycle the TLAST beat of the flagged packet was taken
            longint unsigned acc;        // cycle its result was taken on m_axis
            bit              accepted;
            bit              must;       // the flag is specified (not a side effect of a LEN_ERR packet)
        } flag_res_t;

        chandle          h;              // DPI-C model handle (one open packet)
        bit              model_valid;    // set by the first reset, nothing is compared before it
        longint unsigned cycle;          // rising edges since time 0

        bit [31:0]       cfg_reg;        // the CFG register as software sees it
        longint unsigned cfg_commit [$]; // cycles of the last CFG writes (first BVALID cycle)

        cmac_pkt_item    open_pkt;       // packet with beats taken but no TLAST yet
        cmac_pkt_item    exp_q [$];      // packets whose result has not come out yet, in order
        bit              have_tlast;
        longint unsigned last_tlast_cyc;

        int unsigned     beat_cnt, result_cnt, tlast_cnt;   // since the last reset (RG-08, RG-09)

        // AXI4-Lite
        bit [11:0]       wr_addr;
        bit [31:0]       wr_data;
        bit [3:0]        wr_strb;
        bit              b_seen;         // the write response of the current write is already committed
        bit              rd_pending;
        bit [11:0]       rd_addr;
        bit [31:0]       rd_exp, rd_mask;
        bit              rd_must_ovf, rd_may_ovf, rd_must_len, rd_may_len;

        // sticky flags: results that set (or may set) a flag, and the W1C clears
        flag_res_t       ovf_res [$], len_res [$];
        longint unsigned clr_ovf [$], clr_len [$];

        int error_count, correct_count;
        int reg_error_count, reg_read_count;
        int len_err_count, flushed_count;

        function new(string name = "cmac_scoreboard", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            sb_export  = new("sb_export", this);
            sb_fifo    = new("sb_fifo", this);
            csr_export = new("csr_export", this);
            csr_fifo   = new("csr_fifo", this);
            pkt_ap     = new("pkt_ap", this);
            if (!uvm_config_db #(cmac_config_obj)::get(this, "", "CFG_SB", cfg))
                `uvm_fatal("SB", "Unable to get the config object")
            h = cmac_dpi_new();
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            sb_export.connect(sb_fifo.analysis_export);
            csr_export.connect(csr_fifo.analysis_export);
        endfunction

        // both monitors write one item per rising edge, so the two FIFOs stay in step
        task run_phase(uvm_phase phase);
            super.run_phase(phase);
            forever begin
                sb_fifo.get(seq_item_sb);
                csr_fifo.get(csr_item_sb);
                cycle++;
                ref_model(seq_item_sb, csr_item_sb);
            end
        endtask

        //------------------------- golden model -------------------------//
        // One call = one rising edge. The order inside the cycle is the order of the spec:
        //   1. a CFG write takes effect in its first BVALID cycle (PK-03, RG-06)
        //   2. a read returns the register value of the cycle its address is taken (RG-06)
        //   3. a first beat takes the CFG value of its cycle (PK-02/03)
        //   4. results are compared in order (PK-01)
        //   5. counters count transfers of earlier cycles (RG-08, RG-09)
        function void ref_model(cmac_seq_item s, csr_seq_item c);
            if (!s.rst_n) begin
                reset_model();
                return;
            end
            if (!model_valid) return;   // no reset yet, DUT outputs are still unknown

            cfg.cmac_vif.mismatch = 0;
            csr_step(c);
            stream_step(s);
        endfunction

        function void reset_model();
            flushed_count += exp_q.size();
            exp_q.delete();
            open_pkt   = null;
            cfg_reg    = cfg.cplx_only ? 32'h0000_0F12 : 32'h0000_0F10;   // spec 10.1
            beat_cnt   = 0;
            result_cnt = 0;
            tlast_cnt  = 0;
            have_tlast = 0;
            b_seen     = 0;
            rd_pending = 0;
            ovf_res.delete();
            len_res.delete();
            clr_ovf.delete();
            clr_len.delete();
            model_valid = 1;
        endfunction

        //------------------------- AXI4-Lite -------------------------//
        function void csr_step(csr_seq_item c);
            if (c.awvalid && c.awready) wr_addr = c.awaddr;
            if (c.wvalid && c.wready) begin
                wr_data = c.wdata;
                wr_strb = c.wstrb;
            end
            // 1. the write takes effect in its first BVALID cycle
            if (c.bvalid && !b_seen) begin
                b_seen = 1;
                check_resp("write", wr_addr, c.bresp);
                if (wr_addr[11:2] == CFG_ADDR[11:2]) begin
                    cfg_reg = apply_cfg_write(cfg_reg, wr_data, wr_strb);
                    cfg_commit.push_back(cycle);
                    if (cfg_commit.size() > 16) void'(cfg_commit.pop_front());
                end
                if (wr_addr[11:2] == STATUS_ADDR[11:2] && wr_strb[0]) begin
                    if (wr_data[0]) clr_ovf.push_back(cycle);
                    if (wr_data[1]) clr_len.push_back(cycle);
                end
            end
            if (c.bvalid && c.bready) b_seen = 0;
            // 2. a read: snapshot the expected value now, compare when the data comes back
            if (c.arvalid && c.arready) begin
                rd_pending = 1;
                rd_addr    = c.araddr;
                snapshot_read();
            end
            if (c.rvalid && c.rready && rd_pending) begin
                check_read(c.rdata, c.rresp);
                rd_pending = 0;
            end
        endfunction

        // CFG after a write (spec 10.2): only strobed bytes change, reserved bits stay 0,
        // MODE[1] is 1 in CPLX_ONLY builds (RG-02, RG-03, RG-10)
        function bit [31:0] apply_cfg_write(bit [31:0] old, bit [31:0] d, bit [3:0] s);
            bit [31:0] v = old;
            if (s[0]) v[4:0]  = d[4:0];
            if (s[1]) v[13:8] = d[13:8];
            if (cfg.cplx_only) v[1] = 1'b1;
            return v;
        endfunction

        function bit [31:0] hwcfg_value();
            bit [3:0] lanes = (cfg.cplx_only && cfg.mult_arch == 1) ? 4'd3 : 4'd4;
            return {8'(FIFO_DEPTH), 8'(LATENCY), lanes, 2'b00, cfg.cplx_only, 1'(cfg.mult_arch), 8'h10};
        endfunction

        // RG-04, RG-05: OKAY for the six registers, SLVERR elsewhere
        function void check_resp(string what, bit [11:0] addr, bit [1:0] resp);
            bit [1:0] exp = (addr[11:2] <= RESULT_CNT_ADDR[11:2]) ? 2'b00 : 2'b10;
            if (resp !== exp) begin
                reg_error_count++;
                `uvm_error("SB", $sformatf("%s 0x%03h: response %02b, expected %02b", what, addr, resp, exp))
            end
        endfunction

        function void snapshot_read();
            rd_mask = 32'hFFFF_FFFF;
            case (rd_addr[11:2])
                ID_ADDR[11:2]:         rd_exp = ID_VALUE;
                HWCFG_ADDR[11:2]:      rd_exp = hwcfg_value();
                CFG_ADDR[11:2]:        rd_exp = cfg_reg;
                BEAT_CNT_ADDR[11:2]:   rd_exp = beat_cnt;
                RESULT_CNT_ADDR[11:2]: rd_exp = result_cnt;
                STATUS_ADDR[11:2]: begin
                    // BUSY: a packet open, or a result in the pipeline or the FIFO (RG-09)
                    rd_exp  = {23'd0, (open_pkt != null) || (tlast_cnt != result_cnt), 8'd0};
                    rd_mask = 32'hFFFF_FFFC;     // the two flags are checked as a window below
                    flag_window(ovf_res, clr_ovf, rd_must_ovf, rd_may_ovf);
                    flag_window(len_res, clr_len, rd_must_len, rd_may_len);
                end
                default:               rd_exp = 32'd0;      // unmapped: RDATA = 0 (RG-04)
            endcase
        endfunction

        // Sticky flags (ER-01, ER-02, RG-07). The spec says when a flag must be set at the
        // latest (when the result appears), not exactly when, so the check is a window:
        // MUST read 1: a flagged result was taken by now, with no clear since its TLAST;
        // MAY  read 1: a flagged result could have set it by now, with no clear after that.
        function void flag_window(ref flag_res_t res [$], ref longint unsigned clr [$],
                                  output bit must1, output bit may1);
            longint unsigned last_clr = 0;
            bit              any_clr  = 0;
            foreach (clr[i]) if (clr[i] <= cycle) begin
                any_clr  = 1;
                last_clr = clr[i];
            end
            must1 = 0;
            may1  = 0;
            foreach (res[i]) begin
                longint unsigned latest_set = (res[i].accepted && res[i].acc < cycle) ? res[i].acc : cycle;
                if (res[i].c < cycle && (!any_clr || last_clr <= latest_set)) may1 = 1;
                if (res[i].must && res[i].accepted && res[i].acc <= cycle && (!any_clr || last_clr <= res[i].c)) must1 = 1;
            end
        endfunction

        function void check_read(bit [31:0] rdata, bit [1:0] rresp);
            reg_read_count++;
            check_resp("read", rd_addr, rresp);
            if ((rdata & rd_mask) !== (rd_exp & rd_mask)) begin
                reg_error_count++;
                `uvm_error("SB", $sformatf("read 0x%03h: got 0x%08h, expected 0x%08h", rd_addr, rdata, rd_exp))
            end
            if (rd_addr[11:2] == STATUS_ADDR[11:2]) begin
                if ((rd_must_ovf && !rdata[0]) || (!rd_may_ovf && rdata[0])) begin
                    reg_error_count++;
                    `uvm_error("SB", $sformatf("STATUS.OVF reads %0b (must be 1: %0b, may be 1: %0b)", rdata[0], rd_must_ovf, rd_may_ovf))
                end
                if ((rd_must_len && !rdata[1]) || (!rd_may_len && rdata[1])) begin
                    reg_error_count++;
                    `uvm_error("SB", $sformatf("STATUS.LEN_ERR reads %0b (must be 1: %0b, may be 1: %0b)", rdata[1], rd_must_len, rd_may_len))
                end
            end
        endfunction

        //------------------------- streams -------------------------//
        function void stream_step(cmac_seq_item s);
            // 3. an operand beat taken at this edge
            if (s.s_tvalid && s.s_tready) begin
                if (open_pkt == null) start_packet();
                open_pkt.n_beats++;
                if (open_pkt.beats.size() < 256) open_pkt.beats.push_back(s.s_tdata);
                cmac_dpi_beat_vec(h, s.s_tdata);
                if (s.s_tlast) end_packet();
                beat_cnt++;
            end
            // 4. a result taken at this edge
            if (s.m_tvalid && s.m_tready) compare_result(s);
        endfunction

        function void start_packet();
            open_pkt = cmac_pkt_item::type_id::create("open_pkt");
            open_pkt.mode      = mode_e'(cfg_reg[1:0]);
            open_pkt.rnd       = rnd_e'(cfg_reg[3:2]);
            open_pkt.sat_en    = cfg_reg[4];
            open_pkt.shift     = cfg_reg[13:8];
            open_pkt.first_cyc = cycle;
            open_pkt.b2b       = have_tlast && (cycle == last_tlast_cyc + 1);
            cmac_dpi_begin(h, int'(cfg_reg[1:0]), int'(cfg_reg[3:2]), int'(cfg_reg[4]), int'(cfg_reg[13:8]));
        endfunction

        function void end_packet();
            bit ovf_any;
            cmac_dpi_end(h);
            for (int i = 0; i < 4; i++) begin
                open_pkt.exp_tdata[16*i +: 16] = cmac_dpi_y(h, i);
                open_pkt.w[i]  = cmac_dpi_w(h, i);
                open_pkt.yw[i] = cmac_dpi_yw(h, i);
            end
            open_pkt.exp_tuser   = {1'(cmac_dpi_len_err(h)), 4'(cmac_dpi_ovf(h))};
            open_pkt.tlast_cyc   = cycle;
            open_pkt.idle_cycles = int'(cycle - open_pkt.first_cyc + 1) - open_pkt.n_beats;
            // a flagged result may set STATUS from the next cycle on (a LEN_ERR packet has
            // unspecified OVF bits, so it MAY, not MUST, set STATUS.OVF)
            ovf_any = (open_pkt.exp_tuser[3:0] != 0);
            if (ovf_any || open_pkt.len_err()) add_flag(ovf_res, ovf_any && !open_pkt.len_err());
            if (open_pkt.len_err())            add_flag(len_res, 1'b1);
            exp_q.push_back(open_pkt);
            open_pkt       = null;
            tlast_cnt++;
            have_tlast     = 1;
            last_tlast_cyc = cycle;
        endfunction

        function void add_flag(ref flag_res_t q [$], input bit must);
            flag_res_t r;
            r.c        = cycle;
            r.acc      = 0;
            r.accepted = 0;
            r.must     = must;
            q.push_back(r);
            if (q.size() > 256) void'(q.pop_front());
        endfunction

        function void mark_taken(ref flag_res_t q [$]);
            foreach (q[i]) if (!q[i].accepted) begin
                q[i].accepted = 1;
                q[i].acc      = cycle;
                return;
            end
        endfunction

        //--------------------------------- checker ---------------------------------//
        function void compare_result(cmac_seq_item s);
            cmac_pkt_item e;
            bit           ok;
            result_cnt++;
            if (exp_q.size() == 0) begin
                error_count++;
                cfg.cmac_vif.mismatch = 1;
                `uvm_error("SB", $sformatf("result with no packet behind it: %s", s.convert2string()))
                return;
            end
            e = exp_q.pop_front();
            if (e.exp_tuser[3:0] != 0 || e.len_err()) mark_taken(ovf_res);
            if (e.len_err())                          mark_taken(len_res);

            // ER-02: for a LEN_ERR packet only TUSER[4], the count and the order are specified
            if (e.len_err()) begin
                ok = (s.m_tuser[4] === 1'b1);
                len_err_count++;
            end
            else ok = (s.m_tdata === e.exp_tdata) && (s.m_tuser === e.exp_tuser);

            cfg.cmac_vif.m_tdata_ref = e.exp_tdata;
            cfg.cmac_vif.m_tuser_ref = e.exp_tuser;
            cfg.cmac_vif.mismatch    = !ok;

            if (!ok) begin
                error_count++;
                `uvm_error("SB", $sformatf("Mismatch: DUT tdata = 0x%016h tuser = 0b%05b | %s | w = %0d %0d %0d %0d",
                           s.m_tdata, s.m_tuser, e.convert2string(), e.w[0], e.w[1], e.w[2], e.w[3]))
            end
            else begin
                correct_count++;
                `uvm_info("SB", $sformatf("Match: %s", e.convert2string()), UVM_HIGH)
            end

            // for the PK-03 coverage: the CFG write closest to the first beat, and writes inside the packet
            e.cfg_delta_valid = 0;
            foreach (cfg_commit[i]) begin
                int d = int'(longint'(e.first_cyc) - longint'(cfg_commit[i]));
                if (d >= -3 && d <= 3 && (!e.cfg_delta_valid || (d < 0 ? -d : d) < (e.cfg_delta < 0 ? -e.cfg_delta : e.cfg_delta))) begin
                    e.cfg_delta       = d;
                    e.cfg_delta_valid = 1;
                end
                if (cfg_commit[i] > e.first_cyc && cfg_commit[i] <= e.tlast_cyc) e.cfg_write_inside = 1;
            end
            pkt_ap.write(e);
        endfunction

        function void check_phase(uvm_phase phase);
            super.check_phase(phase);
            if (exp_q.size() != 0)
                `uvm_error("SB", $sformatf("%0d expected result(s) never came out, first: %s",
                           exp_q.size(), exp_q[0].convert2string()))
        endfunction

        function void report_phase(uvm_phase phase);
            super.report_phase(phase);
            `uvm_info("SB", $sformatf("Correct results:        %0d", correct_count), UVM_MEDIUM)
            `uvm_info("SB", $sformatf("Failed results:         %0d", error_count), UVM_MEDIUM)
            `uvm_info("SB", $sformatf("LEN_ERR packets:        %0d", len_err_count), UVM_MEDIUM)
            `uvm_info("SB", $sformatf("Discarded by resets:    %0d", flushed_count), UVM_MEDIUM)
            `uvm_info("SB", $sformatf("Register reads checked: %0d", reg_read_count), UVM_MEDIUM)
            `uvm_info("SB", $sformatf("Register errors:        %0d", reg_error_count), UVM_MEDIUM)
        endfunction

        function void final_phase(uvm_phase phase);
            cmac_dpi_free(h);
        endfunction

    endclass
endpackage
