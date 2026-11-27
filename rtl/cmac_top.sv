// ============================================================================
// cmac_top.sv - CMAC: 4-lane SIMD real/complex multiply-accumulate unit
// (docs/spec.md). Generic SystemVerilog, written to map onto DSP48E2.
//
// Pipeline (spec 12.1). A TLAST beat accepted in cycle c gives m_axis_tvalid
// in cycle c + 9 (LATENCY):
//
//   S0  IN    input register, packet tracking, configuration snapshot
//   S1  OPR   operands routed into the lane input registers (DREG/AREG/BREG)
//   S2  PRE   pre-adder (ADREG)
//   S3  MUL   multiplier (MREG)
//   S4  ACC   accumulator, first ? M : P + M (PREG)
//   S5  CMB   combine the lanes per mode, TLAST beats only
//   S6  RND   shift and rounding decision
//   S7  SAT   rounding increment, saturate or wrap, OVF flags
//   --  FIFO  written at the end of S7, visible on m_axis one cycle later
//
// Flow control (spec 12.5): the pipeline never stalls. A credit counter
// `used` = results in flight + results in the FIFO. s_axis_tready is a
// flip-flop that is high exactly when used <= FIFO_DEPTH - 1, so the one
// TLAST beat it may admit always has a FIFO slot waiting (proof in
// docs/rtl_notes.md).
// ============================================================================
`default_nettype none

module cmac_top
  import cmac_pkg::*;
#(
  parameter int MULT_ARCH  = ARCH_4M,   // ARCH_4M or ARCH_3M
  parameter bit CPLX_ONLY  = 1'b0,      // 1: only CPLX and CPLX_CONJ
  parameter int FIFO_DEPTH = 16
) (
  input  wire logic                   aclk,
  input  wire logic                   aresetn,

  // AXI4-Stream operands in
  input  wire logic                   s_axis_tvalid,
  output logic                        s_axis_tready,
  input  wire logic [TDATA_IN_W-1:0]  s_axis_tdata,
  input  wire logic                   s_axis_tlast,

  // AXI4-Stream results out
  output logic                        m_axis_tvalid,
  input  wire logic                   m_axis_tready,
  output logic [TDATA_OUT_W-1:0]      m_axis_tdata,
  output logic [TUSER_W-1:0]          m_axis_tuser,
  output logic                        m_axis_tlast,

  // AXI4-Lite registers
  input  wire logic                   s_axi_awvalid,
  output logic                        s_axi_awready,
  input  wire logic [11:0]            s_axi_awaddr,
  input  wire logic [2:0]             s_axi_awprot,
  input  wire logic                   s_axi_wvalid,
  output logic                        s_axi_wready,
  input  wire logic [31:0]            s_axi_wdata,
  input  wire logic [3:0]             s_axi_wstrb,
  output logic                        s_axi_bvalid,
  input  wire logic                   s_axi_bready,
  output logic [1:0]                  s_axi_bresp,
  input  wire logic                   s_axi_arvalid,
  output logic                        s_axi_arready,
  input  wire logic [11:0]            s_axi_araddr,
  input  wire logic [2:0]             s_axi_arprot,
  output logic                        s_axi_rvalid,
  input  wire logic                   s_axi_rready,
  output logic [31:0]                 s_axi_rdata,
  output logic [1:0]                  s_axi_rresp
);

  localparam int   NL        = n_lanes(MULT_ARCH, int'(CPLX_ONLY));
  localparam int   CW        = $clog2(FIFO_DEPTH) + 1;     // credit counter width
  localparam cfg_t CFG_RESET = cfg_reset(int'(CPLX_ONLY));

  // The prot inputs are ignored (spec 4.1)
  logic unused_prot;
  assign unused_prot = ^{s_axi_awprot, s_axi_arprot};

  // ==========================================================================
  // Registers
  // ==========================================================================
  cfg_t cfg_reg;
  logic busy, set_ovf, set_len_err;
  logic status_ovf, status_len_err, clr_ovf, clr_len_err;
  logic in_accept, out_accept;

  cmac_csr #(
    .MULT_ARCH (MULT_ARCH),
    .CPLX_ONLY (CPLX_ONLY),
    .FIFO_DEPTH(FIFO_DEPTH)
  ) u_csr (
    .aclk, .aresetn,
    .s_axi_awvalid, .s_axi_awready, .s_axi_awaddr,
    .s_axi_wvalid,  .s_axi_wready,  .s_axi_wdata, .s_axi_wstrb,
    .s_axi_bvalid,  .s_axi_bready,  .s_axi_bresp,
    .s_axi_arvalid, .s_axi_arready, .s_axi_araddr,
    .s_axi_rvalid,  .s_axi_rready,  .s_axi_rdata, .s_axi_rresp,
    .cfg        (cfg_reg),
    .busy       (busy),
    .set_ovf    (set_ovf),
    .set_len_err(set_len_err),
    .beat_inc   (in_accept),
    .result_inc (out_accept),
    .status_ovf, .status_len_err, .clr_ovf, .clr_len_err
  );

  // ==========================================================================
  // S0: input register, packet tracking, configuration snapshot
  // ==========================================================================
  logic                  in_pkt;          // a packet is open (beats accepted, no TLAST yet)
  logic                  first;           // the beat being offered starts a packet
  logic [LEN_W-1:0]      len_cnt, len_next;

  logic                  s0_v, s0_first, s0_last, s0_len_err;
  logic [TDATA_IN_W-1:0] s0_data;
  cfg_t                  s0_cfg;          // the packet's configuration snapshot (PK-02)

  assign in_accept = s_axis_tvalid & s_axis_tready;
  assign first     = ~in_pkt;

  // Beats in the packet including this one, saturating at 2^16 (> MAX_LEN)
  assign len_next = first ? LEN_W'(1)
                  : (len_cnt[LEN_W-1] ? len_cnt : len_cnt + 1'b1);

  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      s0_v    <= 1'b0;
      in_pkt  <= 1'b0;
      len_cnt <= '0;
      s0_cfg  <= CFG_RESET;
    end else begin
      s0_v <= in_accept;
      if (in_accept) begin
        in_pkt  <= ~s_axis_tlast;
        len_cnt <= len_next;
        // PK-02/PK-03: the snapshot is taken from the CFG register value in
        // the cycle the first beat is accepted, and only then (AST-26)
        if (first) s0_cfg <= cfg_reg;
      end
    end
  end

  // Data and per-beat flags: no reset, qualified by s0_v (IM-03)
  always_ff @(posedge aclk) begin
    if (in_accept) begin
      s0_data    <= s_axis_tdata;
      s0_first   <= first;
      s0_last    <= s_axis_tlast;
      s0_len_err <= (len_next > LEN_W'(MAX_LEN));
    end
  end

  // ==========================================================================
  // Control pipeline S1..S7. Valid bits are reset; the rest are not.
  // ==========================================================================
  logic       s1_v, s2_v, s3_v, s4_v, s5_v, s6_v, s7_v;
  logic       s1_first, s2_first, s3_first;
  logic       s1_last, s2_last, s3_last, s4_last;
  logic       s1_len_err, s2_len_err, s3_len_err, s4_len_err, s5_len_err, s6_len_err, s7_len_err;
  cfg_t       s1_cfg, s2_cfg, s3_cfg, s4_cfg, s5_cfg, s6_cfg;
  logic [3:0] s0_en, s1_en, s2_en, s3_en;   // per-lane enables, per stage

  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      {s1_v, s2_v, s3_v, s4_v, s5_v, s6_v, s7_v} <= '0;
    end else begin
      s1_v <= s0_v;
      s2_v <= s1_v;
      s3_v <= s2_v;
      s4_v <= s3_v;
      s5_v <= s4_v & s4_last;     // only TLAST beats continue past the lanes
      s6_v <= s5_v;
      s7_v <= s6_v;
    end
  end

  always_ff @(posedge aclk) begin
    s1_first <= s0_first;  s2_first <= s1_first;  s3_first <= s2_first;
    s1_last  <= s0_last;   s2_last  <= s1_last;   s3_last  <= s2_last;   s4_last <= s3_last;
    s1_cfg   <= s0_cfg;    s2_cfg   <= s1_cfg;    s3_cfg   <= s2_cfg;    s4_cfg  <= s3_cfg;
    s1_en    <= s0_en;     s2_en    <= s1_en;     s3_en    <= s2_en;
    s1_len_err <= s0_len_err;  s2_len_err <= s1_len_err;  s3_len_err <= s2_len_err;
    s4_len_err <= s3_len_err;
    if (s4_v && s4_last) begin
      s5_cfg     <= s4_cfg;
      s5_len_err <= s4_len_err;
    end
    if (s5_v) begin
      s6_cfg     <= s5_cfg;
      s6_len_err <= s5_len_err;
    end
    if (s6_v) begin
      s7_len_err <= s6_len_err;
    end
  end

  // ==========================================================================
  // S1..S4: operand routing and the lanes
  // ==========================================================================
  logic [3:0][15:0]    r_d, r_a, r_b;
  logic [3:0]          r_sub;
  logic [3:0][ACC_W-1:0] lane_p;

  cmac_router #(
    .MULT_ARCH(MULT_ARCH),
    .CPLX_ONLY(CPLX_ONLY)
  ) u_router (
    .tdata  (s0_data),
    .mode   (s0_cfg.mode),
    .d      (r_d),
    .a      (r_a),
    .b      (r_b),
    .sub    (r_sub),
    .lane_en(s0_en)
  );

  for (genvar i = 0; i < 4; i++) begin : g_lane
    if (i < NL) begin : g_on
      // Clock enables: a valid beat, and for lane 3 of a 3M build also the router's lane
      // enable (lane 3 idles in complex modes, IM-04). cmac_router never idles any other
      // lane, so their enables are not ANDed in: no constant-1 term is left in the logic.
      logic [4:1] ce;
      if (MULT_ARCH == ARCH_3M && i == 3) begin : g_gated
        assign ce = {s3_v & s3_en[i], s2_v & s2_en[i], s1_v & s1_en[i], s0_v & s0_en[i]};
      end else begin : g_free
        assign ce = {s3_v, s2_v, s1_v, s0_v};
      end

      cmac_lane #(
        .USE_PREADD(MULT_ARCH == ARCH_3M && i < 3)
      ) u_lane (
        .clk   (aclk),
        .ce1   (ce[1]),
        .ce2   (ce[2]),
        .ce3   (ce[3]),
        .ce4   (ce[4]),
        .d_in  (r_d[i]),
        .a_in  (r_a[i]),
        .b_in  (r_b[i]),
        .sub_in(r_sub[i]),
        .first3(s3_first),
        .p     (lane_p[i])
      );
    end else begin : g_off
      assign lane_p[i] = '0;     // CPLX-3M build: lane 3 does not exist
    end
  end

  // ==========================================================================
  // S5: combine, S6/S7: round and saturate (one cmac_round per field)
  // ==========================================================================
  logic [3:0][WIDE_W-1:0] s5_w;
  logic [3:0][OUT_W-1:0]  s7_y;
  logic [3:0]             s7_ovf;

  cmac_combine #(
    .MULT_ARCH(MULT_ARCH)
  ) u_combine (
    .clk   (aclk),
    .ce    (s4_v & s4_last),
    .mode  (s4_cfg.mode),
    .lane_p(lane_p),
    .w     (s5_w)
  );

  for (genvar i = 0; i < 4; i++) begin : g_field
    cmac_round u_round (
      .clk   (aclk),
      .ce6   (s5_v),
      .w     (s5_w[i]),
      .shift (s5_cfg.shift),
      .rnd   (s5_cfg.rnd),
      .ce7   (s6_v),
      .sat_en(s6_cfg.sat_en),
      .y_out (s7_y[i]),
      .ovf   (s7_ovf[i])
    );
  end

  // ==========================================================================
  // Output FIFO and credit-based flow control
  // ==========================================================================
  localparam int FW = TUSER_W + TDATA_OUT_W;   // 69

  logic          fifo_empty, fifo_full;
  logic [CW-1:0] fifo_count;
  logic [FW-1:0] fifo_rd;
  logic [CW-1:0] inflight, inflight_d, fifo_count_d, used_d;
  logic          tlast_accept;

  cmac_fifo #(
    .W    (FW),
    .DEPTH(FIFO_DEPTH)
  ) u_fifo (
    .clk    (aclk),
    .rst_n  (aresetn),
    .wr_en  (s7_v),
    .wr_data({s7_len_err, s7_ovf, s7_y}),
    .rd_en  (out_accept),
    .rd_data(fifo_rd),
    .empty  (fifo_empty),
    .full   (fifo_full),
    .count  (fifo_count)
  );

  assign m_axis_tvalid = ~fifo_empty;
  assign m_axis_tdata  = fifo_rd[TDATA_OUT_W-1:0];
  assign m_axis_tuser  = fifo_rd[FW-1:TDATA_OUT_W];
  assign m_axis_tlast  = 1'b1;                       // IF-02
  assign out_accept    = m_axis_tvalid & m_axis_tready;

  // Credits. inflight counts TLAST beats accepted whose result has not yet
  // been written into the FIFO. used = inflight + fifo_count. Both are
  // computed for the next cycle, so the registered ready reflects them with
  // no lag.
  assign tlast_accept = in_accept & s_axis_tlast;
  assign inflight_d   = inflight + CW'(tlast_accept) - CW'(s7_v);
  assign fifo_count_d = fifo_count + CW'(s7_v) - CW'(out_accept);
  assign used_d       = inflight_d + fifo_count_d;

  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      inflight      <= '0;
      s_axis_tready <= 1'b0;
    end else begin
      inflight      <= inflight_d;
      s_axis_tready <= (used_d <= CW'(FIFO_DEPTH - 1));
    end
  end

  // ==========================================================================
  // Status
  // ==========================================================================
  // RG-09: a packet is open, or a result is in the pipeline or the FIFO
  assign busy        = in_pkt | (inflight != '0) | ~fifo_empty;
  // ER-01/ER-02: flags are set as the result enters the FIFO, which is no
  // later than the cycle it first appears on m_axis
  assign set_ovf     = s7_v & (|s7_ovf);
  assign set_len_err = s7_v & s7_len_err;

`ifdef SIM
  //------------------------- white-box assertions -------------------------//
  // The pin assertions are in tb/cmac_SVA.sv. These need internal signals
  // (vplan AST-20..23, 26, 27). Compiled only with +define+SIM.

  // FIFO: never written when full, never read when empty (FC-04)
  property p_fifo_no_overflow;
      @(posedge aclk) disable iff (!aresetn)
      s7_v |-> !fifo_full;
  endproperty

  property p_fifo_no_underflow;
      @(posedge aclk) disable iff (!aresetn)
      out_accept |-> !fifo_empty;
  endproperty

  // Credits: every FIFO slot promised to a result in flight exists (FC-04)
  property p_credit_bound;
      @(posedge aclk) disable iff (!aresetn)
      (inflight + fifo_count) <= FIFO_DEPTH;
  endproperty

  // The in-flight counter equals the TLAST beats and results inside the pipeline
  property p_inflight_consistent;
      @(posedge aclk) disable iff (!aresetn)
      int'(inflight) == $countones({s0_v & s0_last, s1_v & s1_last, s2_v & s2_last, s3_v & s3_last,
                                    s4_v & s4_last, s5_v, s6_v, s7_v});
  endproperty

  // The packet configuration changes only when a first beat is taken (PK-02)
  property p_cfg_snapshot_stable;
      @(posedge aclk) disable iff (!aresetn)
      !(in_accept && first) |=> $stable(s0_cfg);
  endproperty

  a_fifo_no_overflow    : assert property (p_fifo_no_overflow);
  a_fifo_no_underflow   : assert property (p_fifo_no_underflow);
  a_credit_bound        : assert property (p_credit_bound);
  a_inflight_consistent : assert property (p_inflight_consistent);
  a_cfg_snapshot_stable : assert property (p_cfg_snapshot_stable);

  c_fifo_no_overflow    : cover property (p_fifo_no_overflow);
  c_fifo_no_underflow   : cover property (p_fifo_no_underflow);
  c_credit_bound        : cover property (p_credit_bound);
  c_inflight_consistent : cover property (p_inflight_consistent);
  c_cfg_snapshot_stable : cover property (p_cfg_snapshot_stable);

  // the properties above only mean something if the FIFO really fills up
  c_fifo_full           : cover property (@(posedge aclk) disable iff (!aresetn) fifo_full);
  c_credit_exhausted    : cover property (@(posedge aclk) disable iff (!aresetn) (inflight + fifo_count) == FIFO_DEPTH);

  // Lane 3 stays idle in complex modes, SIMD-3M build (IM-04): no stage enables it for a
  // complex beat (cmac_lane checks that its registers then hold)
  if (MULT_ARCH == ARCH_3M && !CPLX_ONLY) begin : g_lane3_sva
    property p_lane3_idle;
        @(posedge aclk) disable iff (!aresetn)
        !(s0_v && s0_cfg.mode[1] && s0_en[3]) && !(s1_v && s1_cfg.mode[1] && s1_en[3]) &&
        !(s2_v && s2_cfg.mode[1] && s2_en[3]) && !(s3_v && s3_cfg.mode[1] && s3_en[3]);
    endproperty

    a_lane3_idle : assert property (p_lane3_idle);
    c_lane3_idle : cover property (@(posedge aclk) disable iff (!aresetn) s0_v && s0_cfg.mode[1]);
  end
`endif

endmodule : cmac_top

`default_nettype wire
