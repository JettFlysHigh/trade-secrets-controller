@echo off
title Trade Secrets Controller - setup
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
