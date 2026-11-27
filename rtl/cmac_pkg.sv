// ============================================================================
// cmac_pkg.sv - CMAC constants, types and register map (docs/spec.md 3, 6, 10)
// ============================================================================

package cmac_pkg;

  // --------------------------------------------------------------------------
  // Build parameters (spec 3). Widths are named for readability; v1 is
  // verified only at these values.
  // --------------------------------------------------------------------------
  localparam int ARCH_4M     = 0;
  localparam int ARCH_3M     = 1;

  localparam int DATA_W      = 16;                 // input field (Q1.15)
  localparam int OUT_W       = 16;                 // output field (Q1.15)
  localparam int ACC_W       = 48;                 // lane accumulator (DSP48E2 P)
  localparam int PRE_W       = DATA_W + 1;         // 17: pre-adder output
  localparam int PROD_W      = PRE_W + DATA_W;     // 33: 17 x 16 product
  localparam int WIDE_W      = ACC_W + 2;          // 50: sum of four lanes, exact
  localparam int RND_W       = WIDE_W + 2;         // 52: w sign-extended so that
                                                   //     SHIFT up to 51 needs no special case
  localparam int SHIFT_CLAMP = 51;                 // spec 6.3 implementation note
  localparam int MAX_LEN     = 2**(ACC_W - 32) - 1; // 65 535 (Appendix B)
  localparam int LEN_W       = 17;                 // packet length counter, saturating
  localparam int LATENCY     = 9;                  // TLAST accepted -> m_axis_tvalid (FC-02)
  localparam int TDATA_IN_W  = 8 * DATA_W;         // 128
  localparam int TDATA_OUT_W = 4 * OUT_W;          // 64
  localparam int TUSER_W     = 5;                  // {LEN_ERR, OVF[3:0]}

  localparam logic [7:0]  VERSION  = 8'h10;        // v1.0
  localparam logic [31:0] ID_VALUE = 32'h434D_4143; // ASCII "CMAC"

  // --------------------------------------------------------------------------
  // CFG fields (spec 6.1, 6.3, 10.2)
  // --------------------------------------------------------------------------
  typedef enum logic [1:0] {
    MODE_REAL4     = 2'd0,
    MODE_DOT4      = 2'd1,
    MODE_CPLX      = 2'd2,
    MODE_CPLX_CONJ = 2'd3
  } mode_e;

  typedef enum logic [1:0] {
    RND_TRUNC     = 2'd0,
    RND_HALF_UP   = 2'd1,
    RND_HALF_EVEN = 2'd2,
    RND_HALF_AWAY = 2'd3
  } rnd_e;

  // The configuration snapshot that travels down the pipeline with each beat
  // (spec 12.1: "the configuration travels with the data"). 11 bits.
  typedef struct packed {
    logic [5:0] shift;
    logic       sat_en;
    rnd_e       rnd;
    mode_e      mode;
  } cfg_t;

  // --------------------------------------------------------------------------
  // Register map (spec 10.1). Byte offsets; bits [1:0] are ignored.
  // --------------------------------------------------------------------------
  localparam logic [11:0] ADDR_ID         = 12'h000;
  localparam logic [11:0] ADDR_HWCFG      = 12'h004;
  localparam logic [11:0] ADDR_CFG        = 12'h008;
  localparam logic [11:0] ADDR_STATUS     = 12'h00C;
  localparam logic [11:0] ADDR_BEAT_CNT   = 12'h010;
  localparam logic [11:0] ADDR_RESULT_CNT = 12'h014;

  localparam logic [1:0]  RESP_OKAY       = 2'b00;
  localparam logic [1:0]  RESP_SLVERR     = 2'b10;

  // --------------------------------------------------------------------------
  // Derived constants
  // --------------------------------------------------------------------------
  function automatic int n_lanes(int mult_arch, int cplx_only);
    return (cplx_only != 0 && mult_arch == ARCH_3M) ? 3 : 4;
  endfunction

  // CFG reset value: MODE = REAL4 (CPLX in CPLX_ONLY builds), RND = TRUNC,
  // SAT_EN = 1, SHIFT = 15  ->  0x0000_0F10 / 0x0000_0F12
  function automatic cfg_t cfg_reset(int cplx_only);
    if (cplx_only != 0) return cfg_t'({6'd15, 1'b1, RND_TRUNC, MODE_CPLX});
    else                return cfg_t'({6'd15, 1'b1, RND_TRUNC, MODE_REAL4});
  endfunction

  function automatic logic [31:0] cfg_to_reg(cfg_t c);
    return {18'd0, c.shift, 3'd0, c.sat_en, c.rnd, c.mode};
  endfunction

  // HWCFG (spec 10.2): {FIFO_DEPTH, LATENCY, N_LANES, 2'b0, CPLX_ONLY, MULT_ARCH, VERSION}
  function automatic logic [31:0] hwcfg_value(int mult_arch, int cplx_only, int fifo_depth);
    return {8'(fifo_depth), 8'(LATENCY), 4'(n_lanes(mult_arch, cplx_only)), 2'b00,
            1'(cplx_only != 0), 1'(mult_arch == ARCH_3M), VERSION};
  endfunction

endpackage : cmac_pkg
