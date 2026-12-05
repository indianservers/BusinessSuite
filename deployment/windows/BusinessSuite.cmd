@echo off
setlocal
set "SUITE=%LOCALAPPDATA%\BusinessSuite\app"
"%SUITE%\python\python.exe" "%SUITE%\launcher\start.py"
if errorlevel 1 pause
