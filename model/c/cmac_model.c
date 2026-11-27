/*
 * cmac_model.c - Untimed, packet-level reference model of CMAC.
 * See cmac_model.h and docs/spec.md sections 6.2 to 6.4.
 *
 * Coding rules that keep the model free of undefined behaviour:
 *   - Products are formed in int64_t (a 16 x 16 product needs 31 bits plus
 *     sign, and a DOT4 sum of four needs 33).
 *   - Accumulators are uint64_t, because unsigned overflow wraps by
 *     definition. Signed overflow would be undefined behaviour, and it can
 *     happen for LEN_ERR packets (more than 65 535 beats).
 *   - Right shifts are never applied to negative signed numbers (that is
 *     implementation-defined in C). Floor division is built from shifts of
 *     non-negative numbers instead.
 */
#include "cmac_model.h"

#include <string.h>

/* floor(w / 2^s) for 0 <= s <= 63, with no implementation-defined shifts. */
static int64_t floor_shift(int64_t w, int s)
{
    if (w >= 0)
        return w >> s;
    /* w < 0:  floor(w / 2^s) = ~(~w >> s), and ~w = -w - 1 >= 0. */
    return ~((~w) >> s);
}

int cmac_fields_used(int mode)
{
    switch (mode & 3) {
    case CMAC_MODE_REAL4: return 4;
    case CMAC_MODE_DOT4:  return 1;
    default:              return 2; /* CPLX and CPLX_CONJ */
    }
}

int64_t cmac_shift_round(int64_t w, int shift, int rnd)
{
    int s = shift & 63;
    if (s > CMAC_SHIFT_CLAMP)
        s = CMAC_SHIFT_CLAMP; /* spec 6.3 implementation note */
    if (s == 0)
        return w;             /* no rounding */

    const int64_t  q    = floor_shift(w, s);
    const uint64_t mask = (1ULL << s) - 1ULL;
    const uint64_t r    = (uint64_t)w & mask;   /* w mod 2^s, 0 <= r < 2^s */
    const uint64_t h    = 1ULL << (s - 1);      /* the "half" value         */
    int inc;

    switch (rnd & 3) {
    case CMAC_RND_TRUNC:     inc = 0;                                        break;
    case CMAC_RND_HALF_UP:   inc = (r >= h);                                 break;
    case CMAC_RND_HALF_EVEN: inc = (r > h) || (r == h && (q & 1));           break;
    default: /* HALF_AWAY */ inc = (r > h) || (r == h && w >= 0);            break;
    }
    return q + inc;
}

int16_t cmac_saturate(int64_t y, int sat_en, int *ovf)
{
    const int over = (y > 32767) || (y < -32768);
    if (ovf)
        *ovf = over;
    if (sat_en) {
        if (y > 32767)  return 32767;
        if (y < -32768) return -32768;
        return (int16_t)y;
    }
    /* Wrap: keep the low 16 bits and read them as a signed value. */
    int32_t v = (int32_t)((uint64_t)y & 0xFFFFu);
    if (v >= 0x8000)
        v -= 0x10000;
    return (int16_t)v;
}

void cmac_pkt_begin(cmac_pkt_t *p, const cmac_cfg_t *cfg)
{
    memset(p, 0, sizeof(*p));
    p->cfg.mode   = cfg->mode & 3;
    p->cfg.rnd    = cfg->rnd & 3;
    p->cfg.sat_en = cfg->sat_en & 1;
    p->cfg.shift  = cfg->shift & 63;
}

/* Add a signed contribution to a wrapping accumulator. */
static void acc_add(uint64_t *acc, int64_t v)
{
    *acc += (uint64_t)v;
}

void cmac_pkt_beat(cmac_pkt_t *p, const cmac_beat_t *bt)
{
    /* Spec 6.2: the exact contribution of one beat to w0..w3. */
    const int64_t a0 = bt->a[0], a1 = bt->a[1], a2 = bt->a[2], a3 = bt->a[3];
    const int64_t b0 = bt->b[0], b1 = bt->b[1], b2 = bt->b[2], b3 = bt->b[3];
    /* Complex names, used by CPLX and CPLX_CONJ (spec 5.1) */
    const int64_t ar = a0, ai = a1, br = b0, bi = b1;

    switch (p->cfg.mode) {
    case CMAC_MODE_REAL4:
        acc_add(&p->acc[0], a0 * b0);
        acc_add(&p->acc[1], a1 * b1);
        acc_add(&p->acc[2], a2 * b2);
        acc_add(&p->acc[3], a3 * b3);
        break;
    case CMAC_MODE_DOT4:
        acc_add(&p->acc[0], a0 * b0 + a1 * b1 + a2 * b2 + a3 * b3);
        break;
    case CMAC_MODE_CPLX:      /* a * b */
        acc_add(&p->acc[0], ar * br - ai * bi);
        acc_add(&p->acc[1], ar * bi + ai * br);
        break;
    default:                  /* CMAC_MODE_CPLX_CONJ: a * conj(b) */
        acc_add(&p->acc[0], ar * br + ai * bi);
        acc_add(&p->acc[1], ai * br - ar * bi);
        break;
    }
    if (p->n_beats != UINT32_MAX)
        p->n_beats++;
}

void cmac_pkt_end(const cmac_pkt_t *p, cmac_result_t *res)
{
    const int used = cmac_fields_used(p->cfg.mode);

    memset(res, 0, sizeof(*res));
    res->n_beats = p->n_beats;
    res->len_err = (p->n_beats > CMAC_MAX_LEN);

    for (int i = 0; i < used; i++) {
        int ovf = 0;
        /* Conversion of a wrapped uint64 back to int64 is exact for every
         * in-spec packet (|w| < 2^48) and modular (gcc) otherwise. */
        const int64_t w = (int64_t)p->acc[i];
        const int64_t y = cmac_shift_round(w, p->cfg.shift, p->cfg.rnd);
        res->w[i]  = w;
        res->yw[i] = y;
        res->y[i]  = cmac_saturate(y, p->cfg.sat_en, &ovf);
        res->ovf  |= (uint8_t)(ovf << i);
    }
    /* Unused fields stay 0 with OVF 0 (FMT-02). */
}

void cmac_model_packet(const cmac_cfg_t *cfg, const cmac_beat_t *beats,
                       uint32_t n_beats, cmac_result_t *res)
{
    cmac_pkt_t p;
    cmac_pkt_begin(&p, cfg);
    for (uint32_t k = 0; k < n_beats; k++)
        cmac_pkt_beat(&p, &beats[k]);
    cmac_pkt_end(&p, res);
}
