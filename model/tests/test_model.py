"""test_model.py - Phase 1 validation of the CMAC reference model.

Runs with the Python standard library only (Windows or Linux):

    python model/run_model_tests.py          # quick: 20 000 random packets
    python model/run_model_tests.py --full   # sign-off: 1 000 000 random packets

What is checked (vplan section 4, "Phase 1 validation"):

  1. Spec Appendix A examples EX-1..EX-3, against the numbers in the spec.
  2. Shift/round/saturate for every SHIFT (0..63) x RND x SAT_EN on a set of
     hand-picked and random wide values, C model against Python.
  3. Random packets, corner-biased: C model (one-shot and DPI streaming entry
     points) against the Python mathematical reference.
  4. The hardware decomposition (4M and 3M lanes, spec 12) against the
     mathematical reference, including every intermediate width.
  5. MAX_LEN: the worst-case 65 535-beat packet fits the 48-bit accumulator,
     and 65 536 beats do not (the reason MAX_LEN has its value).
"""

import os
import random
import sys
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "py"))

from cmac_ref import (ARCH_3M, ARCH_4M, CPLX, CPLX_CONJ, DOT4, FIELDS_USED,  # noqa: E402
                      HALF_AWAY, HALF_EVEN, HALF_UP, MAX_LEN, MODE_NAMES, REAL4,
                      RND_NAMES, TRUNC, Beat, Cfg, lane_accumulators,
                      lane_packet, ref_packet, saturate, shift_round)
from cmac_cmodel import CModel  # noqa: E402

N_RANDOM = int(os.environ.get("CMAC_N_RANDOM", "20000"))
SEED = int(os.environ.get("CMAC_SEED", "1"))

CORNERS = [-32768, -32767, -1, 0, 1, 32766, 32767]


def s16(v: int) -> int:
    """Read a 16-bit pattern (e.g. 0xC000) as a signed value."""
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


def rand_operand(rng: random.Random) -> int:
    """vplan section 5: uniform 40%, corner set 40%, small (+-16) 20%."""
    p = rng.random()
    if p < 0.4:
        return rng.randint(-32768, 32767)
    if p < 0.8:
        return rng.choice(CORNERS)
    return rng.randint(-16, 16)


def rand_beat(rng: random.Random) -> Beat:
    return Beat([rand_operand(rng) for _ in range(4)], [rand_operand(rng) for _ in range(4)])


def rand_cfg(rng: random.Random) -> Cfg:
    p = rng.random()
    if p < 0.3:
        shift = 15
    elif p < 0.5:
        shift = rng.choice([0, 1, 2, 30, 31, 32, 47, 48, 49, 50, 51, 52, 63])
    else:
        shift = rng.randint(0, 63)
    return Cfg(mode=rng.randint(0, 3), rnd=rng.randint(0, 3), sat_en=rng.randint(0, 1), shift=shift)


def rand_len(rng: random.Random) -> int:
    p = rng.random()
    if p < 0.25:
        return 1
    if p < 0.60:
        return rng.randint(2, 7)
    if p < 0.90:
        return rng.randint(8, 63)
    return rng.randint(64, 512)


class Base(unittest.TestCase):
    cm: CModel = None

    @classmethod
    def setUpClass(cls):
        cls.cm = CModel()

    def assertSameResult(self, got, exp, ctx=""):
        self.assertEqual(got.y, exp.y, f"Y mismatch {ctx}")
        self.assertEqual(got.ovf, exp.ovf, f"OVF mismatch {ctx}")
        self.assertEqual(got.len_err, exp.len_err, f"LEN_ERR mismatch {ctx}")
        self.assertEqual(got.w, exp.w, f"w mismatch {ctx}")


