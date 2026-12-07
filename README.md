# CMAC: Pipelined Real/Complex SIMD Multiply-Accumulate Unit

A 4-lane fixed-point (Q1.15) multiply-accumulate unit in synthesizable SystemVerilog, written for the DSP48E2 slices of the AMD Zynq UltraScale+ XCZU7EV (ZCU104 board). The same four multiplier lanes compute four real MACs (`REAL4`), a 4-term dot product (`DOT4`), or one complex MAC with or without conjugation (`CPLX`, `CPLX_CONJ`). The unit is verified with a UVM testbench, a register model (RAL), a bit-exact C golden model called through DPI-C, SystemVerilog assertions, and functional and code coverage.

| | |
|---|---|
| 📄 **Documentation** | **[`CMAC_doc.pdf`](CMAC_doc.pdf)**: the full technical report. It covers the arithmetic, the RTL architecture, the UVM methodology, the verification plan, the complete coverage analysis and the Vivado synthesis flow. |
| 📊 **Coverage report** | **[`tb/cmac_final.txt`](tb/cmac_final.txt)**: the merged QuestaSim coverage report of all four builds, with the reviewed exclusions applied. Every coverage number below and in the PDF comes from this file ([how to check them](#check-the-coverage-yourself)). |

![CMAC top-level architecture](figures/fig01_cmac_architecture.png)

## Highlights

- **Design:** 9-stage pipeline that never stalls, one 128-bit beat per clock, credit-based flow control with a 16-entry output FIFO, AXI4-Stream data and AXI4-Lite registers.
- **Build variants:** two parameters give four builds from one source:
  - `MULT_ARCH`: 4M, or 3M (Gauss/Karatsuba, three multipliers per complex product)
  - `CPLX_ONLY`: removes the real modes
- **Verification:** three UVM agents and a RAL register model, a cycle-accurate scoreboard, 33 SVA properties, 545 coverage bins, and a 39-item verification plan.
- **Synthesis:** AMD Vivado out-of-context flow for the ZCU104 (XCZU7EV) at 300 MHz, all four builds ([details](#synthesis-amd-vivado-zcu104)).

| Result (4 builds merged, QuestaSim 2021.1) | Value |
|---|---|
| Builds passing (`UVM_ERROR = UVM_FATAL = 0`) | 4 / 4, 0 mismatches |
| Results / register reads checked per build | 4 550 (SIMD) or 4 542 (CPLX) / 641 |
| Assertions / cover directives | 33 pass, 0 fail / 52 of 52 hit |
| Functional coverage | 99.96 % (544 of 545 bins; the open bin is documented in the PDF) |
| DUT code coverage (statement, branch, condition, expression, toggle) | 100 %, with 161 reviewed exclusions |
| Golden model | bit-exact against an independent Python model on 10⁶ random packets ([`model/build/full_run.log`](model/build/full_run.log)) |

### Check the coverage yourself

[`tb/cmac_final.txt`](tb/cmac_final.txt) is the plain-text output of `vcover report -details -annotate` on the merged database. It is about 1 MB, so if GitHub doesn't preview it, use **Raw** or **Download**. Search for:

| Result | Where in `tb/cmac_final.txt` |
|---|---|
| Functional coverage 99.96 % | the line `TOTAL COVERGROUP COVERAGE` |
| Cover directives 100 % (52 of 52) | the line `TOTAL DIRECTIVE COVERAGE` |
| DUT code coverage 100 % | the `=== Instance: /tb_top/DUT...` sections: every summary row (Statements, Branches, Conditions, Expressions, Toggles, Assertions) reads 100.00 % |
| Every bin and its hit count | the `Covergroup` sections, one per covergroup |

The last line of the file, `Total Coverage By Instance`, also counts the testbench's own interfaces and packages, so it is lower than the DUT figure.

## Synthesis (AMD Vivado, ZCU104)

The RTL is generic, synthesizable SystemVerilog for the Zynq UltraScale+ **XCZU7EV-FFVC1156-2-E** (ZCU104). Each lane follows the DSP48E2 inference templates, so that its pre-adder, multiplier and accumulator map onto one DSP slice. [`syn/`](syn) runs out-of-context synthesis, placement and routing for all four builds at **300 MHz**. It writes the utilization, timing, DSP-mapping and power reports to `syn/out/<build>/`, and a summary table to `syn/out/ppa_summary.md` and `.csv`.

```bash
cd syn
./run_vivado.sh                 # Linux: all four builds (source Vivado's settings64.sh first)
./run_vivado.sh simd3m cplx3m   # only the builds named
```

On Windows, run `run_vivado.bat` from a shell with Vivado on the PATH. The ports use the `s_axis_`, `m_axis_` and `s_axi_` prefixes that Vivado recognizes as AXI4-Stream and AXI4-Lite interfaces, which makes CMAC straightforward to package for a Zynq UltraScale+ block design.

## Repository structure

```
.
├── CMAC_doc.pdf          full technical report
├── rtl/                  synthesizable design (cmac.f = compile order)
│   ├── cmac_top.sv       pipeline control, credits, CFG snapshot, white-box SVA
│   ├── cmac_lane.sv      one lane: (D ± A)·B with a loadable 48-bit accumulator
│   ├── cmac_router.sv    operand routing per mode and per 4M/3M build
│   ├── cmac_combine.sv   lane combine, once per packet
│   ├── cmac_round.sv     shift, rounding, saturate/wrap per output field
│   ├── cmac_fifo.sv      16-entry result FIFO
│   ├── cmac_csr.sv       AXI4-Lite register block
│   └── cmac_pkg.sv       constants, types, register map
├── tb/                   UVM testbench (one class per file and package)
│   ├── src_files.list    compile order
│   ├── run.do, wave.do   single build with waveforms (GUI)
│   ├── regress.do/.bat   all four builds, merged coverage, exclusions
│   ├── cov_exclusions.do reviewed code-coverage exclusions
│   ├── cmac_model.dll    prebuilt DPI-C golden model (Windows)
│   ├── cmac_final.txt    merged coverage report (the source of every coverage number)
│   └── bringup/          small bench without UVM
├── model/                golden reference model
│   ├── c/                C model and DPI-C wrapper
│   ├── py/, tests/       independent Python model and cross-check tests
│   ├── build/full_run.log  sign-off log of the 10⁶-packet cross-check
│   └── run_model_tests.py
├── syn/                  Vivado out-of-context flow (XCZU7EV, 300 MHz, four builds)
│   ├── vivado_ooc.tcl    synthesis, implementation, reports, PPA summary
│   ├── cmac_ooc.xdc      300 MHz clock constraint
│   └── run_vivado.sh/.bat  batch runners for Linux and Windows
└── figures/              the README figure (all figures are in CMAC_doc.pdf)
```

## Requirements

| Task                        | Tool                                                       |
| --------------------------- | ---------------------------------------------------------- |
| UVM simulation and coverage | QuestaSim                                                  |
| Golden-model tests          | Python 3.8+ and a 64-bit gcc (QuestaSim's MinGW gcc works) |
| Synthesis                   | AMD Vivado with XCZU7EV support                            |

## How to run

All scripts use paths relative to their own folder.

### UVM simulation, one build with waveforms

```bat
cd tb
vsim -do run.do
```

This compiles the RTL and testbench (`+define+SIM +cover`), loads the golden model with `-sv_lib cmac_model`, runs the 15-phase `cmac_test` and opens the waveforms. To simulate another build, add generics to the `vsim` line in `run.do`:

| Build | Generics |
|---|---|
| SIMD-4M (default) | none |
| SIMD-3M | `-GMULT_ARCH=1` |
| CPLX-4M | `-GCPLX_ONLY=1` |
| CPLX-3M | `-GMULT_ARCH=1 -GCPLX_ONLY=1` |

### Full regression with merged coverage

```bat
cd tb
regress.bat                     :: all four builds (batch mode, no GUI)
regress.bat simd4m cplx3m       :: only the builds named
```

From the QuestaSim transcript, `do regress.do` does the same. The run produces:
- `<build>.log` and `<build>.ucdb` for each build
- `cmac_final.ucdb`: the merged database with the exclusions applied
- `cmac_merged.txt`: the merged report; the committed [`tb/cmac_final.txt`](tb/cmac_final.txt) is this report from the sign-off run
- a pass/fail summary for each build

To regenerate the text report from the merged database:

```bat
vcover report cmac_final.ucdb -details -annotate -output cmac_final.txt
```

### Golden-model tests

```bash
python model/run_model_tests.py            # quick run: 20 000 random packets
python model/run_model_tests.py --full     # sign-off run: 1 000 000 packets
python model/run_model_tests.py --cc "C:/<questa>/gcc-7.4.0-mingw64vc16/bin/gcc.exe"   # Windows
```

### Bring-up bench (no UVM)

```bat
cd tb/bringup
vsim -do run.do
```

### Synthesis (Vivado)

See [Synthesis (AMD Vivado, ZCU104)](#synthesis-amd-vivado-zcu104).

## Author

**Rawan Mansour Abdelrahman Abdelkader** designed, verified and documented this project.
GitHub: [RawanAbdelkader272](https://github.com/RawanAbdelkader272) · Email: rawan.abdelkader2722@gmail.com
