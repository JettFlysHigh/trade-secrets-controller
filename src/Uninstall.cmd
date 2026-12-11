@echo off
rem Removes the scheduled task and the shortcuts (double-click). Settings and activity log are kept;
rem add -RemoveData to delete them too:  Uninstall.cmd -RemoveData
title Trade Secrets Controller - uninstall
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1" %*
echo.
echo Trade Secrets itself is not touched. You can now delete this folder.
pause
