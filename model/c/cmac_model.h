/*
 * cmac_model.h - Untimed, packet-level reference model of CMAC.
 *
 * The model implements docs/spec.md sections 6.2 to 6.4 directly from the
 * mathematics. It knows nothing about lanes, pipelines or 4M/3M, so it cannot
 * copy a mistake from the hardware decomposition (spec section 12).
 *
 * Two ways to use it:
 *   1. Streaming:  cmac_pkt_begin() -> cmac_pkt_beat() x N -> cmac_pkt_end()
 *      (used by the UVM predictor through DPI-C, one call per observed beat)
 *   2. One shot:   cmac_model_packet() on an array of beats
 *      (used by the Python tests through ctypes)
 *
 * All arithmetic is exact for packets of up to CMAC_MAX_LEN beats. Longer
 * packets only get LEN_ERR right; their data fields are unspecified (ER-02)
 * and the model merely avoids undefined behaviour for them.
 */
#ifndef CMAC_MODEL_H
#define CMAC_MODEL_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* CFG.MODE encoding (spec 6.1) */
enum { CMAC_MODE_REAL4 = 0, CMAC_MODE_DOT4 = 1, CMAC_MODE_CPLX = 2, CMAC_MODE_CPLX_CONJ = 3 };

/* CFG.RND encoding (spec 6.3) */
enum { CMAC_RND_TRUNC = 0, CMAC_RND_HALF_UP = 1, CMAC_RND_HALF_EVEN = 2, CMAC_RND_HALF_AWAY = 3 };

#define CMAC_MAX_LEN     65535u  /* 2^(48-32) - 1, spec Appendix B           */
#define CMAC_SHIFT_CLAMP 51      /* every SHIFT >= 51 behaves like 51 (6.3)  */

/* Configuration snapshot of one packet (the CFG register fields). */
typedef struct {
    int mode;    /* 0..3 */
    int rnd;     /* 0..3 */
    int sat_en;  /* 0 or 1 */
    int shift;   /* 0..63 */
} cmac_cfg_t;

/* Result of one packet. */
typedef struct {
    int16_t  y[4];      /* output fields Y0..Y3 (m_axis_tdata)            */
    uint8_t  ovf;       /* OVF3..OVF0 (m_axis_tuser[3:0])                 */
    uint8_t  len_err;   /* LEN_ERR    (m_axis_tuser[4])                   */
    int64_t  w[4];      /* exact wide results, for coverage only          */
    int64_t  yw[4];     /* rounded value before saturation, for coverage  */
    uint32_t n_beats;   /* packet length                                  */
} cmac_result_t;

/* Accumulation state of one open packet. */
typedef struct {
    cmac_cfg_t cfg;
    uint64_t   acc[4];   /* wrapping two's-complement sums (no UB in C)    */
    uint32_t   n_beats;  /* saturates at UINT32_MAX                        */
} cmac_pkt_t;

/* One input beat: the eight 16-bit fields of s_axis_tdata (spec 5.1). */
typedef struct {
    int16_t a[4];
    int16_t b[4];
} cmac_beat_t;

/* ---- Streaming API ---- */
void cmac_pkt_begin(cmac_pkt_t *p, const cmac_cfg_t *cfg);
void cmac_pkt_beat (cmac_pkt_t *p, const cmac_beat_t *beat);
void cmac_pkt_end  (const cmac_pkt_t *p, cmac_result_t *res);

/* ---- One-shot API ---- */
void cmac_model_packet(const cmac_cfg_t *cfg, const cmac_beat_t *beats,
                       uint32_t n_beats, cmac_result_t *res);

/* ---- Building blocks, exported so they can be tested on their own ---- */

/* Shift and round one wide value w (spec 6.3). Returns y. */
int64_t cmac_shift_round(int64_t w, int shift, int rnd);

/* Saturate or wrap y to 16 bits (spec 6.4). Sets *ovf to 1 on overflow. */
int16_t cmac_saturate(int64_t y, int sat_en, int *ovf);

/* Number of output fields a mode uses (4, 1, 2, 2). */
int cmac_fields_used(int mode);

#ifdef __cplusplus
}
#endif

#endif /* CMAC_MODEL_H */
