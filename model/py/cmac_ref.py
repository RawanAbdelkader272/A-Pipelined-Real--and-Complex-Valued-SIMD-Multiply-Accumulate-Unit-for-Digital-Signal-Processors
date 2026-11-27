"""cmac_ref.py - Python reference for CMAC, written straight from docs/spec.md.

Python integers never overflow, so this file is the ground truth for the C
model's 64-bit arithmetic (vplan section 4). It is deliberately written in a
different style from the C model: the C model shifts bits, this file uses the
textbook definitions of q, r and h.

Two models live here:

* ``ref_packet``  - the *mathematical* definition (spec 6.2 to 6.4).
                    No lanes, no widths, no shift clamp.
* ``lane_packet`` - the *hardware* decomposition (spec 12.3, 12.4, 12.7):
                    per-lane pre-adder, multiplier and 48-bit accumulator,
                    then the combine stage. It checks every intermediate
                    width, so the micro-architecture can be validated before
                    any RTL exists.
"""

from dataclasses import dataclass, field
from typing import List, Sequence

REAL4, DOT4, CPLX, CPLX_CONJ = 0, 1, 2, 3
TRUNC, HALF_UP, HALF_EVEN, HALF_AWAY = 0, 1, 2, 3
MODE_NAMES = ["REAL4", "DOT4", "CPLX", "CPLX_CONJ"]
RND_NAMES = ["TRUNC", "HALF_UP", "HALF_EVEN", "HALF_AWAY"]

ARCH_4M, ARCH_3M = 0, 1

MAX_LEN = 2 ** (48 - 32) - 1          # 65 535, spec Appendix B
Q15_MIN, Q15_MAX = -(2 ** 15), 2 ** 15 - 1

FIELDS_USED = {REAL4: 4, DOT4: 1, CPLX: 2, CPLX_CONJ: 2}


@dataclass
class Cfg:
    mode: int = REAL4
    rnd: int = TRUNC
    sat_en: int = 1
    shift: int = 15


@dataclass
class Beat:
    """One input beat: a = (A0..A3), b = (B0..B3), each a signed 16-bit int."""
    a: Sequence[int]
    b: Sequence[int]


@dataclass
class Result:
    y: List[int] = field(default_factory=lambda: [0, 0, 0, 0])
    ovf: int = 0                         # bit i = OVFi
    len_err: int = 0
    w: List[int] = field(default_factory=lambda: [0, 0, 0, 0])
    yw: List[int] = field(default_factory=lambda: [0, 0, 0, 0])


# --------------------------------------------------------------------------
# Spec 6.3: shift and rounding, from the definitions
# --------------------------------------------------------------------------
def shift_round(w: int, s: int, rnd: int) -> int:
    if s == 0:
        return w
    q = w // (2 ** s)                   # Python // is floor division
    r = w - q * 2 ** s                  # 0 <= r < 2^s
    h = 2 ** (s - 1)
    assert 0 <= r < 2 ** s
    if rnd == TRUNC:
        return q
    if rnd == HALF_UP:
        return q + (1 if r >= h else 0)
    if rnd == HALF_EVEN:
        return q + (1 if r > h else 0) + (1 if (r == h and q % 2 == 1) else 0)
    if rnd == HALF_AWAY:
        return q + (1 if r > h else 0) + (1 if (r == h and w >= 0) else 0)
    raise ValueError(rnd)


# --------------------------------------------------------------------------
# Spec 6.4: saturation and wrap
# --------------------------------------------------------------------------
def saturate(y: int, sat_en: int):
    """Returns (Y, ovf)."""
    ovf = 1 if (y < Q15_MIN or y > Q15_MAX) else 0
    if sat_en:
        return min(max(y, Q15_MIN), Q15_MAX), ovf
    low = y % 2 ** 16                   # low 16 bits, as an unsigned number
    return (low - 2 ** 16 if low >= 2 ** 15 else low), ovf


# --------------------------------------------------------------------------
# Spec 6.2: exact wide results
# --------------------------------------------------------------------------
def wide_results(mode: int, beats: Sequence[Beat]) -> List[int]:
    w = [0, 0, 0, 0]
    for bt in beats:
        a, b = bt.a, bt.b
        ar, ai, br, bi = a[0], a[1], b[0], b[1]
        if mode == REAL4:
            for i in range(4):
                w[i] += a[i] * b[i]
        elif mode == DOT4:
            w[0] += sum(a[i] * b[i] for i in range(4))
        elif mode == CPLX:
            w[0] += ar * br - ai * bi
            w[1] += ar * bi + ai * br
        elif mode == CPLX_CONJ:
            w[0] += ar * br + ai * bi
            w[1] += ai * br - ar * bi
        else:
            raise ValueError(mode)
    return w


