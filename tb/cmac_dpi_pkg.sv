// ============================================================================
// cmac_dpi_pkg.sv - SystemVerilog side of the DPI-C reference model
// (C side: ../model/c/cmac_dpi.c and ../model/c/cmac_model.c, prebuilt into cmac_model.dll and
//  loaded with vsim -sv_lib; the bring-up bench in bringup/ still compiles them with vlog)
//
// DPI-C type mapping used here (IEEE 1800-2017 Annex H):
//   chandle  <-> void*        int      <-> int
//   shortint <-> short        longint  <-> long long
// Only these plain types are used, so the C side needs no svdpi.h.
// ============================================================================

package cmac_dpi_pkg;

  // One handle = one open packet plus the result of the last closed packet
  import "DPI-C" function chandle  cmac_dpi_new();
  import "DPI-C" function void     cmac_dpi_free   (chandle h);
  import "DPI-C" function void     cmac_dpi_begin  (chandle h, int mode, int rnd, int sat_en, int shift);
  import "DPI-C" function void     cmac_dpi_beat   (chandle h,
                                                    shortint a0, shortint a1, shortint a2, shortint a3,
                                                    shortint b0, shortint b1, shortint b2, shortint b3);
  import "DPI-C" function void     cmac_dpi_end    (chandle h);
  import "DPI-C" function shortint cmac_dpi_y      (chandle h, int i);
  import "DPI-C" function longint  cmac_dpi_w      (chandle h, int i);
  import "DPI-C" function longint  cmac_dpi_yw     (chandle h, int i);
  import "DPI-C" function int      cmac_dpi_ovf    (chandle h);
  import "DPI-C" function int      cmac_dpi_len_err(chandle h);
  import "DPI-C" function int      cmac_dpi_n_beats(chandle h);

  // Stateless helper: spec 6.3 for one value
  import "DPI-C" function longint  cmac_dpi_shift_round(longint w, int shift, int rnd);

  // Feed one 128-bit beat (spec 5.1 field order) into an open packet
  function automatic void cmac_dpi_beat_vec(chandle h, logic [127:0] tdata);
    cmac_dpi_beat(h, tdata[15:0],  tdata[31:16],  tdata[47:32],  tdata[63:48],
                     tdata[79:64], tdata[95:80],  tdata[111:96], tdata[127:112]);
  endfunction

endpackage : cmac_dpi_pkg
