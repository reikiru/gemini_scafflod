@echo off
setlocal
set "PYTHONUTF8=1"
set "PYTHONIOENCODING=utf-8"

where python >nul 2>nul
if not errorlevel 1 goto :use_python

where py >nul 2>nul
if not errorlevel 1 goto :use_py

where powershell >nul 2>nul
if not errorlevel 1 goto :use_ps

echo Neither Python 3 nor PowerShell was found on PATH. 1>&2
exit /b 127

:use_python
python "%~dp0gx" %*
exit /b %errorlevel%

:use_py
py -3 "%~dp0gx" %*
exit /b %errorlevel%

:use_ps
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0gx.ps1" %*
exit /b %errorlevel%
