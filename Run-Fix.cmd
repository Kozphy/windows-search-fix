@echo off
title Windows Search Fix
cd /d "%~dp0"
echo Running Windows Search repair and post-check...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Repair-WindowsSearch.ps1" -Action Repair
set EXITCODE=%ERRORLEVEL%
echo.
if %EXITCODE%==0 (
  echo PASS: post-check succeeded. Press Win, type notepad.
) else (
  echo FAIL: post-check did not pass. See the summary above and logs\
)
echo.
pause
exit /b %EXITCODE%

