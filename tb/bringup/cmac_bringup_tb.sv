// ============================================================================
// cmac_bringup_tb.sv - Designer's bring-up testbench (Phase 2)
//
// A small, self-checking, non-UVM testbench used to bring the RTL up before
// the UVM environment exists. It is the "does it basically work?" check a
// designer runs before handing the block to verification. Run it from this
// folder with "do run.do". During development it was also run on an
// open-source simulator (Verilator).
//
// What it does
//   * Drives random packets on s_axis (random lengths, gaps, operands with
//     corner values, ignored fields fully random), random m_axis_tready, and
//     random CFG writes that land during traffic.
//   * Predicts every result with the same DPI-C model the UVM env uses,
//     applying the PK-03 rule exactly (new CFG from its first BVALID cycle).
//   * Checks every output beat, the first-result latency (FC-02), full
//     throughput with m_axis_tready high (FC-01), register reset values,
//     SLVERR on unmapped addresses, the counters and BUSY (exactly, at every
//     read), and the sticky flags at the end.
//   * A reset is applied in the middle of traffic with the FIFO full; no
//     result from before the reset may come out afterwards (RS-02).
//
// Plusargs: +seed=<n>  +pkts=<n>  +long  (adds MAX_LEN and MAX_LEN+1 packets)
// ============================================================================

