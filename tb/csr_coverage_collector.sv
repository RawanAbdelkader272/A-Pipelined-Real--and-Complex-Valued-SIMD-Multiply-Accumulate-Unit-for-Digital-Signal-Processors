package csr_coverage_collector_pkg;
    import csr_seq_item_pkg::*;
    import cmac_shared_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    // AXI4-Lite pins, one item per clock cycle. Accesses are rebuilt from the
    // handshakes and sampled when their response is taken (vplan cg_reg).
    class csr_coverage_collector extends uvm_component;
        `uvm_component_utils(csr_coverage_collector)

        uvm_analysis_export   #(csr_seq_item) cov_export;
        uvm_tlm_analysis_fifo #(csr_seq_item) cov_fifo;

        csr_seq_item item_cov;

        //---------------- access tracking (one item = one clock cycle) ----------------//
        longint unsigned cycle;
        // write in progress
        bit              aw_seen, w_seen, b_started, wr_overlap;
        longint unsigned aw_cyc, w_cyc;
        bit [11:0]       w_addr;
        bit [31:0]       w_data;
        bit [3:0]        w_strb;
        int unsigned     b_wait;
        // read in progress
        bit              rd_active, r_started, rd_overlap;
        bit [11:0]       r_addr;
        int unsigned     r_wait;

        // values of the access that just completed
        int unsigned addr_cls;    // 0..5 = ID .. RESULT_CNT, 6 = unmapped
        bit          is_write;
        int unsigned strb_cls;    // 0 all bytes, 1 none, 2 one byte, 3 other partial
        int unsigned order;       // 0 AW first, 1 W first, 2 same cycle
        bit          slverr;
        int unsigned resp_wait;   // cycles BVALID/RVALID waited for the master's READY
        bit          overlap;     // a read and a write were in progress together
        int unsigned w1c_cls;     // STATUS write: data[1:0] (0 none, 1 OVF, 2 LEN_ERR, 3 both)

        //-------------------------------- covergroup --------------------------------//
        covergroup csr_cg;

            // 1) every register and the unmapped space, read and written
            cp_addr : coverpoint addr_cls {
                bins id         = {0};
                bins hwcfg      = {1};
                bins cfg        = {2};
                bins status     = {3};
                bins beat_cnt   = {4};
                bins result_cnt = {5};
                bins unmapped   = {6};
            }
            cp_dir : coverpoint is_write {
                bins read  = {0};
                bins write = {1};
            }
            cx_addr_dir : cross cp_addr, cp_dir;

            // 2) byte strobes (RG-03)
            cp_wstrb : coverpoint strb_cls iff (is_write) {
                bins all_bytes = {0};
                bins none      = {1};
                bins one_byte  = {2};
                bins partial   = {3};
            }

            // 3) AW and W in either order or together (IF-03)
            cp_aw_w_order : coverpoint order iff (is_write) {
                bins aw_first = {0};
                bins w_first  = {1};
                bins same     = {2};
            }

            // 4) response codes (RG-04, RG-05)
            cp_resp : coverpoint slverr {
                bins okay   = {0};
                bins slverr = {1};
            }

            // 5) how long the response waited for the master (IF-03: held until accepted)
            cp_b_delay : coverpoint resp_wait iff (is_write) {
                bins delay_0    = {0};
                bins delay_1_3  = {[1:3]};
                bins delay_4_up = {[4:$]};
            }
            cp_r_delay : coverpoint resp_wait iff (!is_write) {
                bins delay_0    = {0};
                bins delay_1_3  = {[1:3]};
                bins delay_4_up = {[4:$]};
            }

            // 6) W1C writes to STATUS (RG-02, RG-07)
            cp_w1c : coverpoint w1c_cls iff (is_write && addr_cls == 3) {
                bins write_0     = {0};
                bins clr_ovf     = {1};
                bins clr_len_err = {2};
                bins clr_both    = {3};
            }

            // 7) a read and a write in progress at the same time (IF-04)
            cp_overlap : coverpoint overlap {
                bins overlap = {1};
            }

        endgroup
        //----------------------------------------------------------------------------//

        function new(string name = "csr_coverage_collector", uvm_component parent = null);
            super.new(name, parent);
            csr_cg = new();
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            cov_export = new("cov_export", this);
            cov_fifo   = new("cov_fifo", this);
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            cov_export.connect(cov_fifo.analysis_export);
        endfunction

        task run_phase(uvm_phase phase);
            super.run_phase(phase);
            forever begin
                cov_fifo.get(item_cov);
                track_access(item_cov);
            end
        endtask

        function int unsigned addr_class(bit [11:0] a);
            return (a[11:2] <= RESULT_CNT_ADDR[11:2]) ? a[11:2] : 6;
        endfunction

        function void track_access(csr_seq_item c);
            cycle++;
            if (c.aresetn !== 1'b1) begin
                // reset: an access in progress is lost
                aw_seen = 0;  w_seen = 0;  b_started = 0;  wr_overlap = 0;
                rd_active = 0;  r_started = 0;  rd_overlap = 0;
                return;
            end

            // write channel
            if (c.awvalid && c.awready) begin
                aw_seen = 1;
                aw_cyc  = cycle;
                w_addr  = c.awaddr;
            end
            if (c.wvalid && c.wready) begin
                w_seen = 1;
                w_cyc  = cycle;
                w_data = c.wdata;
                w_strb = c.wstrb;
            end
            if (c.bvalid === 1'b1) begin
                if (!b_started) begin
                    b_started = 1;
                    b_wait    = 0;
                end
                else b_wait++;
            end

            // read channel
            if (c.arvalid && c.arready) begin
                rd_active = 1;
                r_addr    = c.araddr;
            end
            if (rd_active && c.rvalid === 1'b1) begin
                if (!r_started) begin
                    r_started = 1;
                    r_wait    = 0;
                end
                else r_wait++;
            end

            // both in progress
            if ((aw_seen || w_seen) && rd_active) begin
                wr_overlap = 1;
                rd_overlap = 1;
            end

            // a write completes
            if (c.bvalid && c.bready) begin
                addr_cls  = addr_class(w_addr);
                is_write  = 1;
                case (w_strb)
                    4'hF:                   strb_cls = 0;
                    4'h0:                   strb_cls = 1;
                    4'h1, 4'h2, 4'h4, 4'h8: strb_cls = 2;
                    default:                strb_cls = 3;
                endcase
                order     = (aw_cyc < w_cyc) ? 0 : ((w_cyc < aw_cyc) ? 1 : 2);
                slverr    = (c.bresp == 2'b10);
                resp_wait = b_wait;
                overlap   = wr_overlap;
                w1c_cls   = w_strb[0] ? w_data[1:0] : 0;
                csr_cg.sample();
                aw_seen = 0;  w_seen = 0;  b_started = 0;  wr_overlap = 0;
            end

            // a read completes
            if (rd_active && c.rvalid && c.rready) begin
                addr_cls  = addr_class(r_addr);
                is_write  = 0;
                slverr    = (c.rresp == 2'b10);
                resp_wait = r_wait;
                overlap   = rd_overlap;
                csr_cg.sample();
                rd_active = 0;  r_started = 0;  rd_overlap = 0;
            end
        endfunction

    endclass
endpackage
