// ============================================================================
// cmac_lane.sv - One multiply-accumulate lane, written to map onto a DSP48E2
// (spec 12.2, UG579 figure 2-1, UG901 "pre-adder" and "MACC" templates)
//
//   D ──►[d1]──┐
//              (±)──►[ad2]──┐
//   A ──►[a1]──┘            (×)──►[m3]──►(+)──►[p]──┬──► p
//   B ──►[b1]──►[b2]────────┘              ▲        │
//                                          └ first3 ? 0 : p
//
//   Stage  Register   DSP48E2 equivalent
//   S1     d1 a1 b1   DREG AREG B1REG (+ INMODEREG for sub1)
//   S2     ad2 b2     ADREG B2REG          (4M lanes: A2REG B2REG)
//   S3     m3         MREG                 (+ OPMODEREG for first3)
//   S4     p          PREG
//
// Every register has a clock enable (ce1..ce4) driven by "valid beat for this
// lane in the previous stage". Idle lanes therefore do not toggle (IM-04),
// and p only accumulates real beats. There is no reset: these are datapath
// registers whose validity is tracked by the reset control bits in cmac_top
// (IM-03), and the DSP48E2 registers only offer a synchronous reset anyway.
// ============================================================================
`default_nettype none

module cmac_lane #(
  parameter bit USE_PREADD = 1'b1   // 0 in 4M builds: the lane is a plain D*B MACC
) (
  input  wire logic               clk,
  input  wire logic               ce1,      // beat in S0 is valid for this lane
  input  wire logic               ce2,      // beat in S1 ...
  input  wire logic               ce3,      // beat in S2 ...
  input  wire logic               ce4,      // beat in S3 ...
  input  wire logic signed [15:0] d_in,     // S0-timed operands (from cmac_router)
  input  wire logic signed [15:0] a_in,
  input  wire logic signed [15:0] b_in,
  input  wire logic               sub_in,   // S0-timed: 1 = (D - A), 0 = (D + A)
  input  wire logic               first3,   // S3-timed: the beat in m3 is a packet's first
  output logic signed [47:0]      p         // S4: lane accumulator
);

  logic signed [15:0] d1, a1, b1, b2;
  logic               sub1;
  logic signed [16:0] ad2;
  logic signed [32:0] m3;

  // Sign-extended copies for the 17-bit pre-adder. Doing the subtraction at
  // 17 bits is what makes (-32768) - 32767 exact (spec 12.3 "Why").
  logic signed [16:0] d1x, a1x;
  assign d1x = {d1[15], d1};
  assign a1x = {a1[15], a1};

  always_ff @(posedge clk) begin
    // S1: input registers
    if (ce1) begin
      d1   <= d_in;
      a1   <= a_in;
      b1   <= b_in;
      sub1 <= sub_in;
    end
    // S2: pre-adder (or a plain pipeline register in 4M lanes)
    if (ce2) begin
      if (USE_PREADD) ad2 <= sub1 ? (d1x - a1x) : (d1x + a1x);
      else            ad2 <= d1x;
      b2 <= b1;
    end
    // S3: multiplier, 17 x 16 -> 33 bits signed
    if (ce3) begin
      m3 <= ad2 * b2;
    end
    // S4: loadable accumulator. On a packet's first beat the accumulator is
    // loaded instead of added to, so it never needs clearing (spec 12.2).
    if (ce4) begin
      p <= (first3 ? 48'sd0 : p) + {{15{m3[32]}}, m3};
    end
  end

`ifdef SIM
  //------------------------- white-box assertions -------------------------//
  // A stage register changes only when its clock enable is high. With
  // cmac_top's p_lane3_idle this proves IM-04, and it keeps the accumulator
  // from moving in a cycle without a beat. `===` is used because these
  // registers have no reset (X until the first beat). Compiled only with +define+SIM.

  property p_hold_s1;
      @(posedge clk) !ce1 |=> ({d1, a1, b1, sub1} === $past({d1, a1, b1, sub1}));
  endproperty

  property p_hold_s2;
      @(posedge clk) !ce2 |=> ({ad2, b2} === $past({ad2, b2}));
  endproperty

  property p_hold_s3;
      @(posedge clk) !ce3 |=> (m3 === $past(m3));
  endproperty

  property p_hold_s4;
      @(posedge clk) !ce4 |=> (p === $past(p));
  endproperty

  a_hold_s1 : assert property (p_hold_s1);
  a_hold_s2 : assert property (p_hold_s2);
  a_hold_s3 : assert property (p_hold_s3);
  a_hold_s4 : assert property (p_hold_s4);

  c_hold_s1 : cover property (p_hold_s1);
  c_hold_s2 : cover property (p_hold_s2);
  c_hold_s3 : cover property (p_hold_s3);
  c_hold_s4 : cover property (p_hold_s4);
`endif

endmodule : cmac_lane

`default_nettype wire