def finish(cfg: Cfg, w: List[int], n_beats: int) -> Result:
    res = Result()
    res.len_err = 1 if n_beats > MAX_LEN else 0
    for i in range(FIELDS_USED[cfg.mode]):
        y = shift_round(w[i], cfg.shift, cfg.rnd)
        res.w[i] = w[i]
        res.yw[i] = y
        res.y[i], ovf = saturate(y, cfg.sat_en)
        res.ovf |= ovf << i
    return res


def ref_packet(cfg: Cfg, beats: Sequence[Beat]) -> Result:
    """The mathematical definition of one packet's result."""
    return finish(cfg, wide_results(cfg.mode, beats), len(beats))


# --------------------------------------------------------------------------
# Hardware decomposition (spec 12.3, 12.4, 12.7)
# --------------------------------------------------------------------------
def _fits(v: int, bits: int) -> bool:
    return -(2 ** (bits - 1)) <= v <= 2 ** (bits - 1) - 1


def _wrap(v: int, bits: int) -> int:
    v %= 2 ** bits
    return v - 2 ** bits if v >= 2 ** (bits - 1) else v


def lane_operands(arch: int, mode: int, a, b):
    """Per-lane (D, A, subtract, B) for one beat, or None for an idle lane.

    The lane computes (D - A) * B if subtract else (D + A) * B.
    """
    cplx = mode in (CPLX, CPLX_CONJ)
    conj = mode == CPLX_CONJ
    if not cplx:                                   # REAL4 and DOT4
        return [(a[i], 0, False, b[i]) for i in range(4)]
    ar, ai, br, bi = a[0], a[1], b[0], b[1]
    if arch == ARCH_4M:
        return [(ar, 0, False, br),                # L0 = ar*br
                (ai, 0, False, bi),                # L1 = ai*bi
                (ai, 0, False, br),                # L2 = ai*br
                (ar, 0, False, bi)]                # L3 = ar*bi
    return [(ar, ai, False, br),                   # L0 = br*(ar+ai)
            (bi, br, not conj, ar),                # L1 = ar*(bi-br) / ar*(bi+br)
            (br, bi, conj, ai),                    # L2 = ai*(br+bi) / ai*(br-bi)
            None]                                  # L3 idle (IM-04)


def combine(arch: int, mode: int, L: List[int]) -> List[int]:
    """Spec 12.4: lane accumulators -> wide results (50 bits)."""
    if mode == REAL4:
        return list(L)
    if mode == DOT4:
        return [L[0] + L[1] + L[2] + L[3], 0, 0, 0]
    if arch == ARCH_4M:
        if mode == CPLX:
            return [L[0] - L[1], L[2] + L[3], 0, 0]
        return [L[0] + L[1], L[2] - L[3], 0, 0]
    if mode == CPLX:
        return [L[0] - L[2], L[0] + L[1], 0, 0]
    return [L[0] - L[2], L[0] - L[1], 0, 0]


def lane_accumulators(arch: int, cfg: Cfg, beats: Sequence[Beat], check_widths=True) -> List[int]:
    """Final 48-bit lane accumulator values L0..L3 for one packet."""
    L = [0, 0, 0, 0]
    for k, bt in enumerate(beats):
        ops = lane_operands(arch, cfg.mode, bt.a, bt.b)
        for i, op in enumerate(ops):
            if op is None:
                continue                           # idle lane keeps its value
            d, a_in, sub, b_in = op
            pre = d - a_in if sub else d + a_in
            prod = pre * b_in
            if check_widths:
                assert _fits(pre, 17), f"pre-adder overflow lane {i}: {pre}"
                assert _fits(prod, 33), f"product overflow lane {i}: {prod}"
                if arch == ARCH_4M:
                    assert _fits(prod, 32), f"4M product needs >32 bits: {prod}"
            # 48-bit accumulator, loaded on the first beat (spec 12.2)
            L[i] = _wrap(prod if k == 0 else L[i] + prod, 48)
    return L


def lane_packet(arch: int, cfg: Cfg, beats: Sequence[Beat], check_widths=True) -> Result:
    """Model of the hardware datapath. Asserts every width in spec 12.7."""
    L = lane_accumulators(arch, cfg, beats, check_widths)
    w = combine(arch, cfg.mode, L)
    if check_widths:
        for v in w:
            assert _fits(v, 50), f"combine overflow: {v}"
    return finish(cfg, w, len(beats))
