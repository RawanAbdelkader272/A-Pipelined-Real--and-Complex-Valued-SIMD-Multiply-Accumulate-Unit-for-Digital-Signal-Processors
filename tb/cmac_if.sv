// Interface of the CMAC stream pins and the reset: everything the cmac agent drives and sees
interface cmac_if (input bit clk);

    // reset of the whole DUT (driven by the cmac agent)
    logic         aresetn;

    // operands in (s_axis)
    logic         s_tvalid, s_tlast;
    logic [127:0] s_tdata;
    logic         s_tready;

    // results out (m_axis)
    logic         m_tready;
    logic         m_tvalid, m_tlast;
    logic [63:0]  m_tdata;
    logic [4:0]   m_tuser;

    // written by the scoreboard, only to look at the golden model in the waveform
    logic [63:0]  m_tdata_ref;
    logic [4:0]   m_tuser_ref;
    logic         mismatch;

    modport DUT (input  clk, aresetn, s_tvalid, s_tdata, s_tlast, m_tready,
                 output s_tready, m_tvalid, m_tdata, m_tuser, m_tlast);

endinterface : cmac_if
