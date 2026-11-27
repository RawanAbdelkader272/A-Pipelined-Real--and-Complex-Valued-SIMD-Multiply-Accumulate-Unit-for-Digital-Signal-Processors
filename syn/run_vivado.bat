@echo off
REM ============================================================================
REM run_vivado.bat - CMAC out-of-context PPA runs on Windows (Vivado batch mode)
REM
REM   run_vivado.bat                  all four builds: simd4m simd3m cplx4m cplx3m
REM   run_vivado.bat simd3m cplx3m    only the builds named
REM
REM Results: out\ppa_summary.md, out\ppa_summary.csv, out\<build>\*.rpt
REM Log:     out\vivado.log
REM Needs vivado on the PATH: open the "Vivado <version> Tcl Shell" from the
REM Start menu, or run Vivado's settings64.bat first.
REM ============================================================================
setlocal
cd /d "%~dp0"

where vivado >nul 2>nul
if errorlevel 1 (
    echo vivado is not on the PATH. Run Vivado's settings script first, for example:
    echo     call C:\Xilinx\Vivado\2023.2\settings64.bat
    exit /b 1
)

if not exist out mkdir out

REM vivado is itself a .bat on Windows, so it must be started with CALL
if "%~1"=="" (
    call vivado -mode batch -nojournal -log out\vivado.log -source vivado_ooc.tcl
) else (
    call vivado -mode batch -nojournal -log out\vivado.log -source vivado_ooc.tcl -tclargs %*
)

echo.
if exist out\ppa_summary.md type out\ppa_summary.md
endlocal
