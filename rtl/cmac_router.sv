// ============================================================================
// cmac_router.sv - Operand routing from the S0 beat into the lanes
// (spec 12.3). Purely combinational; the lanes register its outputs in S1.
//
// Each lane computes (D +/- A) * B. The tables below are spec 12.3:
//
//   REAL4 / DOT4 (both architectures): lane i  D = Ai, A = 0, B = Bi
//
//   Complex, 4M:  L0 = ar*br   L1 = ai*bi   L2 = ai*br   L3 = ar*bi
//   Complex, 3M:  L0 = br*(ar+ai)
//                 L1 = ar*(bi-br)  [CPLX]   ar*(bi+br)  [CONJ]
//                 L2 = ai*(br+bi)  [CPLX]   ai*(br-bi)  [CONJ]
//                 L3 idle
//
// Lane 0's D and B inputs never need a multiplexer, and in 4M builds lanes 0
// and 1 need none at all. In CPLX_ONLY builds every multiplexer collapses,
// because the complex bit of MODE is a constant 1.
// ============================================================================
`default_nettype none

module cmac_router
  import cmac_pkg::*;
#(
  parameter int MULT_ARCH = ARCH_4M,
  parameter bit CPLX_ONLY = 1'b0
) (
  input  wire logic [TDATA_IN_W-1:0] tdata,    // S0 beat
  input  wire mode_e                 mode,     // S0 configuration snapshot
  output logic [3:0][15:0]           d,
  output logic [3:0][15:0]           a,
  output logic [3:0][15:0]           b,
  output logic [3:0]                 sub,      // 1 = D - A
  output logic [3:0]                 lane_en   // 0 = lane idle for this beat
);

  logic [3:0][15:0] fa, fb;   // input fields A0..A3, B0..B3 (spec 5.1)
  logic             cplx, conj;

  always_comb begin
    for (int i = 0; i < 4; i++) begin
      fa[i] = tdata[16*i      +: 16];
      fb[i] = tdata[64 + 16*i +: 16];
    end
  end

  assign cplx = CPLX_ONLY ? 1'b1 : mode[1];
  assign conj = mode[0];

  always_comb begin
    // Default: REAL4 / DOT4 routing
    for (int i = 0; i < 4; i++) begin
      d[i]       = fa[i];
      a[i]       = 16'd0;
      b[i]       = fb[i];
      sub[i]     = 1'b0;
      lane_en[i] = 1'b1;
    end

    if (cplx) begin
      if (MULT_ARCH == ARCH_4M) begin
        // L0 = ar*br and L1 = ai*bi are the defaults
        d[2] = fa[1];  b[2] = fb[0];                     // L2 = ai*br
        d[3] = fa[0];  b[3] = fb[1];                     // L3 = ar*bi
      end else begin
        a[0] = fa[1];                                    // L0 = br*(ar+ai)
        d[1] = fb[1];  a[1] = fb[0];  b[1] = fa[0];      // L1 = ar*(bi -/+ br)
        sub[1] = ~conj;
        d[2] = fb[0];  a[2] = fb[1];  b[2] = fa[1];      // L2 = ai*(br +/- bi)
        sub[2] = conj;
        d[3] = 16'd0;  b[3] = 16'd0;                     // L3 idle: operands forced
        lane_en[3] = 1'b0;                               // to 0, clock enables low
      end
    end
  end

endmodule : cmac_router

`default_nettype wire
