package cmac_shared_pkg;

    // CFG.MODE and CFG.RND encodings (spec 6.1, 6.3)
    typedef enum bit [1:0] {REAL4 = 2'b00, DOT4 = 2'b01, CPLX = 2'b10, CPLX_CONJ = 2'b11} mode_e;
    typedef enum bit [1:0] {TRUNC = 2'b00, HALF_UP = 2'b01, HALF_EVEN = 2'b10, HALF_AWAY = 2'b11} rnd_e;

    // stimulus profiles of the stream sequence item
    typedef enum {LEN_MIXED, LEN_SHORT, LEN_ONE} len_mode_e;                    // packet lengths
    typedef enum {READY_ALWAYS, READY_RANDOM, READY_BURSTY, READY_STALL} ready_mode_e; // m_tready

    // AXI4-Lite access types
    typedef enum {CSR_READ, CSR_WRITE, CSR_WRITE_READ} csr_op_e;

    // directed stimulus of cmac_directed_sequence
    typedef enum {SPEC_EXAMPLES, ROUNDING, SHIFT_SWEEP, LONG_PACKETS, RESET_CORNERS, LEN_ERR_W1C} directed_e;

    // directed AXI4-Lite stimulus of csr_corner_sequence
    typedef enum {CSR_BACK_TO_BACK, CSR_HELD_WRITE, CSR_HELD_AW, CSR_HELD_READ, CSR_W1C_LEN_ERR} csr_corner_e;

    // LEN_ERR_W1C: the stream sequence triggers this event in the cycle the STATUS write must start
    parameter string W1C_EVENT = "cmac_w1c_now";

    // register map (spec 10.1)
    parameter bit [11:0] ID_ADDR         = 12'h000;
    parameter bit [11:0] HWCFG_ADDR      = 12'h004;
    parameter bit [11:0] CFG_ADDR        = 12'h008;
    parameter bit [11:0] STATUS_ADDR     = 12'h00C;
    parameter bit [11:0] BEAT_CNT_ADDR   = 12'h010;
    parameter bit [11:0] RESULT_CNT_ADDR = 12'h014;
    parameter bit [31:0] ID_VALUE        = 32'h434D_4143;   // "CMAC"

    // timing and sizes (spec 3, 8.2)
    parameter int LATENCY    = 9;       // TLAST accepted -> m_tvalid, with nothing pending
    parameter int FIFO_DEPTH = 16;
    parameter int MAX_LEN    = 65535;   // longest packet without LEN_ERR

endpackage