module cmac_bringup_tb;
  import cmac_pkg::*;
  import cmac_dpi_pkg::*;

  parameter int MULT_ARCH = ARCH_4M;
  parameter bit CPLX_ONLY = 1'b0;

  // --------------------------------------------------------------------------
  // Clock, reset, DUT
  // --------------------------------------------------------------------------
  logic aclk = 1'b0;
  logic aresetn = 1'b0;
  always #5 aclk = ~aclk;

  logic         s_axis_tvalid = 1'b0, s_axis_tready, s_axis_tlast = 1'b0;
  logic [127:0] s_axis_tdata = '0;
  logic         m_axis_tvalid, m_axis_tready = 1'b1, m_axis_tlast;
  logic [63:0]  m_axis_tdata;
  logic [4:0]   m_axis_tuser;
  logic         awvalid = 1'b0, awready, wvalid = 1'b0, wready, bvalid, bready = 1'b0;
  logic         arvalid = 1'b0, arready, rvalid, rready = 1'b0;
  logic [11:0]  awaddr = '0, araddr = '0;
  logic [31:0]  wdata = '0, rdata;
  logic [3:0]   wstrb = '0;
  logic [1:0]   bresp, rresp;

  cmac_top #(.MULT_ARCH(MULT_ARCH), .CPLX_ONLY(CPLX_ONLY)) dut (
    .aclk, .aresetn,
    .s_axis_tvalid, .s_axis_tready, .s_axis_tdata, .s_axis_tlast,
    .m_axis_tvalid, .m_axis_tready, .m_axis_tdata, .m_axis_tuser, .m_axis_tlast,
    .s_axi_awvalid(awvalid), .s_axi_awready(awready), .s_axi_awaddr(awaddr), .s_axi_awprot(3'b000),
    .s_axi_wvalid(wvalid),   .s_axi_wready(wready),   .s_axi_wdata(wdata),   .s_axi_wstrb(wstrb),
    .s_axi_bvalid(bvalid),   .s_axi_bready(bready),   .s_axi_bresp(bresp),
    .s_axi_arvalid(arvalid), .s_axi_arready(arready), .s_axi_araddr(araddr), .s_axi_arprot(3'b000),
    .s_axi_rvalid(rvalid),   .s_axi_rready(rready),   .s_axi_rdata(rdata),   .s_axi_rresp(rresp)
  );

  // --------------------------------------------------------------------------
  // Bookkeeping
  // --------------------------------------------------------------------------
  int unsigned errors = 0, checks = 0, total_results = 0;
  longint unsigned cyc = 0;
  always @(posedge aclk) cyc <= cyc + 1;

  function automatic void fail(string msg);
    errors++;
    $display("[%0t] ERROR: %s", $time, msg);
    if (errors > 20) begin
      $display("Too many errors, stopping.");
      $finish;
    end
  endfunction

  // Knobs, changed by the test phases
  int  ready_pct   = 100;   // m_axis_tready high probability, percent
  bit  allow_cfg   = 1'b1;  // random CFG writes in the background
  int  gap_pct     = 50;    // probability of idle cycles before a beat

  // --------------------------------------------------------------------------
  // Random helpers
  // --------------------------------------------------------------------------
  function automatic logic [15:0] rand_operand();
    int p = $urandom_range(0, 99);
    if (p < 40) return 16'($urandom);
    if (p < 80) begin
      case ($urandom_range(0, 6))
        0: return 16'h8000;  1: return 16'h8001;  2: return 16'hFFFF;  3: return 16'h0000;
        4: return 16'h0001;  5: return 16'h7FFE;  default: return 16'h7FFF;
      endcase
    end
    return 16'($signed($urandom_range(0, 32)) - 16);
  endfunction

  function automatic logic [127:0] rand_beat();
    logic [127:0] v;
    for (int i = 0; i < 8; i++) v[16*i +: 16] = rand_operand();
    return v;
  endfunction

  function automatic logic [31:0] rand_cfg_word();
    logic [5:0] sh;
    case ($urandom_range(0, 3))
      0, 1:    sh = 6'd15;
      2:       sh = 6'($urandom_range(0, 63));
      default: sh = 6'($urandom_range(46, 63));
    endcase
    // random reserved bits too: they must read back as 0
    return ($urandom & 32'hFFFF_C0E0) | {18'd0, sh, 3'd0, 1'($urandom), 2'($urandom), 2'($urandom)};
  endfunction

  // --------------------------------------------------------------------------
  // AXI4-Lite master (one access at a time; AW/W order and delays random)
  // --------------------------------------------------------------------------
  semaphore axil_lock = new(1);

  // Timing convention for all stimulus: inputs are driven 1 ns after a rising
  // edge and sampled at the edge itself, so no simulator can see a race
  // between the testbench and the DUT flip-flops. step() moves to the next
  // drive point. WAIT_HIGH(sig) returns 1 ns after the first edge at which
  // sig was sampled high (the handshake edge).
  task automatic step();
    @(posedge aclk);
    #1;
  endtask

`define WAIT_HIGH(sig) begin bit seen_; do begin @(posedge aclk); seen_ = (sig); #1; end while (!seen_); end

  task automatic axil_write(input logic [11:0] addr, input logic [31:0] data,
                            input logic [3:0] strb, output logic [1:0] resp);
    axil_lock.get();
    fork
      begin
        repeat ($urandom_range(0, 2)) step();
        awvalid = 1'b1;  awaddr = addr;
        `WAIT_HIGH(awready)
        awvalid = 1'b0;
      end
      begin
        repeat ($urandom_range(0, 2)) step();
        wvalid = 1'b1;  wdata = data;  wstrb = strb;
        `WAIT_HIGH(wready)
        wvalid = 1'b0;
      end
    join
    `WAIT_HIGH(bvalid)
    repeat ($urandom_range(0, 2)) step();
    bready = 1'b1;
    resp   = bresp;
    `WAIT_HIGH(bvalid)
    bready = 1'b0;
    axil_lock.put();
  endtask

  task automatic axil_read(input logic [11:0] addr, output logic [31:0] data, output logic [1:0] resp);
    axil_lock.get();
    repeat ($urandom_range(0, 2)) step();
    arvalid = 1'b1;  araddr = addr;
    `WAIT_HIGH(arready)
    arvalid = 1'b0;
    `WAIT_HIGH(rvalid)
    repeat ($urandom_range(0, 2)) step();
    rready = 1'b1;
    data   = rdata;          // RDATA is held while RVALID is high
    resp   = rresp;
    `WAIT_HIGH(rvalid)
    rready = 1'b0;
    axil_lock.put();
  endtask

  // --------------------------------------------------------------------------
  // Observer / predictor / scoreboard. Everything is sampled at the clock
  // edge, so the order of the checks below is the cycle order of the spec.
  // --------------------------------------------------------------------------
  chandle          h;
  logic [31:0]     cfg_model;          // the CFG register as software sees it
  logic [11:0]     pend_waddr;
  logic [31:0]     pend_wdata;
  logic [3:0]      pend_wstrb;
  bit              b_seen;
  bit              pkt_open;
  logic [63:0]     exp_data[$];
  logic [4:0]      exp_user[$];
  int unsigned     n_beats, n_results, n_tlast;      // since the last reset
  bit              seen_ovf, seen_len_err;
  int              lat_cnt = -1;
  bit              stalled_since_reset;
  // read snapshot, taken in the AR handshake cycle (RG-06)
  logic [11:0]     rd_addr;
  logic [31:0]     rd_expect;
  bit              rd_exact;
  logic [31:0]     got;
  logic [63:0]     ed, d;
  logic [4:0]      eu;
  int unsigned     since_rst;

  function automatic logic [31:0] cfg_reset_word();
    return CPLX_ONLY ? 32'h0000_0F12 : 32'h0000_0F10;
  endfunction

  function automatic logic [31:0] apply_cfg_write(logic [31:0] old, logic [31:0] d, logic [3:0] s);
    logic [31:0] v = old;
    if (s[0]) v[4:0]  = d[4:0];
    if (s[1]) v[13:8] = d[13:8];
    if (CPLX_ONLY) v[1] = 1'b1;           // RG-10
    return v;
  endfunction

  function automatic void flush_on_reset();
    exp_data.delete();
    exp_user.delete();
    pkt_open      = 1'b0;
    cfg_model     = cfg_reset_word();
    b_seen        = 1'b0;
    n_beats       = 0;
    n_results     = 0;
    n_tlast       = 0;
    seen_ovf      = 1'b0;
    seen_len_err  = 1'b0;
    lat_cnt       = -1;
    stalled_since_reset = 1'b0;
    since_rst     = 0;
  endfunction

  initial begin
    h = cmac_dpi_new();
    flush_on_reset();
  end

  always @(posedge aclk) begin
    if (!aresetn) begin
      flush_on_reset();
    end else begin
      // ---- FC-02: first-result latency ----
      if (lat_cnt > 0) begin
        lat_cnt--;
        if (lat_cnt == 0) begin
          checks++;
          if (!m_axis_tvalid) fail($sformatf("latency: m_axis_tvalid not high %0d cycles after TLAST", LATENCY));
          lat_cnt = -1;
        end else if (m_axis_tvalid) begin
          fail("latency: m_axis_tvalid high too early");
          lat_cnt = -1;
        end
      end

      // ---- FC-01: full throughput while m_axis_tready has stayed high ----
      if (!m_axis_tready) stalled_since_reset = 1'b1;
      since_rst++;
      if (!stalled_since_reset && since_rst > 2 && !s_axis_tready)
        fail("FC-01: s_axis_tready low although m_axis_tready never dropped");

      // ---- AXI-Lite write tracking: PK-03 / RG-06 ----
      if (awvalid && awready) pend_waddr = awaddr;
      if (wvalid && wready) begin
        pend_wdata = wdata;
        pend_wstrb = wstrb;
      end
      if (bvalid && !b_seen) begin                    // first BVALID cycle
        b_seen = 1'b1;
        if (pend_waddr[11:2] == ADDR_CFG[11:2])
          cfg_model = apply_cfg_write(cfg_model, pend_wdata, pend_wstrb);
      end
      if (bvalid && bready) b_seen = 1'b0;

      // ---- AXI-Lite read snapshot (value in the AR cycle) ----
      if (arvalid && arready) begin
        rd_addr  = araddr;
        rd_exact = 1'b1;
        case (araddr[11:2])
          ADDR_ID[11:2]:         rd_expect = ID_VALUE;
          ADDR_HWCFG[11:2]:      rd_expect = hwcfg_value(MULT_ARCH, int'(CPLX_ONLY), 16);
          ADDR_CFG[11:2]:        rd_expect = cfg_model;
          ADDR_BEAT_CNT[11:2]:   rd_expect = n_beats;
          ADDR_RESULT_CNT[11:2]: rd_expect = n_results;
          ADDR_STATUS[11:2]: begin
            // BUSY is exact; the sticky flags are checked at quiescent points
            rd_expect = {23'd0, (pkt_open || n_tlast != n_results), 8'd0};
            rd_exact  = 1'b0;
          end
          default:               rd_expect = 32'd0;
        endcase
      end
      if (rvalid && rready) begin
        got = rd_exact ? rdata : (rdata & 32'h0000_0100);
        checks++;
        if (got !== rd_expect)
          fail($sformatf("read 0x%03h: got 0x%08h expected 0x%08h", rd_addr, rdata, rd_expect));
        if (rresp !== ((rd_addr[11:2] <= 5) ? RESP_OKAY : RESP_SLVERR))
          fail($sformatf("read 0x%03h: wrong RRESP %b", rd_addr, rresp));
      end
      if (bvalid && bready) begin
        checks++;
        if (bresp !== ((pend_waddr[11:2] <= 5) ? RESP_OKAY : RESP_SLVERR))
          fail($sformatf("write 0x%03h: wrong BRESP %b", pend_waddr, bresp));
      end

      // ---- Output beats ----
      if (m_axis_tvalid && m_axis_tready) begin
        checks++;
        n_results++;
        total_results++;
        if (exp_data.size() == 0) begin
          fail($sformatf("unexpected output beat 0x%016h", m_axis_tdata));
        end else begin
          ed = exp_data.pop_front();
          eu = exp_user.pop_front();
          // ER-02: for LEN_ERR packets only TUSER[4], the count and the
          // order are specified; data and OVF bits are not
          if (eu[4] ? (m_axis_tuser[4] !== 1'b1) : (m_axis_tuser !== eu || m_axis_tdata !== ed))
            fail($sformatf("result: got data 0x%016h user %b, expected 0x%016h user %b",
                           m_axis_tdata, m_axis_tuser, ed, eu));
          if (m_axis_tlast !== 1'b1) fail("m_axis_tlast is not 1");
        end
        if (m_axis_tuser[3:0] != 0) seen_ovf = 1'b1;
        if (m_axis_tuser[4])        seen_len_err = 1'b1;
      end

      // ---- Input beats: predict with the DPI-C model ----
      if (s_axis_tvalid && s_axis_tready) begin
        n_beats++;
        if (!pkt_open) begin
          cmac_dpi_begin(h, int'(cfg_model[1:0]), int'(cfg_model[3:2]), int'(cfg_model[4]), int'(cfg_model[13:8]));
          pkt_open = 1'b1;
        end
        cmac_dpi_beat_vec(h, s_axis_tdata);
        if (s_axis_tlast) begin
          cmac_dpi_end(h);
          for (int i = 0; i < 4; i++) d[16*i +: 16] = cmac_dpi_y(h, i);
          // FC-02 applies when nothing else is pending
          if (n_tlast == n_results && exp_data.size() == 0 && lat_cnt < 0) lat_cnt = LATENCY;
          exp_data.push_back(d);
          exp_user.push_back({1'(cmac_dpi_len_err(h)), 4'(cmac_dpi_ovf(h))});
          n_tlast++;
          pkt_open = 1'b0;
        end
      end
    end
  end

  // --------------------------------------------------------------------------
  // Output ready generator
  // --------------------------------------------------------------------------
  always @(posedge aclk) m_axis_tready <= ($urandom_range(0, 99) < ready_pct);

  // --------------------------------------------------------------------------
  // Stimulus
  // --------------------------------------------------------------------------
  int unsigned seed = 1, n_pkts = 400;
  bit          stop_bg = 1'b0;
  bit          g_done;

  task automatic send_packet(int len, bit gaps);
    for (int k = 0; k < len; k++) begin
      if (gaps && $urandom_range(0, 99) < gap_pct) begin
        s_axis_tvalid = 1'b0;
        repeat ($urandom_range(1, 4)) step();
      end
      s_axis_tvalid = 1'b1;
      s_axis_tdata  = rand_beat();
      s_axis_tlast  = (k == len - 1);
      `WAIT_HIGH(s_axis_tready)
    end
    s_axis_tvalid = 1'b0;
    s_axis_tlast  = 1'b0;
  endtask

  task automatic send_const_packet(int len, logic [127:0] beat);
    for (int k = 0; k < len; k++) begin
      s_axis_tvalid = 1'b1;
      s_axis_tdata  = beat;
      s_axis_tlast  = (k == len - 1);
      `WAIT_HIGH(s_axis_tready)
    end
    s_axis_tvalid = 1'b0;
    s_axis_tlast  = 1'b0;
  endtask

  function automatic int rand_len();
    int p = $urandom_range(0, 99);
    if (p < 25) return 1;
    if (p < 60) return $urandom_range(2, 7);
    if (p < 90) return $urandom_range(8, 63);
    return $urandom_range(64, 300);
  endfunction

  task automatic drain();
    int guard = 0;
    while ((exp_data.size() != 0 || m_axis_tvalid) && guard < 100000) begin
      step();
      guard++;
    end
    repeat (LATENCY + 4) step();
  endtask

  task automatic do_reset(int cycles);
    aresetn = 1'b0;
    repeat (cycles) step();
    aresetn = 1'b1;
    step();
  endtask

  task automatic expect_read(logic [11:0] addr, logic [31:0] value, logic [1:0] resp_exp);
    logic [31:0] d;
    logic [1:0]  r;
    axil_read(addr, d, r);
    checks++;
    if (d !== value || r !== resp_exp)
      fail($sformatf("read 0x%03h = 0x%08h resp %b, expected 0x%08h resp %b", addr, d, r, value, resp_exp));
  endtask

  // Background CFG writes, landing at random points during traffic
  task automatic cfg_writer();
    logic [1:0] r;
    while (!stop_bg) begin
      repeat ($urandom_range(5, 120)) step();
      if (allow_cfg && !stop_bg) begin
        logic [3:0] strb = ($urandom_range(0, 9) == 0) ? 4'($urandom) : 4'hF;
        axil_write(ADDR_CFG, rand_cfg_word(), strb, r);
      end
      if ($urandom_range(0, 3) == 0 && !stop_bg) begin
        logic [31:0] d;
        axil_read(($urandom_range(0, 1)) ? ADDR_BEAT_CNT : ADDR_STATUS, d, r);
      end
    end
  endtask

  initial begin
    logic [1:0]  r;
    logic [31:0] d;
    if ($value$plusargs("seed=%d", seed)) ;
    if ($value$plusargs("pkts=%d", n_pkts)) ;
    void'($urandom(seed));
    $display("CMAC bring-up: MULT_ARCH=%0d CPLX_ONLY=%0d seed=%0d packets=%0d", MULT_ARCH, CPLX_ONLY, seed, n_pkts);

    do_reset(3);

    // ---- Phase A: reset values, read-only, unmapped (RG-01..05, RG-11) ----
    expect_read(ADDR_ID,         ID_VALUE, RESP_OKAY);
    expect_read(ADDR_HWCFG,      hwcfg_value(MULT_ARCH, int'(CPLX_ONLY), 16), RESP_OKAY);
    expect_read(ADDR_CFG,        cfg_reset_word(), RESP_OKAY);
    expect_read(ADDR_STATUS,     32'd0, RESP_OKAY);
    expect_read(ADDR_BEAT_CNT,   32'd0, RESP_OKAY);
    expect_read(ADDR_RESULT_CNT, 32'd0, RESP_OKAY);
    expect_read(12'h018,         32'd0, RESP_SLVERR);
    expect_read(12'hFFC,         32'd0, RESP_SLVERR);
    axil_write(ADDR_ID, 32'hFFFF_FFFF, 4'hF, r);      // RO: ignored, OKAY
    axil_write(12'h100, 32'hFFFF_FFFF, 4'hF, r);      // unmapped: SLVERR
    axil_write(ADDR_CFG, 32'hFFFF_FFFF, 4'h0, r);     // WSTRB = 0: no change
    expect_read(ADDR_ID,  ID_VALUE, RESP_OKAY);
    expect_read(ADDR_CFG, cfg_reset_word(), RESP_OKAY);

    // ---- Phase B: full throughput, 1-beat packets back to back (FC-01) ----
    allow_cfg = 1'b0;
    ready_pct = 100;
    repeat (2) step();
    for (int p = 0; p < 64; p++) send_packet(1, 1'b0);
    for (int p = 0; p < 8; p++)  send_packet($urandom_range(2, 40), 1'b0);
    drain();

    // ---- Phase C: random traffic, random CFG writes, random backpressure ----
    allow_cfg = 1'b1;
    fork cfg_writer(); join_none
    for (int p = 0; p < n_pkts; p++) begin
      if (p % 100 == 0) ready_pct = (p / 100) % 4 == 0 ? 100 : ((p / 100) % 4 == 1 ? 50 : ((p / 100) % 4 == 2 ? 90 : 10));
      send_packet(rand_len(), 1'b1);
      if ($urandom_range(0, 99) < 60) repeat ($urandom_range(1, 10)) step();
    end
    ready_pct = 100;
    drain();
    stop_bg = 1'b1;
    repeat (200) step();
    drain();

    // ---- Phase D: sticky flags, counters at a quiescent point ----
    axil_read(ADDR_STATUS, d, r);
    checks++;
    if (d[1:0] !== {seen_len_err, seen_ovf})
      fail($sformatf("STATUS flags 0x%0h, expected OVF=%0b LEN_ERR=%0b", d[1:0], seen_ovf, seen_len_err));
    axil_write(ADDR_STATUS, 32'h3, 4'h1, r);          // W1C both
    expect_read(ADDR_STATUS, 32'd0, RESP_OKAY);
    seen_ovf = 0;
    seen_len_err = 0;

    // ---- Phase E: EX-3 (v0 bug case) with saturate, then wrap ----
    axil_write(ADDR_CFG, 32'h0000_0F12, 4'hF, r);     // CPLX, TRUNC, SAT, SHIFT 15
    send_const_packet(1, {8{16'h8000}});
    axil_write(ADDR_CFG, 32'h0000_0F02, 4'hF, r);     // CPLX, wrap
    send_const_packet(1, {8{16'h8000}});
    drain();
    expect_read(ADDR_STATUS, 32'h0000_0001, RESP_OKAY);

    // ---- Phase E2: EX-2, exact rounding ties in every RND mode ----
    if (!CPLX_ONLY) begin
      for (int rm = 0; rm < 4; rm++) begin
        axil_write(ADDR_CFG, 32'h0000_0F10 | (rm << 2), 4'hF, r);  // REAL4, SAT, SHIFT 15
        send_const_packet(1, {{4{16'h4000}}, 16'hFFFD, 16'hFFFF, 16'h0003, 16'h0001});
      end
      drain();
    end

    // ---- Phase E3: fill the FIFO with backpressure, then drain (FC-03/04) ----
    ready_pct = 0;
    g_done = 1'b0;
    fork
      begin
        for (int p = 0; p < 40; p++) send_packet(1, 1'b0);
        g_done = 1'b1;
      end
    join_none
    repeat (80) step();
    checks++;
    if (s_axis_tready) fail("s_axis_tready still high with the FIFO full");
    ready_pct = 100;
    wait (g_done);
    drain();

    // ---- Phase F: optional MAX_LEN / MAX_LEN + 1 packets (ER-02, ER-03) ----
    if ($test$plusargs("long")) begin
      axil_write(ADDR_CFG, 32'h0000_0012, 4'hF, r);   // CPLX, SAT, SHIFT 0
      send_const_packet(MAX_LEN,     {8{16'h8000}});  // worst-case 3M lane values
      send_const_packet(MAX_LEN + 1, {8{16'h8000}});
      drain();
      axil_read(ADDR_STATUS, d, r);
      checks++;
      if (d[1] !== 1'b1) fail("LEN_ERR not set after a MAX_LEN+1 packet");
    end

    // ---- Phase G: reset with the FIFO full and results in flight (RS-02) ----
    axil_write(ADDR_CFG, rand_cfg_word(), 4'hF, r);       // a non-reset CFG
    ready_pct = 0;
    g_done = 1'b0;
    fork                                                  // the sender stalls once
      begin                                               // the credits run out
        for (int p = 0; p < 24; p++) send_packet(1, 1'b0);
        g_done = 1'b1;
      end
    join_none
    repeat (60) step();
    checks++;
    if (s_axis_tready) fail("s_axis_tready still high with the FIFO full");
    do_reset(1);                                          // 1-cycle reset
    ready_pct = 100;
    wait (g_done);                                        // stalled beats go in after reset
    drain();                                              // no pre-reset result may appear
    expect_read(ADDR_CFG, cfg_reset_word(), RESP_OKAY);   // RS-02
    for (int p = 0; p < 20; p++) send_packet(rand_len(), 1'b1);  // RS-04: reset CFG
    drain();
    axil_read(ADDR_BEAT_CNT, d, r);                       // compared exactly by
    axil_read(ADDR_RESULT_CNT, d, r);                     // the observer

    // ---- Summary ----
    if (exp_data.size() != 0) fail($sformatf("%0d expected results never came out", exp_data.size()));
    $display("------------------------------------------------------------");
    $display("CMAC bring-up %s: %0d checks, %0d errors, %0d results compared",
             (errors == 0) ? "PASSED" : "FAILED", checks, errors, total_results);
    $display("------------------------------------------------------------");
    cmac_dpi_free(h);
    $finish;
  end

  // Watchdog
  initial begin
    #(64'd50_000_000);
    fail("watchdog timeout");
    $finish;
  end

endmodule : cmac_bringup_tb