# ---------------------------------------------------------------------------
# 1. Spec Appendix A
# ---------------------------------------------------------------------------
class TestSpecExamples(Base):

    EX1 = [Beat([s16(0x4000), s16(0x2000), 0, 0], [s16(0x4000), s16(0xC000), 0, 0]),
           Beat([s16(0xA000), s16(0x4000), 0, 0], [s16(0x2000), s16(0x2000), 0, 0])]

    def test_ex1_cplx(self):
        for rnd in range(4):
            for sat in range(2):
                cfg = Cfg(CPLX, rnd, sat, 15)
                for res in (ref_packet(cfg, self.EX1), self.cm.packet(cfg, self.EX1),
                            self.cm.packet_dpi(cfg, self.EX1),
                            lane_packet(ARCH_4M, cfg, self.EX1), lane_packet(ARCH_3M, cfg, self.EX1)):
                    self.assertEqual(res.w[:2], [67108864, -201326592])
                    self.assertEqual(res.y, [2048, -6144, 0, 0])      # 0x0800, 0xE800
                    self.assertEqual(res.ovf, 0)
                    self.assertEqual(res.len_err, 0)
        # spec: the 3M lane values quoted in EX-1
        L = lane_accumulators(ARCH_3M, Cfg(CPLX), self.EX1)
        self.assertEqual(L[:3], [335544320, -536870912, 268435456])

    def test_ex2_rounding_ties(self):
        beats = [Beat([1, 3, -1, -3], [16384] * 4)]
        expected = {TRUNC: [0, 1, -1, -2], HALF_UP: [1, 2, 0, -1],
                    HALF_EVEN: [0, 2, 0, -2], HALF_AWAY: [1, 2, -1, -2]}
        for rnd, y in expected.items():
            cfg = Cfg(REAL4, rnd, 1, 15)
            for res in (ref_packet(cfg, beats), self.cm.packet(cfg, beats)):
                self.assertEqual(res.w, [16384, 49152, -16384, -49152])
                self.assertEqual(res.y, y, RND_NAMES[rnd])

    def test_ex3_v0_bug_case(self):
        beats = [Beat([-32768] * 4, [-32768] * 4)]
        for sat, y1 in ((1, 32767), (0, 0)):
            cfg = Cfg(CPLX, TRUNC, sat, 15)
            for res in (ref_packet(cfg, beats), self.cm.packet(cfg, beats),
                        lane_packet(ARCH_4M, cfg, beats), lane_packet(ARCH_3M, cfg, beats)):
                self.assertEqual(res.w[:2], [0, 2 ** 31])
                self.assertEqual(res.yw[:2], [0, 65536])
                self.assertEqual(res.y, [0, y1, 0, 0])
                self.assertEqual(res.ovf, 0b0010)              # TUSER = 5'b00010
        L = lane_accumulators(ARCH_3M, Cfg(CPLX), beats)
        self.assertEqual(L[:3], [2 ** 31, 0, 2 ** 31])


# ---------------------------------------------------------------------------
# 2. Shift, round, saturate
# ---------------------------------------------------------------------------
class TestRounding(Base):

    LIMIT = 2 ** 49  # |w| <= 2^49 for every packet the hardware can produce

    def special_values(self, s):
        vals = {0, 1, -1, 2 ** 48, -(2 ** 48), self.LIMIT, -self.LIMIT,
                self.LIMIT - 1, -self.LIMIT + 1, 32767, -32768}
        unit = 2 ** s
        h = unit // 2
        for k in (-32770, -32769, -32768, -3, -2, -1, 0, 1, 2, 3, 32766, 32767, 32768):
            base = k * unit
            for off in (0, 1, -1, h, h - 1, h + 1, -h):
                vals.add(base + off)
        return [v for v in vals if -self.LIMIT <= v <= self.LIMIT]

    def test_all_shifts_modes(self):
        rng = random.Random(SEED)
        n = 0
        for s in range(64):
            values = self.special_values(s) + [rng.randint(-self.LIMIT, self.LIMIT) for _ in range(200)]
            for w in values:
                for rnd in range(4):
                    y_py = shift_round(w, s, rnd)          # Python: no clamp, true maths
                    y_c = self.cm.shift_round(w, s, rnd)   # C: clamps SHIFT to 51
                    self.assertEqual(y_c, y_py, f"w={w} s={s} rnd={RND_NAMES[rnd]}")
                    for sat in range(2):
                        self.assertEqual(self.cm.saturate(y_c, sat), saturate(y_py, sat),
                                         f"saturate y={y_py} sat={sat}")
                        n += 1
        print(f"\n  rounding: {n} shift/round/saturate cases agree (SHIFT 0..63)")

    def test_clamp_must_not_be_50(self):
        """Spec 6.3 note: clamping SHIFT to 50 would be wrong; 51 is safe."""
        w = -(2 ** 49)
        self.assertEqual(shift_round(w, 50, HALF_AWAY), -1)   # an exact tie at s = 50
        self.assertEqual(shift_round(w, 51, HALF_AWAY), 0)
        for s in range(51, 64):
            for rnd in range(4):
                for v in (w, -w, w + 1, 1, -1, 0):
                    self.assertEqual(shift_round(v, s, rnd), shift_round(v, 51, rnd))

    def test_rounding_induced_overflow(self):
        """q = 32767 is in range, but q + 1 is not (cp_round_ovf)."""
        s = 15
        w = 32767 * 2 ** s + 2 ** (s - 1)                     # tie above 32767
        self.assertEqual(shift_round(w, s, TRUNC), 32767)
        self.assertEqual(shift_round(w, s, HALF_UP), 32768)
        self.assertEqual(saturate(32768, 1), (32767, 1))
        self.assertEqual(saturate(32768, 0), (-32768, 1))


