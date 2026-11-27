// ============================================================================
// cmac_reg_block.sv - UVM register model (RAL) of CMAC (spec section 10)
//
// Modelling decisions
//   * HWCFG reset values and the CFG.MODE[1] access policy depend on the
//     build. Call cmac_reg_block::set_build() before build().
//   * CFG.MODE is modelled as two 1-bit fields, because in CPLX_ONLY builds
//     bit 1 is read-only 1 while bit 0 stays read-write (RG-10).
//   * Fields that hardware changes on its own (STATUS flags and BUSY, both
//     counters) are volatile with compare = UVM_NO_CHECK. The scoreboard
//     checks them exactly, cycle by cycle, from the pins.
//   * Reserved bits are not modelled. Their mirror value is 0, so every
//     checked read also checks that reserved bits read as 0 (RG-02).
// ============================================================================
package cmac_reg_block_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // --------------------------------------------------------------------------
  class cmac_reg_id extends uvm_reg;
    `uvm_object_utils(cmac_reg_id)
    uvm_reg_field value;

    function new(string name = "cmac_reg_id");
      super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
      value = uvm_reg_field::type_id::create("value");
      value.configure(this, 32, 0, "RO", 0, 32'h434D_4143, 1, 0, 0);
    endfunction
  endclass : cmac_reg_id

  // --------------------------------------------------------------------------
  class cmac_reg_hwcfg extends uvm_reg;
    `uvm_object_utils(cmac_reg_hwcfg)
    uvm_reg_field version, mult_arch, cplx_only, n_lanes, latency, fifo_depth;
    int unsigned  b_mult_arch, b_cplx_only, b_latency = 9, b_fifo_depth = 16;

    function new(string name = "cmac_reg_hwcfg");
      super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
      int unsigned lanes = (b_cplx_only != 0 && b_mult_arch != 0) ? 3 : 4;
      version    = uvm_reg_field::type_id::create("version");
      mult_arch  = uvm_reg_field::type_id::create("mult_arch");
      cplx_only  = uvm_reg_field::type_id::create("cplx_only");
      n_lanes    = uvm_reg_field::type_id::create("n_lanes");
      latency    = uvm_reg_field::type_id::create("latency");
      fifo_depth = uvm_reg_field::type_id::create("fifo_depth");
      version.configure   (this, 8,  0, "RO", 0, 8'h10,        1, 0, 0);
      mult_arch.configure (this, 1,  8, "RO", 0, b_mult_arch,  1, 0, 0);
      cplx_only.configure (this, 1,  9, "RO", 0, b_cplx_only,  1, 0, 0);
      n_lanes.configure   (this, 4, 12, "RO", 0, lanes,        1, 0, 0);
      latency.configure   (this, 8, 16, "RO", 0, b_latency,    1, 0, 0);
      fifo_depth.configure(this, 8, 24, "RO", 0, b_fifo_depth, 1, 0, 0);
    endfunction
  endclass : cmac_reg_hwcfg

  // --------------------------------------------------------------------------
  class cmac_reg_cfg extends uvm_reg;
    `uvm_object_utils(cmac_reg_cfg)
    rand uvm_reg_field mode_lo, mode_hi, rnd, sat_en, shift;
    int unsigned       b_cplx_only;

    function new(string name = "cmac_reg_cfg");
      super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
      mode_lo = uvm_reg_field::type_id::create("mode_lo");
      mode_hi = uvm_reg_field::type_id::create("mode_hi");
      rnd     = uvm_reg_field::type_id::create("rnd");
      sat_en  = uvm_reg_field::type_id::create("sat_en");
      shift   = uvm_reg_field::type_id::create("shift");
      mode_lo.configure(this, 1, 0, "RW", 0, 0, 1, 1, 0);
      if (b_cplx_only != 0) mode_hi.configure(this, 1, 1, "RO", 0, 1, 1, 0, 0);   // RG-10
      else                  mode_hi.configure(this, 1, 1, "RW", 0, 0, 1, 1, 0);
      rnd.configure   (this, 2, 2, "RW", 0, 0,  1, 1, 0);
      sat_en.configure(this, 1, 4, "RW", 0, 1,  1, 1, 0);
      shift.configure (this, 6, 8, "RW", 0, 15, 1, 1, 0);
    endfunction
  endclass : cmac_reg_cfg

  // --------------------------------------------------------------------------
  class cmac_reg_status extends uvm_reg;
    `uvm_object_utils(cmac_reg_status)
    uvm_reg_field ovf, len_err, busy;

    function new(string name = "cmac_reg_status");
      super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
      ovf     = uvm_reg_field::type_id::create("ovf");
      len_err = uvm_reg_field::type_id::create("len_err");
      busy    = uvm_reg_field::type_id::create("busy");
      ovf.configure    (this, 1, 0, "W1C", 1, 0, 1, 0, 0);
      len_err.configure(this, 1, 1, "W1C", 1, 0, 1, 0, 0);
      busy.configure   (this, 1, 8, "RO",  1, 0, 1, 0, 0);
      ovf.set_compare(UVM_NO_CHECK);
      len_err.set_compare(UVM_NO_CHECK);
      busy.set_compare(UVM_NO_CHECK);
    endfunction
  endclass : cmac_reg_status

  // --------------------------------------------------------------------------
  class cmac_reg_counter extends uvm_reg;
    `uvm_object_utils(cmac_reg_counter)
    uvm_reg_field value;

    function new(string name = "cmac_reg_counter");
      super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
      value = uvm_reg_field::type_id::create("value");
      value.configure(this, 32, 0, "RO", 1, 0, 1, 0, 0);
      value.set_compare(UVM_NO_CHECK);
    endfunction
  endclass : cmac_reg_counter

  // --------------------------------------------------------------------------
  class cmac_reg_block extends uvm_reg_block;
    `uvm_object_utils(cmac_reg_block)

    rand cmac_reg_id      id;
    rand cmac_reg_hwcfg   hwcfg;
    rand cmac_reg_cfg     cfg;
    rand cmac_reg_status  status;
    rand cmac_reg_counter beat_cnt;
    rand cmac_reg_counter result_cnt;

    int unsigned b_mult_arch, b_cplx_only;

    function new(string name = "cmac_reg_block");
      super.new(name, UVM_NO_COVERAGE);
    endfunction

    function void set_build(int unsigned mult_arch, int unsigned cplx_only);
      b_mult_arch = mult_arch;
      b_cplx_only = cplx_only;
    endfunction

    virtual function void build();
      default_map = create_map("default_map", 'h0, 4, UVM_LITTLE_ENDIAN, 1);

      id = cmac_reg_id::type_id::create("id");
      id.configure(this, null, "");
      id.build();
      default_map.add_reg(id, 'h000, "RO");

      hwcfg = cmac_reg_hwcfg::type_id::create("hwcfg");
      hwcfg.b_mult_arch = b_mult_arch;
      hwcfg.b_cplx_only = b_cplx_only;
      hwcfg.configure(this, null, "");
      hwcfg.build();
      default_map.add_reg(hwcfg, 'h004, "RO");

      cfg = cmac_reg_cfg::type_id::create("cfg");
      cfg.b_cplx_only = b_cplx_only;
      cfg.configure(this, null, "");
      cfg.build();
      default_map.add_reg(cfg, 'h008, "RW");

      status = cmac_reg_status::type_id::create("status");
      status.configure(this, null, "");
      status.build();
      default_map.add_reg(status, 'h00C, "RW");

      beat_cnt = cmac_reg_counter::type_id::create("beat_cnt");
      beat_cnt.configure(this, null, "");
      beat_cnt.build();
      default_map.add_reg(beat_cnt, 'h010, "RO");

      result_cnt = cmac_reg_counter::type_id::create("result_cnt");
      result_cnt.configure(this, null, "");
      result_cnt.build();
      default_map.add_reg(result_cnt, 'h014, "RO");

      lock_model();
    endfunction

  endclass : cmac_reg_block

endpackage
