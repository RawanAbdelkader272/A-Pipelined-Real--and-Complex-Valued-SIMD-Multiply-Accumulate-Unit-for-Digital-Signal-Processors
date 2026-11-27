// ============================================================================
// cmac_combine.sv - S5: combine the lane accumulators into the wide results
// (spec 12.4). Captured once per packet, when the TLAST beat leaves S4.
//
//   Mode        4M                          3M
//   REAL4       wi = Li                     wi = Li
//   DOT4        w0 = L0 + L1 + L2 + L3      w0 = L0 + L1 + L2 + L3
//   CPLX        re = L0 - L1, im = L2 + L3  re = L0 - L2, im = L0 + L1
//   CPLX_CONJ   re = L0 + L1, im = L2 - L3  re = L0 - L2, im = L0 - L1
//
// Fields a mode does not use are set to 0. A zero passes through rounding and
// saturation as zero with no overflow, which gives FMT-02 for free.
// 50 bits hold the sum of four 48-bit lanes exactly (Appendix B).
// ============================================================================
`default_nettype none

module cmac_combine
  import cmac_pkg::*;
#(
  parameter int MULT_ARCH = ARCH_4M
) (
  input  wire logic                     clk,
  input  wire logic                     ce,      // S4 holds a packet's final lane values
  input  wire mode_e                    mode,    // S4 configuration
  input  wire logic [3:0][ACC_W-1:0]    lane_p,  // lane accumulators L0..L3
  output logic [3:0][WIDE_W-1:0]        w        // S5: wide results w0..w3
);

  logic signed [WIDE_W-1:0] l0, l1, l2, l3;
  logic [3:0][WIDE_W-1:0]   w_d;

  // Sign-extend 48 -> 50 bits
  assign l0 = {{(WIDE_W-ACC_W){lane_p[0][ACC_W-1]}}, lane_p[0]};
  assign l1 = {{(WIDE_W-ACC_W){lane_p[1][ACC_W-1]}}, lane_p[1]};
  assign l2 = {{(WIDE_W-ACC_W){lane_p[2][ACC_W-1]}}, lane_p[2]};
  assign l3 = {{(WIDE_W-ACC_W){lane_p[3][ACC_W-1]}}, lane_p[3]};

  always_comb begin
    w_d = '0;
    case (mode)
      MODE_REAL4: begin
        w_d[0] = l0;
        w_d[1] = l1;
        w_d[2] = l2;
        w_d[3] = l3;
      end
      MODE_DOT4: begin
        w_d[0] = (l0 + l1) + (l2 + l3);     // balanced adder tree
      end
      MODE_CPLX: begin
        if (MULT_ARCH == ARCH_4M) begin
          w_d[0] = l0 - l1;
          w_d[1] = l2 + l3;
        end else begin
          w_d[0] = l0 - l2;
          w_d[1] = l0 + l1;
        end
      end
      MODE_CPLX_CONJ: begin
        if (MULT_ARCH == ARCH_4M) begin
          w_d[0] = l0 + l1;
          w_d[1] = l2 - l3;
        end else begin
          w_d[0] = l0 - l2;
          w_d[1] = l0 - l1;
        end
      end
      default: w_d = '0;
    endcase
  end

  // Datapath register: no reset (IM-03)
  always_ff @(posedge clk) begin
    if (ce) w <= w_d;
  end

endmodule : cmac_combine

`default_nettype wire
