@echo off
title Trade Secrets Controller - uninstall
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1"
echo.
echo Trade Secrets itself is not touched. You can now delete this folder.
pause
