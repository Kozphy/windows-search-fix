@echo off
title Windows Search Fix
cd /d "%~dp0"
echo Running Windows Search soft repair...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Repair-WindowsSearch.ps1" -Action Repair
echo.
echo Test: press Win, type notepad
echo.
pause
