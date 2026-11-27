// ============================================================================
// cmac_round.sv - S6 (shift, rounding decision) and S7 (rounding increment,
// saturate or wrap, overflow flag) for one output field (spec 6.3, 6.4).
//
// For s = SHIFT (clamped to 51) and the wide value w:
//
//   q      = floor(w / 2^s)          arithmetic right shift
//   rbit   = bit (s-1) of w          r >= h       (h = 2^(s-1), the half)
//   sticky = OR of bits (s-2)..0     r >  h  is  rbit & sticky
//                                    r == h  is  rbit & ~sticky
//
//   TRUNC      inc = 0
//   HALF_UP    inc = rbit                              (r >= h)
//   HALF_EVEN  inc = rbit & (sticky | q[0])            (r > h, or tie and q odd)
//   HALF_AWAY  inc = rbit & (sticky | ~sign(w))        (r > h, or tie and w >= 0)
//
//   y = q + inc
//
// Why the work is split this way: the barrel shifter and the rounding
// decision fill S6. The increment, the range check and the saturation
// multiplexer fill S7. Each stage then has a short logic path at 300 MHz.
//
// Why 52 bits: w is sign-extended from 50 to 52 bits, so that for s = 51
// "bit s-1" (bit 50) exists and is a copy of the sign. No special case is
// needed for large shifts. Every SHIFT >= 51 behaves as 51 (spec 6.3 note).
// ============================================================================
`default_nettype none

module cmac_round
  import cmac_pkg::*;
(
  input  wire logic              clk,
  // S5 -> S6
  input  wire logic              ce6,      // S5 holds a valid result
  input  wire logic [WIDE_W-1:0] w,        // S5 wide value
  input  wire logic [5:0]        shift,    // S5 configuration
  input  wire rnd_e              rnd,
  // S6 -> S7
  input  wire logic              ce7,      // S6 holds a valid result
  input  wire logic              sat_en,   // S6 configuration
  output logic [OUT_W-1:0]       y_out,    // S7 output field
  output logic                   ovf       // S7 overflow flag (FN-08)
);

  // ---------------- S6: shift and rounding decision ----------------
  logic signed [RND_W-1:0] we, q_d;
  logic        [RND_W-1:0] half_mask, low_mask;
  logic        [5:0]       s;
  logic                    rbit, sticky, inc_d;

  assign s  = (shift > 6'(SHIFT_CLAMP)) ? 6'(SHIFT_CLAMP) : shift;
  assign we = {{(RND_W-WIDE_W){w[WIDE_W-1]}}, w};

  always_comb begin
    q_d       = we >>> s;
    half_mask = (s == 6'd0) ? '0 : ({{(RND_W-1){1'b0}}, 1'b1} << (s - 6'd1));
    low_mask  = (s <= 6'd1) ? '0 : (half_mask - 1'b1);
    rbit      = |(we & half_mask);
    sticky    = |(we & low_mask);
    case (rnd)
      RND_TRUNC:     inc_d = 1'b0;
      RND_HALF_UP:   inc_d = rbit;
      RND_HALF_EVEN: inc_d = rbit & (sticky | q_d[0]);
      RND_HALF_AWAY: inc_d = rbit & (sticky | ~w[WIDE_W-1]);
      default:       inc_d = 1'b0;
    endcase
  end

  logic signed [RND_W-1:0] q6;
  logic                    inc6;

  always_ff @(posedge clk) begin
    if (ce6) begin
      q6   <= q_d;
      inc6 <= inc_d;
    end
  end

  // ---------------- S7: increment, range check, saturate / wrap ----------------
  logic signed [RND_W-1:0] y;
  logic                    in_range;
  logic [OUT_W-1:0]        y_d;

  assign y = q6 + {{(RND_W-1){1'b0}}, inc6};   // cannot overflow: |q| <= 2^49

  // y fits Q1.15 exactly when bits [51:15] are all copies of the sign bit
  assign in_range = (y[RND_W-1:OUT_W-1] == '0) || (y[RND_W-1:OUT_W-1] == '1);

  always_comb begin
    if (in_range || !sat_en) y_d = y[OUT_W-1:0];          // in range, or wrap
    else if (y[RND_W-1])     y_d = 16'h8000;              // negative saturation
    else                     y_d = 16'h7FFF;              // positive saturation
  end

  always_ff @(posedge clk) begin
    if (ce7) begin
      y_out <= y_d;
      ovf   <= ~in_range;
    end
  end

endmodule : cmac_round

`default_nettype wire
