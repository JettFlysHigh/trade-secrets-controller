@echo off
rem Installs, updates or repairs Trade Secrets Controller (double-click). Arguments go to install.ps1, for example:
rem   Setup.cmd -ExePath "D:\Apps\Trade Secrets.exe"    Setup.cmd -Status    Setup.cmd -PlanOnly    Setup.cmd -ReplaceExisting
title Trade Secrets Controller - setup
echo %* | findstr /i /c:"-Status" /c:"-PlanOnly" >nul && goto :info
echo Setting up Trade Secrets Controller...
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
if errorlevel 1 (
  echo.
  echo Setup did not finish. Read the message above, then run Setup again.
  pause
  exit /b 1
)
start "" powershell -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0TradeSecretsControl.ps1"
echo.
echo Done. Trade Secrets Control is opening: click "Turn on" to start automatic scheduling.
timeout /t 8 >nul
exit /b 0

:info
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
exit /b %errorlevel%
