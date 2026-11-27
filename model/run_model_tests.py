#!/usr/bin/env python3
"""run_model_tests.py - build the C reference model and run the Phase 1 tests.

Works on Windows and Linux. It needs Python 3.8+ and a 64-bit gcc on the PATH
(or passed with --cc).

On Windows, any MinGW-w64 gcc will do, including the one that ships with
QuestaSim:  <questa_install>\\gcc-*-mingw64*\\bin\\gcc.exe

    python run_model_tests.py                 quick run (20 000 random packets)
    python run_model_tests.py --full          sign-off run (1 000 000 packets)
    python run_model_tests.py --cc "C:/questasim64_2023.4/gcc-7.4.0-mingw64vc16/bin/gcc.exe"
    python run_model_tests.py --build-only    just build the library (for -sv_lib use)
    python run_model_tests.py --ubsan         Linux only: UndefinedBehaviorSanitizer build

The library is written to model/build/:
    cmac_model.dll (Windows) or libcmac_model.so (Linux).
"""

import argparse
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRCS = [os.path.join(HERE, "c", "cmac_model.c"), os.path.join(HERE, "c", "cmac_dpi.c")]
BUILD = os.path.join(HERE, "build")
IS_WIN = sys.platform.startswith("win")
LIB = os.path.join(BUILD, "cmac_model.dll" if IS_WIN else "libcmac_model.so")
WARN = ["-std=c11", "-Wall", "-Wextra", "-Werror", "-pedantic"]


def build(cc: str, ubsan: bool) -> str:
    os.makedirs(BUILD, exist_ok=True)
    out = LIB
    flags = ["-O2"] + WARN + ["-shared"]
    if IS_WIN:
        # no dependency on libgcc DLLs, so Python/Questa can load it anywhere
        flags += ["-static-libgcc"]
    else:
        flags += ["-fPIC"]
    if ubsan:
        if IS_WIN:
            sys.exit("--ubsan is only supported on Linux")
        out = os.path.join(BUILD, "libcmac_model_ubsan.so")
        flags = ["-O1", "-g"] + WARN + ["-fsanitize=undefined", "-fno-sanitize-recover=all",
                                        "-fPIC", "-shared"]
    cmd = [cc] + flags + ["-o", out] + SRCS
    print(" ".join(cmd))
    subprocess.run(cmd, check=True)
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--cc", default=os.environ.get("CC", "gcc"), help="C compiler (default: gcc)")
    ap.add_argument("--full", action="store_true", help="1 000 000 random packets")
    ap.add_argument("--n", type=int, help="number of random packets")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--build-only", action="store_true")
    ap.add_argument("--ubsan", action="store_true")
    args = ap.parse_args()

    if shutil.which(args.cc) is None and not os.path.isfile(args.cc):
        sys.exit(f"C compiler '{args.cc}' not found. Put gcc on the PATH or pass --cc <path to gcc>.")

    lib = build(args.cc, args.ubsan)
    if args.build_only:
        print(f"built {lib}")
        return

    env = dict(os.environ)
    env["CMAC_MODEL_LIB"] = lib
    env["CMAC_SEED"] = str(args.seed)
    env["CMAC_N_RANDOM"] = str(args.n if args.n else (1000000 if args.full else 20000))
    if args.ubsan:
        libubsan = subprocess.run([args.cc, "-print-file-name=libubsan.so"], capture_output=True,
                                  text=True, check=True).stdout.strip()
        env["LD_PRELOAD"] = libubsan
    test = os.path.join(HERE, "tests", "test_model.py")
    sys.exit(subprocess.run([sys.executable, test], env=env).returncode)


if __name__ == "__main__":
    main()
