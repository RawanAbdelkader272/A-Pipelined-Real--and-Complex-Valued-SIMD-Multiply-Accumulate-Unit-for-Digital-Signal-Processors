// ============================================================================
// cmac_csr.sv - AXI4-Lite register block (spec 4, 10, 11)
//
// Write channel
//   AW and W are accepted independently, in either order or together, and
//   held until both have arrived. The register is written at the clock edge
//   where BVALID rises, so the new value is visible from the first BVALID
//   cycle (PK-03, RG-06). One write is outstanding at a time (IF-04): AWREADY
//   and WREADY stay low from the write until its B handshake.
//
// Read channel
//   RDATA is captured at the edge where the AR handshake happens, so it is
//   the register value in the cycle the address was accepted (RG-06).
//   One read is outstanding at a time.
//
// Every READY and VALID output is a flip-flop (IF-06). Their next values are
// computed from the next state, so a channel is ready again in the cycle
// right after its previous response was accepted.
// ============================================================================
`default_nettype none

module cmac_csr
  import cmac_pkg::*;
#(
  parameter int MULT_ARCH  = ARCH_4M,
  parameter bit CPLX_ONLY  = 1'b0,
  parameter int FIFO_DEPTH = 16
) (
  input  wire logic        aclk,
  input  wire logic        aresetn,

  // AXI4-Lite slave
  input  wire logic        s_axi_awvalid,
  output logic             s_axi_awready,
  input  wire logic [11:0] s_axi_awaddr,
  input  wire logic        s_axi_wvalid,
  output logic             s_axi_wready,
  input  wire logic [31:0] s_axi_wdata,
  input  wire logic [3:0]  s_axi_wstrb,
  output logic             s_axi_bvalid,
  input  wire logic        s_axi_bready,
  output logic [1:0]       s_axi_bresp,
  input  wire logic        s_axi_arvalid,
  output logic             s_axi_arready,
  input  wire logic [11:0] s_axi_araddr,
  output logic             s_axi_rvalid,
  input  wire logic        s_axi_rready,
  output logic [31:0]      s_axi_rdata,
  output logic [1:0]       s_axi_rresp,

  // To and from the datapath
  output cfg_t             cfg,           // current CFG register
  input  wire logic        busy,          // STATUS.BUSY (RG-09)
  input  wire logic        set_ovf,       // a result with an OVF bit enters the FIFO
  input  wire logic        set_len_err,   // a result with LEN_ERR enters the FIFO
  input  wire logic        beat_inc,      // s_axis transfer
  input  wire logic        result_inc,    // m_axis transfer

  // Visible for white-box assertions and coverage
  output logic             status_ovf,
  output logic             status_len_err,
  output logic             clr_ovf,
  output logic             clr_len_err
);

  localparam cfg_t        CFG_RESET = cfg_reset(int'(CPLX_ONLY));
  localparam logic [31:0] HWCFG     = hwcfg_value(MULT_ARCH, int'(CPLX_ONLY), FIFO_DEPTH);

  // --------------------------------------------------------------------------
  // Address decode: word index = addr[11:2]; bits [1:0] are ignored
  // --------------------------------------------------------------------------
  function automatic logic is_mapped(logic [11:0] addr);
    return (addr[11:2] <= ADDR_RESULT_CNT[11:2]);
  endfunction

  function automatic logic is_reg(logic [11:0] addr, logic [11:0] reg_addr);
    return (addr[11:2] == reg_addr[11:2]);
  endfunction

  // --------------------------------------------------------------------------
  // Write channel
  // --------------------------------------------------------------------------
  logic        aw_held, w_held;
  logic [11:0] aw_addr_q;
  logic [31:0] w_data_q;
  logic [3:0]  w_strb_q;

  logic        aw_hs, w_hs, b_hs, do_write;
  logic [11:0] waddr;
  logic [31:0] wdata;
  logic [3:0]  wstrb;
  logic        aw_held_d, w_held_d, bvalid_d;

  assign aw_hs    = s_axi_awvalid & s_axi_awready;
  assign w_hs     = s_axi_wvalid  & s_axi_wready;
  assign b_hs     = s_axi_bvalid  & s_axi_bready;
  assign do_write = (aw_held | aw_hs) & (w_held | w_hs);

  assign waddr = aw_held ? aw_addr_q : s_axi_awaddr;
  assign wdata = w_held  ? w_data_q  : s_axi_wdata;
  assign wstrb = w_held  ? w_strb_q  : s_axi_wstrb;

  assign aw_held_d = do_write ? 1'b0 : (aw_held | aw_hs);
  assign w_held_d  = do_write ? 1'b0 : (w_held  | w_hs);
  assign bvalid_d  = do_write | (s_axi_bvalid & ~s_axi_bready);

  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      aw_held       <= 1'b0;
      w_held        <= 1'b0;
      s_axi_awready <= 1'b0;
      s_axi_wready  <= 1'b0;
      s_axi_bvalid  <= 1'b0;
    end else begin
      aw_held       <= aw_held_d;
      w_held        <= w_held_d;
      s_axi_bvalid  <= bvalid_d;
      s_axi_awready <= ~aw_held_d & ~bvalid_d;
      s_axi_wready  <= ~w_held_d  & ~bvalid_d;
    end
  end

  // Payload registers: no reset needed, qualified by the held flags
  always_ff @(posedge aclk) begin
    if (aw_hs && !do_write) aw_addr_q <= s_axi_awaddr;
    if (w_hs  && !do_write) begin
      w_data_q <= s_axi_wdata;
      w_strb_q <= s_axi_wstrb;
    end
    if (do_write) s_axi_bresp <= is_mapped(waddr) ? RESP_OKAY : RESP_SLVERR;
  end

  // --------------------------------------------------------------------------
  // Registers
  // --------------------------------------------------------------------------
  logic        wr_cfg, wr_status;
  logic [31:0] beat_cnt, result_cnt;

  assign wr_cfg    = do_write & is_reg(waddr, ADDR_CFG);
  assign wr_status = do_write & is_reg(waddr, ADDR_STATUS);

  // W1C: writing 1 clears, writing 0 has no effect, WSTRB[0] covers bits 7:0
  assign clr_ovf     = wr_status & wstrb[0] & wdata[0];
  assign clr_len_err = wr_status & wstrb[0] & wdata[1];

  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      cfg            <= CFG_RESET;
      status_ovf     <= 1'b0;
      status_len_err <= 1'b0;
      beat_cnt       <= '0;
      result_cnt     <= '0;
    end else begin
      // CFG: only the bytes with a WSTRB bit change (RG-03); reserved bits
      // are not stored, so they read as 0 (RG-02)
      if (wr_cfg && wstrb[0]) begin
        cfg.mode   <= mode_e'({(CPLX_ONLY ? 1'b1 : wdata[1]), wdata[0]});  // RG-10
        cfg.rnd    <= rnd_e'(wdata[3:2]);
        cfg.sat_en <= wdata[4];
      end
      if (wr_cfg && wstrb[1]) begin
        cfg.shift  <= wdata[13:8];
      end
      // Sticky flags: a hardware set wins over a software clear (RG-07)
      status_ovf     <= (status_ovf     & ~clr_ovf)     | set_ovf;
      status_len_err <= (status_len_err & ~clr_len_err) | set_len_err;
      // Free-running, wrapping counters (RG-08)
      beat_cnt   <= beat_cnt   + 32'(beat_inc);
      result_cnt <= result_cnt + 32'(result_inc);
    end
  end

  // --------------------------------------------------------------------------
  // Read channel
  // --------------------------------------------------------------------------
  logic        ar_hs, rvalid_d;
  logic [31:0] rdata_d;

  assign ar_hs    = s_axi_arvalid & s_axi_arready;
  assign rvalid_d = ar_hs | (s_axi_rvalid & ~s_axi_rready);

  always_comb begin
    rdata_d = 32'd0;                                  // unmapped: RDATA = 0 (RG-04)
    case (s_axi_araddr[11:2])
      ADDR_ID[11:2]:         rdata_d = ID_VALUE;
      ADDR_HWCFG[11:2]:      rdata_d = HWCFG;
      ADDR_CFG[11:2]:        rdata_d = cfg_to_reg(cfg);
      ADDR_STATUS[11:2]:     rdata_d = {23'd0, busy, 6'd0, status_len_err, status_ovf};
      ADDR_BEAT_CNT[11:2]:   rdata_d = beat_cnt;
      ADDR_RESULT_CNT[11:2]: rdata_d = result_cnt;
      default:               rdata_d = 32'd0;
    endcase
  end

  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      s_axi_rvalid  <= 1'b0;
      s_axi_arready <= 1'b0;
    end else begin
      s_axi_rvalid  <= rvalid_d;
      s_axi_arready <= ~rvalid_d;
    end
  end

  always_ff @(posedge aclk) begin
    if (ar_hs) begin
      s_axi_rdata <= rdata_d;
      s_axi_rresp <= is_mapped(s_axi_araddr) ? RESP_OKAY : RESP_SLVERR;
    end
  end

`ifdef SIM
  //------------------------- white-box assertions -------------------------//
  // STATUS flag mechanics (vplan AST-24, AST-25). Compiled only with +define+SIM.

  // A flag falls only after a W1C clear or a reset (RG-07, ER-01, ER-02)
  property p_status_sticky_ovf;
      @(posedge aclk)
      (aresetn && $fell(status_ovf)) |-> ($past(clr_ovf) || $past(!aresetn));
  endproperty

  property p_status_sticky_len_err;
      @(posedge aclk)
      (aresetn && $fell(status_len_err)) |-> ($past(clr_len_err) || $past(!aresetn));
  endproperty

  // A hardware set in the same cycle as a software clear wins (RG-07)
  property p_status_set_wins_ovf;
      @(posedge aclk) disable iff (!aresetn)
      (set_ovf && clr_ovf) |=> status_ovf;
  endproperty

  property p_status_set_wins_len_err;
      @(posedge aclk) disable iff (!aresetn)
      (set_len_err && clr_len_err) |=> status_len_err;
  endproperty

  a_status_sticky_ovf       : assert property (p_status_sticky_ovf);
  a_status_sticky_len_err   : assert property (p_status_sticky_len_err);
  a_status_set_wins_ovf     : assert property (p_status_set_wins_ovf);
  a_status_set_wins_len_err : assert property (p_status_set_wins_len_err);

  c_status_sticky_ovf       : cover property (p_status_sticky_ovf);
  c_status_sticky_len_err   : cover property (p_status_sticky_len_err);
  c_status_set_wins_ovf     : cover property (p_status_set_wins_ovf);
  c_status_set_wins_len_err : cover property (p_status_set_wins_len_err);
`endif

endmodule : cmac_csr

`default_nettype wire
