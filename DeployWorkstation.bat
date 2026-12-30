@echo off
title DeployWorkstation Launcher v5.6
REM ========================================================
REM  DeployWorkstation.bat  -  Launcher for DeployWorkstation.ps1
REM  Version 5.6 - PNWC Edition 12.14.2026
REM ========================================================

setlocal enabledelayedexpansion

REM Exit code of this launcher. Replaced by the script's own code after a run.
set "rc=0"

echo.
echo ===== DeployWorkstation Launcher v5.6 =====
echo.

REM 1) Check if we're already elevated

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting administrative privileges...
    echo Please accept the UAC prompt.
    echo.
    powershell.exe -NoProfile -Command "Start-Process cmd.exe -ArgumentList '/c ""%~f0""' -Verb RunAs"
    exit /b 0
)

echo [OK] Running as Administrator.
echo.

REM --------------------------------------------------------
REM  Change to the directory containing this .bat
REM --------------------------------------------------------
pushd "%~dp0"

REM 4) Check if PowerShell script exists

if not exist "DeployWorkstation.ps1" (
    echo [ERROR] DeployWorkstation.ps1 not found in:
    echo         %~dp0
    echo.
    echo Both files must be in the same folder.
    echo.
    pause
    goto :error_exit
)

REM 5) Show options menu
:menu
echo Available options:
echo   1. Full deployment (remove bloatware + install apps)
echo   2. Remove bloatware only
echo   3. Install apps only
echo   4. System configuration only
echo   5. Update installed apps
echo   6. Exit

echo.
set "choice="
set /p choice="Enter choice (1-6): "


REM 6) Set PowerShell parameters based on choice
set "ps_params="

if "%choice%"=="1" (
    echo Running full deployment...
    set "ps_params="

) else if "%choice%"=="2" (
    echo Running bloatware removal only...
    set "ps_params=-SkipAppInstall -SkipSystemConfig"

) else if "%choice%"=="3" (
    echo Running app installation only...
    set "ps_params=-SkipBloatwareRemoval -SkipSystemConfig"

) else if "%choice%"=="4" (
    echo Running system configuration only...
    set "ps_params=-SkipBloatwareRemoval -SkipAppInstall"

) else if "%choice%"=="5" (
    echo Updating installed apps...
    set "ps_params=-SkipBloatwareRemoval -SkipSystemConfig -UpdateApps"

) else if "%choice%"=="6" (
    echo Exiting.
    goto :normal_exit

) else (
    echo [!] Invalid choice - please try again.
    echo.
    goto :menu
)

REM --------------------------------------------------------
REM  Launch
REM --------------------------------------------------------
if "!ps_params!"=="" (
    echo     Parameters : ^(none - full run^)
) else (
    echo     Parameters : !ps_params!
)
echo.
echo Starting Windows PowerShell 5.1...
echo.

REM -NoPause: this launcher pauses itself at the end
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "DeployWorkstation.ps1" -NoPause !ps_params!
set "rc=!errorlevel!"

REM 8) Check exit code and report results (0 = success, 2 = warnings, other = error)
echo.
if "!rc!"=="0" (
    echo ===== Deployment completed successfully =====
) else if "!rc!"=="2" (
    echo ===== Deployment completed with warnings =====
    echo     Some items failed - see the log and HTML report for details.
    echo     Log file   : %~dp0DeployWorkstation.log
) else (
    echo ===== Deployment finished with errors =====
    echo     Exit code  : !rc!
    echo     Log file   : %~dp0DeployWorkstation.log
)

goto :normal_exit

:error_exit
echo.
echo ===== Launch aborted =====
popd
pause
exit /b 1

:normal_exit
popd
echo.
echo Press any key to close...
pause >nul
exit /b %rc%
