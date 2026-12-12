@echo off
rem One command to start everything: logger + dashboard + game tracking.
rem Run it again any time; it never starts a second copy.

rem The desktop app, if this folder is an extracted desktop package...
if exist "%~dp0PowerUsage.exe" (
    start "" "%~dp0PowerUsage.exe"
    exit /b
)
rem ...or if it has been built in this checkout (build-desktop.ps1), using this folder's settings and history.
if exist "%~dp0dist\PC-Power-Usage-win-x64\PowerUsage.exe" (
    start "" "%~dp0dist\PC-Power-Usage-win-x64\PowerUsage.exe" --root "%~dp0."
    exit /b
)
rem Otherwise the browser setup: the logger hidden in the background, started at every logon.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
