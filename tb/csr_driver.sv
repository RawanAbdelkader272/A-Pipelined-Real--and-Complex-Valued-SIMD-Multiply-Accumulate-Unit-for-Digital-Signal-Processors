package csr_driver_pkg;
    import csr_seq_item_pkg::*;
    import cmac_shared_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    class csr_driver extends uvm_driver #(csr_seq_item);
        `uvm_component_utils(csr_driver)

        virtual csr_if csr_vif;        // virtual interface
        csr_seq_item   stim_seq_item;  // sequence item

        function new(string name = "csr_driver", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            super.run_phase(phase);
            idle();
            forever begin
                stim_seq_item = csr_seq_item::type_id::create("stim_seq_item");
                seq_item_port.get_next_item(stim_seq_item);

                // one item = one register access (several clock cycles), or two back to back
                if (stim_seq_item.overlap) drive_overlap(stim_seq_item);
                else                       drive_access(stim_seq_item);

                `uvm_info("run_phase", stim_seq_item.convert2string_stimulus(), UVM_HIGH)
                seq_item_port.item_done();
            end
        endtask

        // all VALIDs and READYs low between accesses
        task idle();
            csr_vif.awvalid = 0;  csr_vif.awaddr = 0;  csr_vif.awprot = 0;
            csr_vif.wvalid  = 0;  csr_vif.wdata  = 0;  csr_vif.wstrb  = 0;
            csr_vif.bready  = 0;
            csr_vif.arvalid = 0;  csr_vif.araddr = 0;  csr_vif.arprot = 0;
            csr_vif.rready  = 0;
        endtask

        // One access, driven cycle by cycle at the negedge. AW, W and AR start after their own
        // delays and are independent, as AXI allows. Every READY and VALID of the DUT is a
        // flip-flop, so the value seen at the negedge is the one the next rising edge samples:
        // the driver knows at the negedge whether a handshake happens at the next edge.
        task drive_access(csr_seq_item t);
            bit          do_wr   = (t.op != CSR_READ);
            bit          do_rd   = (t.op != CSR_WRITE);
            bit          aw_done = !do_wr, w_done = !do_wr, b_done = !do_wr;
            bit          ar_done = !do_rd, r_done = !do_rd;
            int unsigned aw_wait = t.aw_delay, w_wait = t.w_delay, ar_wait = t.ar_delay;
            int unsigned b_wait  = t.b_delay,  r_wait = t.r_delay;
            int unsigned guard   = 0;
            bit          aw_hs, w_hs, b_hs, ar_hs, r_hs;

            t.aborted = 0;
            csr_vif.reset_seen = 0;
            while (!(b_done && r_done)) begin
                // pins of this cycle
                csr_vif.awvalid = !aw_done && (aw_wait == 0);
                csr_vif.awaddr  = t.addr;
                csr_vif.wvalid  = !w_done && (w_wait == 0);
                csr_vif.wdata   = t.data;
                csr_vif.wstrb   = t.strb;
                csr_vif.bready  = aw_done && w_done && !b_done && (b_wait == 0);
                csr_vif.arvalid = !ar_done && (ar_wait == 0);
                csr_vif.araddr  = (t.op == CSR_WRITE_READ) ? t.raddr : t.addr;
                csr_vif.rready  = ar_done && !r_done && (r_wait == 0);

                // handshakes at the next rising edge
                aw_hs = csr_vif.awvalid && (csr_vif.awready === 1'b1);
                w_hs  = csr_vif.wvalid  && (csr_vif.wready  === 1'b1);
                b_hs  = csr_vif.bready  && (csr_vif.bvalid  === 1'b1);
                ar_hs = csr_vif.arvalid && (csr_vif.arready === 1'b1);
                r_hs  = csr_vif.rready  && (csr_vif.rvalid  === 1'b1);
                if (b_hs) t.wr_resp = csr_vif.bresp;
                if (r_hs) begin
                    t.read_data = csr_vif.rdata;
                    t.rd_resp   = csr_vif.rresp;
                end

                @(negedge csr_vif.clk);

                // a reset at that edge: the DUT forgot this access
                if (csr_vif.reset_seen) begin
                    t.aborted = 1;
                    t.wr_resp = 2'b10;
                    t.rd_resp = 2'b10;
                    break;
                end

                // next cycle
                if (aw_hs) aw_done = 1; else if (aw_wait != 0) aw_wait--;
                if (w_hs)  w_done  = 1; else if (w_wait  != 0) w_wait--;
                if (ar_hs) ar_done = 1; else if (ar_wait != 0) ar_wait--;
                if (b_hs)  b_done  = 1; else if (aw_done && w_done && b_wait != 0) b_wait--;
                if (r_hs)  r_done  = 1; else if (ar_done && r_wait != 0) r_wait--;

                if (++guard > 1000) begin
                    `uvm_error("run_phase", $sformatf("no response after 1000 cycles: %s", t.convert2string_stimulus()))
                    t.aborted = 1;
                    break;
                end
            end
            idle();
        endtask

        // Two writes (CSR_WRITE) or two reads (CSR_READ) back to back. The second request goes on
        // the bus in the cycle after the first one is taken, while the first response still waits
        // (BREADY / RREADY low for b_delay / r_delay cycles). The DUT takes one write and one read
        // at a time, so its AWREADY/WREADY or ARREADY is low for at least one cycle and the second
        // request has to wait with VALID high and a stable payload (IF-03: p_aw_hold, p_w_hold,
        // p_ar_hold; p_one_outstanding). The second response is taken at once.
        task drive_overlap(csr_seq_item t);
            bit          do_wr  = (t.op == CSR_WRITE);
            int unsigned n_req  = 0;   // requests taken: 0, 1 or 2
            int unsigned n_rsp  = 0;   // responses taken: 0, 1 or 2
            bit          aw_done = 0, w_done = 0;   // channels of the write being offered
            int unsigned rsp_wait = do_wr ? t.b_delay : t.r_delay;   // the first response waits this long
            int unsigned guard  = 0;
            bit          aw_hs, w_hs, b_hs, ar_hs, r_hs;

            t.aborted = 0;
            csr_vif.reset_seen = 0;
            while (n_rsp < 2) begin
                // pins of this cycle
                csr_vif.awvalid = do_wr && (n_req < 2) && !aw_done;
                csr_vif.awaddr  = (n_req == 0) ? t.addr : t.addr2;
                csr_vif.wvalid  = do_wr && (n_req < 2) && !w_done;
                csr_vif.wdata   = (n_req == 0) ? t.data : t.data2;
                csr_vif.wstrb   = t.strb;
                csr_vif.arvalid = !do_wr && (n_req < 2);
                csr_vif.araddr  = (n_req == 0) ? t.addr : t.addr2;
                csr_vif.bready  = do_wr  && (n_rsp < n_req) && (n_rsp > 0 || rsp_wait == 0);
                csr_vif.rready  = !do_wr && (n_rsp < n_req) && (n_rsp > 0 || rsp_wait == 0);

                // handshakes at the next rising edge
                aw_hs = csr_vif.awvalid && (csr_vif.awready === 1'b1);
                w_hs  = csr_vif.wvalid  && (csr_vif.wready  === 1'b1);
                b_hs  = csr_vif.bready  && (csr_vif.bvalid  === 1'b1);
                ar_hs = csr_vif.arvalid && (csr_vif.arready === 1'b1);
                r_hs  = csr_vif.rready  && (csr_vif.rvalid  === 1'b1);
                if (b_hs) begin
                    if (n_rsp == 0) t.wr_resp  = csr_vif.bresp;
                    else            t.wr_resp2 = csr_vif.bresp;
                end
                if (r_hs) begin
                    if (n_rsp == 0) begin t.read_data  = csr_vif.rdata;  t.rd_resp  = csr_vif.rresp;  end
                    else            begin t.read_data2 = csr_vif.rdata;  t.rd_resp2 = csr_vif.rresp;  end
                end

                @(negedge csr_vif.clk);

                // a reset at that edge: the DUT forgot both accesses
                if (csr_vif.reset_seen) begin
                    t.aborted  = 1;
                    t.wr_resp  = 2'b10;  t.wr_resp2 = 2'b10;
                    t.rd_resp  = 2'b10;  t.rd_resp2 = 2'b10;
                    break;
                end

                // next cycle
                if (aw_hs) aw_done = 1;
                if (w_hs)  w_done  = 1;
                if (aw_done && w_done) begin
                    n_req++;
                    aw_done = 0;
                    w_done  = 0;
                end
                if (ar_hs) n_req++;
                if (b_hs || r_hs) n_rsp++;
                else if (n_rsp == 0 && n_req > 0 && rsp_wait != 0) rsp_wait--;

                if (++guard > 1000) begin
                    `uvm_error("run_phase", $sformatf("no response after 1000 cycles: %s", t.convert2string_stimulus()))
                    t.aborted = 1;
                    break;
                end
            end
            idle();
        endtask
    endclass
endpackage
