"""cmac_cmodel.py - ctypes binding to the C reference model (model/c).

The same shared library code is what QuestaSim loads through DPI-C, so the
Python tests exercise exactly the arithmetic the UVM predictor will use.
"""

import ctypes
import os
import sys
from typing import Sequence

from cmac_ref import Beat, Cfg, Result

_HERE = os.path.dirname(os.path.abspath(__file__))
_LIBNAME = "cmac_model.dll" if sys.platform.startswith("win") else "libcmac_model.so"
DEFAULT_LIB = os.path.join(_HERE, "..", "build", _LIBNAME)


class _CCfg(ctypes.Structure):
    _fields_ = [("mode", ctypes.c_int), ("rnd", ctypes.c_int),
                ("sat_en", ctypes.c_int), ("shift", ctypes.c_int)]


class _CBeat(ctypes.Structure):
    _fields_ = [("a", ctypes.c_int16 * 4), ("b", ctypes.c_int16 * 4)]


class _CResult(ctypes.Structure):
    _fields_ = [("y", ctypes.c_int16 * 4), ("ovf", ctypes.c_uint8),
                ("len_err", ctypes.c_uint8), ("w", ctypes.c_int64 * 4),
                ("yw", ctypes.c_int64 * 4), ("n_beats", ctypes.c_uint32)]


class CModel:
    def __init__(self, path: str = None):
        path = os.path.abspath(path or os.environ.get("CMAC_MODEL_LIB", DEFAULT_LIB))
        self.lib = ctypes.CDLL(path)
        self.lib.cmac_model_packet.argtypes = [ctypes.POINTER(_CCfg), ctypes.POINTER(_CBeat),
                                               ctypes.c_uint32, ctypes.POINTER(_CResult)]
        self.lib.cmac_model_packet.restype = None
        self.lib.cmac_shift_round.argtypes = [ctypes.c_int64, ctypes.c_int, ctypes.c_int]
        self.lib.cmac_shift_round.restype = ctypes.c_int64
        self.lib.cmac_saturate.argtypes = [ctypes.c_int64, ctypes.c_int, ctypes.POINTER(ctypes.c_int)]
        self.lib.cmac_saturate.restype = ctypes.c_int16
        # DPI entry points, exercised once so a broken wrapper fails here
        self.lib.cmac_dpi_new.restype = ctypes.c_void_p
        self.lib.cmac_dpi_free.argtypes = [ctypes.c_void_p]
        self.lib.cmac_dpi_begin.argtypes = [ctypes.c_void_p] + [ctypes.c_int] * 4
        self.lib.cmac_dpi_beat.argtypes = [ctypes.c_void_p] + [ctypes.c_short] * 8
        self.lib.cmac_dpi_end.argtypes = [ctypes.c_void_p]
        self.lib.cmac_dpi_y.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.lib.cmac_dpi_y.restype = ctypes.c_short
        self.lib.cmac_dpi_w.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.lib.cmac_dpi_w.restype = ctypes.c_longlong
        self.lib.cmac_dpi_ovf.argtypes = [ctypes.c_void_p]
        self.lib.cmac_dpi_len_err.argtypes = [ctypes.c_void_p]

    def packet(self, cfg: Cfg, beats: Sequence[Beat]) -> Result:
        n = len(beats)
        arr = (_CBeat * max(n, 1))()
        for k, bt in enumerate(beats):
            arr[k].a[:] = list(bt.a)
            arr[k].b[:] = list(bt.b)
        c = _CCfg(cfg.mode, cfg.rnd, cfg.sat_en, cfg.shift)
        r = _CResult()
        self.lib.cmac_model_packet(ctypes.byref(c), arr, n, ctypes.byref(r))
        return Result(y=list(r.y), ovf=r.ovf, len_err=r.len_err, w=list(r.w), yw=list(r.yw))

    def packet_dpi(self, cfg: Cfg, beats: Sequence[Beat]) -> Result:
        """Same as packet(), but through the streaming DPI entry points."""
        h = self.lib.cmac_dpi_new()
        try:
            self.lib.cmac_dpi_begin(h, cfg.mode, cfg.rnd, cfg.sat_en, cfg.shift)
            for bt in beats:
                self.lib.cmac_dpi_beat(h, *bt.a, *bt.b)
            self.lib.cmac_dpi_end(h)
            return Result(y=[self.lib.cmac_dpi_y(h, i) for i in range(4)],
                          ovf=self.lib.cmac_dpi_ovf(h),
                          len_err=self.lib.cmac_dpi_len_err(h),
                          w=[self.lib.cmac_dpi_w(h, i) for i in range(4)])
        finally:
            self.lib.cmac_dpi_free(h)

    def shift_round(self, w: int, s: int, rnd: int) -> int:
        return self.lib.cmac_shift_round(w, s, rnd)

    def saturate(self, y: int, sat_en: int):
        ovf = ctypes.c_int(0)
        v = self.lib.cmac_saturate(y, sat_en, ctypes.byref(ovf))
        return v, ovf.value
