@echo off
setlocal enabledelayedexpansion

REM Flutter coverage gate (Windows).
REM The only threshold/include/exclude source is docs\coverage_config.yaml.
REM Both wrappers delegate the actual decision to scripts\analyze_coverage.py.
REM
REM Usage:
REM   scripts\check_coverage.bat              # Run tests and check coverage
REM   scripts\check_coverage.bat --no-test    # Check existing coverage\lcov.info
REM   scripts\check_coverage.bat --html       # Generate and open HTML report

cd /d "%~dp0.."

set "HTML_REPORT=false"
set "RUN_TESTS=true"

:parse_args
if "%~1"=="" goto args_done
if /i "%~1"=="--html" set "HTML_REPORT=true"
if /i "%~1"=="--no-test" set "RUN_TESTS=false"
if /i not "%~1"=="--html" if /i not "%~1"=="--no-test" (
  echo Unknown argument: %~1 1>&2
  echo Usage: %~nx0 [--no-test] [--html] 1>&2
  exit /b 2
)
shift
goto parse_args

:args_done
set "PYTHON_CMD="
where py >nul 2>nul && set "PYTHON_CMD=py -3"
if not defined PYTHON_CMD (
  where python >nul 2>nul && set "PYTHON_CMD=python"
)
if not defined PYTHON_CMD (
  echo Error: Python 3 was not found. Install python or py. 1>&2
  exit /b 2
)

if /i "%RUN_TESTS%"=="true" flutter test --no-pub --coverage
if errorlevel 1 exit /b 1

%PYTHON_CMD% scripts\analyze_coverage.py --config docs\coverage_config.yaml --lcov coverage\lcov.info
if errorlevel 1 exit /b 1

if /i "%HTML_REPORT%"=="true" (
  where genhtml >nul 2>nul
  if errorlevel 1 (
    echo Error: --html was requested but genhtml is not installed. 1>&2
    exit /b 2
  )
  if exist coverage\html rmdir /s /q coverage\html
  genhtml coverage\lcov.info -o coverage\html --quiet
  if errorlevel 1 exit /b 1
  echo HTML report: %CD%\coverage\html\index.html
  start "" coverage\html\index.html
)

exit /b 0
