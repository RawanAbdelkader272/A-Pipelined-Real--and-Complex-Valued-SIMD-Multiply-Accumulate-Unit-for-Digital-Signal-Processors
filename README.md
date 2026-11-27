# CMAC: Pipelined Real/Complex SIMD Multiply-Accumulate Unit

A 4-lane fixed-point (Q1.15) multiply-accumulate unit in synthesizable SystemVerilog. The same four multiplier lanes compute four real MACs (`REAL4`), a 4-term dot product (`DOT4`), or one complex MAC with or without conjugation (`CPLX`, `CPLX_CONJ`). The unit is verified with a UVM testbench, a register model (RAL), a bit-exact C golden model called through DPI-C, SystemVerilog assertions, and functional and code coverage.

📄 **Full documentation: [`CMAC_doc.pdf`](CMAC_doc.pdf)**. It covers the arithmetic, the RTL architecture, the UVM methodology, the verification plan, the complete coverage analysis and the Vivado synthesis flow. This README covers only what you need to run the project.

![CMAC top-level architecture](figures/fig01_cmac_architecture.png)

## Highlights

- **Design:** 9-stage pipeline that never stalls, one 128-bit beat per clock, credit-based flow control with a 16-entry output FIFO, AXI4-Stream data and AXI4-Lite registers.
- **Build variants:** two parameters give four builds from one source:
  - `MULT_ARCH`: 4M, or 3M (Gauss/Karatsuba, three multipliers per complex product)
  - `CPLX_ONLY`: removes the real modes
- **Verification:** three UVM agents and a RAL register model, a cycle-accurate scoreboard, 33 SVA properties, 545 coverage bins, and a 39-item verification plan.

| Result (4 builds merged, QuestaSim 2021.1) | Value |
|---|---|
| Builds passing (`UVM_ERROR = UVM_FATAL = 0`) | 4 / 4, 0 mismatches |
| Results / register reads checked per build | 4 550 (SIMD) or 4 542 (CPLX) / 641 |
| Assertions / cover directives | 33 pass, 0 fail / 52 of 52 hit |
| Functional coverage | 99.96 % (544 of 545 bins; the open bin is documented in the PDF) |
| DUT code coverage (statement, branch, condition, expression, toggle) | 100 %, with 161 reviewed exclusions |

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
│   ├── cmac_final.txt    merged coverage report used in the documentation
│   └── bringup/          small directed bench without UVM
├── model/                golden reference model
│   ├── c/                C model and DPI-C wrapper
│   ├── py/, tests/       independent Python model and cross-check tests
│   └── run_model_tests.py
├── syn/                  Vivado out-of-context flow (300 MHz, XCZU7EV)
├── figures/              report figures (src/make_figures.py regenerates them)
└── paper/                LaTeX source of CMAC_doc.pdf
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
- `cmac_merged.txt`: the merged report
- a pass/fail summary for each build

To browse the coverage in the GUI:

```bat
vcover report cmac_final.ucdb -details -annotate -output cmac_final.txt
```


### Bring-up bench (no UVM)

```bat
cd tb/bringup
vsim -do run.do
```

### Synthesis (Vivado)

```bash
cd syn
./run_vivado.sh                 # Linux: all four builds
```
## Author

**Rawan Mansour Abdelrahman Abdelkader** designed, verified and documented this project.
GitHub: [RawanAbdelkader272](https://github.com/RawanAbdelkader272) · Email: rawan.abdelkader2722@gmail.com
