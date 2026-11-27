@echo off
REM ============================================================================
REM regress.bat - CMAC regression in QuestaSim batch mode (no GUI) on Windows
REM
REM   regress.bat                    all four builds, merge, exclusions, report
REM   regress.bat simd4m simd3m      only the builds named
REM
REM Batch mode (vsim -c) avoids the vish GUI crash seen after the CPLX-4M run.
REM Needs vsim on the PATH (QuestaSim's win64 folder).
REM ============================================================================
setlocal
cd /d "%~dp0"

where vsim >nul 2>nul
if errorlevel 1 (
    echo vsim is not on the PATH. Add QuestaSim's win64 folder to PATH, for example:
    echo     set PATH=C:\questasim64_2021.1\win64;%%PATH%%
    exit /b 1
)

vsim -c -do "do regress.do %*; quit -f"
endlocal
