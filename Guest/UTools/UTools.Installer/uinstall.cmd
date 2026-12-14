@echo off
rem SPDX-License-Identifier: Apache-2.0
rem
rem Called by autounattend.xml. The answer ISO can land on any drive letter, so
rem probe the usual ones and hand the first match to install.ps1.

setlocal
for %%d in (D E F G H I) do (
    if exist "%%d:\utools\install.ps1" call :install %%d
)
exit /b 0

:install
if not exist "%ProgramData%\UParallels" mkdir "%ProgramData%\UParallels"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%1:/utools/install.ps1" -Root "%1:/"
exit /b %ERRORLEVEL%
