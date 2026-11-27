/*
 * cmac_dpi.c - DPI-C wrapper around the CMAC reference model.
 *
 * The SystemVerilog side is in tb/env/cmac_dpi_pkg.sv. Only DPI types that
 * map to plain C types are used (int, shortint, longint, chandle), so this
 * file needs no svdpi.h and compiles with any C compiler.
 *
 * One handle holds one open packet and the result of the last closed packet:
 *
 *   h = cmac_dpi_new();
 *   cmac_dpi_begin(h, mode, rnd, sat_en, shift);
 *   cmac_dpi_beat(h, a0, a1, a2, a3, b0, b1, b2, b3);   // once per beat
 *   cmac_dpi_end(h);
 *   y0 = cmac_dpi_y(h, 0); ... ovf = cmac_dpi_ovf(h); ...
 */
#include <stdlib.h>

#include "cmac_model.h"

/* C linkage even when a simulator compiles this file as C++ (Verilator does) */
#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    cmac_pkt_t    pkt;
    cmac_result_t res;
} cmac_dpi_ctx_t;

void *cmac_dpi_new(void)
{
    return calloc(1, sizeof(cmac_dpi_ctx_t));
}

void cmac_dpi_free(void *h)
{
    free(h);
}

void cmac_dpi_begin(void *h, int mode, int rnd, int sat_en, int shift)
{
    cmac_dpi_ctx_t *c = (cmac_dpi_ctx_t *)h;
    const cmac_cfg_t cfg = { mode, rnd, sat_en, shift };
    cmac_pkt_begin(&c->pkt, &cfg);
}

void cmac_dpi_beat(void *h, short a0, short a1, short a2, short a3,
                   short b0, short b1, short b2, short b3)
{
    cmac_dpi_ctx_t *c = (cmac_dpi_ctx_t *)h;
    const cmac_beat_t bt = { { a0, a1, a2, a3 }, { b0, b1, b2, b3 } };
    cmac_pkt_beat(&c->pkt, &bt);
}

void cmac_dpi_end(void *h)
{
    cmac_dpi_ctx_t *c = (cmac_dpi_ctx_t *)h;
    cmac_pkt_end(&c->pkt, &c->res);
}

short     cmac_dpi_y(void *h, int i)       { return ((cmac_dpi_ctx_t *)h)->res.y[i & 3]; }
long long cmac_dpi_w(void *h, int i)       { return ((cmac_dpi_ctx_t *)h)->res.w[i & 3]; }
long long cmac_dpi_yw(void *h, int i)      { return ((cmac_dpi_ctx_t *)h)->res.yw[i & 3]; }
int       cmac_dpi_ovf(void *h)            { return ((cmac_dpi_ctx_t *)h)->res.ovf; }
int       cmac_dpi_len_err(void *h)        { return ((cmac_dpi_ctx_t *)h)->res.len_err; }
int       cmac_dpi_n_beats(void *h)        { return (int)((cmac_dpi_ctx_t *)h)->res.n_beats; }

/* Stateless helper for coverage and directed tests. */
long long cmac_dpi_shift_round(long long w, int shift, int rnd)
{
    return cmac_shift_round(w, shift, rnd);
}

#ifdef __cplusplus
}
#endif