# ---------------------------------------------------------------------------
# 3 and 4. Random packets: C vs Python, and lanes vs maths
# ---------------------------------------------------------------------------
class TestRandomPackets(Base):

    def test_random(self):
        rng = random.Random(SEED)
        t0 = time.time()
        beats_total = 0
        for n in range(N_RANDOM):
            cfg = rand_cfg(rng)
            beats = [rand_beat(rng) for _ in range(rand_len(rng))]
            beats_total += len(beats)
            exp = ref_packet(cfg, beats)
            ctx = f"packet {n} {MODE_NAMES[cfg.mode]} {RND_NAMES[cfg.rnd]} sat={cfg.sat_en} s={cfg.shift} N={len(beats)}"
            self.assertSameResult(self.cm.packet(cfg, beats), exp, ctx)
            if n % 50 == 0:
                got = self.cm.packet_dpi(cfg, beats)
                self.assertEqual((got.y, got.ovf, got.len_err), (exp.y, exp.ovf, exp.len_err), "DPI " + ctx)
            if n % 5 == 0:
                for arch in (ARCH_4M, ARCH_3M):
                    self.assertSameResult(lane_packet(arch, cfg, beats), exp, f"arch={arch} " + ctx)
        print(f"\n  random: {N_RANDOM} packets ({beats_total} beats) agree, "
              f"seed {SEED}, {time.time() - t0:.1f} s")

    def test_preadder_extremes(self):
        """The 3M pre-adder limits of vplan cp_preadd_extreme, in both complex modes."""
        cases = [(-32768, -32768, -32768, -32768),    # ar+ai = br+bi = -65536
                 (0, 0, -32768, 32767),               # bi-br = 65535, br+bi = -1
                 (0, 0, 32767, -32768),               # bi-br = -65535
                 (32767, 32767, 32767, 32767), (-32768, 32767, 32767, -32768)]
        for ar, ai, br, bi in cases:
            for mode in (CPLX, CPLX_CONJ):
                beats = [Beat([ar, ai, 0x1234, -0x777], [br, bi, 55, -99])]
                cfg = Cfg(mode, HALF_EVEN, 0, 0)
                exp = ref_packet(cfg, beats)
                for arch in (ARCH_4M, ARCH_3M):
                    self.assertSameResult(lane_packet(arch, cfg, beats), exp)

    def test_ignored_fields(self):
        """FMT-01 / FMT-02 on the models: ignored inputs have no effect, unused outputs are 0."""
        rng = random.Random(SEED + 7)
        for _ in range(2000):
            cfg = rand_cfg(rng)
            cfg.mode = rng.choice([CPLX, CPLX_CONJ])
            beats = [rand_beat(rng) for _ in range(rng.randint(1, 8))]
            other = [Beat([b.a[0], b.a[1], rand_operand(rng), rand_operand(rng)],
                          [b.b[0], b.b[1], rand_operand(rng), rand_operand(rng)]) for b in beats]
            r1, r2 = self.cm.packet(cfg, beats), self.cm.packet(cfg, other)
            self.assertEqual((r1.y, r1.ovf), (r2.y, r2.ovf))
            self.assertEqual(r1.y[2:], [0, 0])
            self.assertEqual(r1.ovf >> 2, 0)
        cfg = Cfg(DOT4, TRUNC, 0, 0)
        res = self.cm.packet(cfg, [Beat([32767] * 4, [32767] * 4)])
        self.assertEqual(res.y[1:], [0, 0, 0])
        self.assertEqual(res.ovf >> 1, 0)


# ---------------------------------------------------------------------------
# 5. MAX_LEN and the guard bits
# ---------------------------------------------------------------------------
class TestMaxLen(Base):

    def test_len_err_flag(self):
        cfg = Cfg(REAL4, TRUNC, 1, 15)
        beat = Beat([1, 2, 3, 4], [5, 6, 7, 8])
        self.assertEqual(self.cm.packet(cfg, [beat] * MAX_LEN).len_err, 0)
        self.assertEqual(self.cm.packet(cfg, [beat] * (MAX_LEN + 1)).len_err, 1)

    def test_worst_case_fits_48_bits(self):
        """65 535 products of +2^31 (3M lane 0) fit; 65 536 would not."""
        beat = Beat([-32768] * 4, [-32768] * 4)
        for mode in range(4):
            cfg = Cfg(mode, HALF_AWAY, 1, 0)
            for arch in (ARCH_4M, ARCH_3M):
                L = lane_accumulators(arch, cfg, [beat] * MAX_LEN)
                self.assertTrue(all(-(2 ** 47) <= v < 2 ** 47 for v in L))
                self.assertSameResult(lane_packet(arch, cfg, [beat] * MAX_LEN),
                                      ref_packet(cfg, [beat] * MAX_LEN), f"{MODE_NAMES[mode]} arch={arch}")
        # One beat more and the 3M lane 0 accumulator reaches 2^47 and wraps.
        cfg = Cfg(CPLX, TRUNC, 1, 0)
        L = lane_accumulators(ARCH_3M, cfg, [beat] * (MAX_LEN + 1))
        self.assertEqual(L[0], -(2 ** 47))
        self.assertNotEqual(lane_packet(ARCH_3M, cfg, [beat] * (MAX_LEN + 1)).w,
                            ref_packet(cfg, [beat] * (MAX_LEN + 1)).w)


if __name__ == "__main__":
    unittest.main(verbosity=2)
