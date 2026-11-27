// ============================================================================
// cmac_fifo.sv - Synchronous first-word-fall-through FIFO for results
//
// "First word fall through" (FWFT): the oldest entry is visible on rd_data
// whenever the FIFO is not empty, so it can drive m_axis directly:
//   m_axis_tvalid = !empty,  m_axis_tdata = rd_data,  pop = tvalid && tready
//
// The storage has no reset and an asynchronous read, so Vivado maps it onto
// distributed RAM (LUTRAM): 16 x 69 bits fits in a handful of RAM32M16 cells.
// The pointers and the count are control registers and do have a reset.
//
// Overflow is prevented outside this block by the credit logic in cmac_top;
// the white-box assertions in cmac_top (a_fifo_no_overflow / a_fifo_no_underflow)
// check that it never happens.
// ============================================================================
`default_nettype none

module cmac_fifo #(
  parameter int W     = 69,
  parameter int DEPTH = 16                     // must be a power of two
) (
  input  wire logic                       clk,
  input  wire logic                       rst_n,
  input  wire logic                       wr_en,
  input  wire logic [W-1:0]               wr_data,
  input  wire logic                       rd_en,
  output logic [W-1:0]                    rd_data,
  output logic                            empty,
  output logic                            full,
  output logic [$clog2(DEPTH):0]          count
);

  localparam int AW = $clog2(DEPTH);

  logic [W-1:0]  mem [DEPTH];
  logic [AW-1:0] wr_ptr, rd_ptr;

  always_ff @(posedge clk) begin
    if (wr_en) mem[wr_ptr] <= wr_data;
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      wr_ptr <= '0;
      rd_ptr <= '0;
      count  <= '0;
    end else begin
      if (wr_en) wr_ptr <= wr_ptr + 1'b1;
      if (rd_en) rd_ptr <= rd_ptr + 1'b1;
      count <= count + (AW+1)'(wr_en) - (AW+1)'(rd_en);
    end
  end

  assign rd_data = mem[rd_ptr];
  assign empty   = (count == '0);
  assign full    = (count == (AW+1)'(DEPTH));

endmodule : cmac_fifo

`default_nettype wire
