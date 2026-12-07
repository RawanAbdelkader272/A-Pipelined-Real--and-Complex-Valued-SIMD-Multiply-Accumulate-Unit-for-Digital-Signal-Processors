// Interface of the AXI4-Lite register pins: everything the csr agent drives and sees
interface csr_if (input bit clk);

    // copy of the DUT reset (assigned in tb_top), only read here
    logic        aresetn;

    // write address, write data, write response
    logic        awvalid, awready;
    logic [11:0] awaddr;
    logic [2:0]  awprot;
    logic        wvalid, wready;
    logic [31:0] wdata;
    logic [3:0]  wstrb;
    logic        bvalid, bready;
    logic [1:0]  bresp;

    // read address, read data
    logic        arvalid, arready;
    logic [11:0] araddr;
    logic [2:0]  arprot;
    logic        rvalid, rready;
    logic [31:0] rdata;
    logic [1:0]  rresp;

    // set at every rising edge that samples the reset low. The driver clears it when an access
    // starts and aborts the access if it gets set: a reset makes the DUT forget a half-done access.
    bit reset_seen;
    always @(posedge clk) if (aresetn === 1'b0) reset_seen <= 1'b1;

    modport DUT (input  clk, aresetn, awvalid, awaddr, awprot, wvalid, wdata, wstrb, bready,
                        arvalid, araddr, arprot, rready,
                 output awready, wready, bvalid, bresp, arready, rvalid, rdata, rresp);

endinterface : csr_if
