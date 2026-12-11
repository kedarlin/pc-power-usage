@echo off
if exist "%~dp0PowerUsage.exe" (
    start "" "%~dp0PowerUsage.exe"
    exit /b
)
if exist "%~dp0dist\PC-Power-Usage-win-x64\PowerUsage.exe" (
    start "" "%~dp0dist\PC-Power-Usage-win-x64\PowerUsage.exe" --root "%~dp0."
    exit /b
)
echo Build the desktop app with powershell -ExecutionPolicy Bypass -File .\build-desktop.ps1
echo Or run PowerUsage.exe from the extracted Windows desktop package.
pause
