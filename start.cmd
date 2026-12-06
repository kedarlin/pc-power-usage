@echo off
rem One command to start everything: logger + dashboard + game tracking, hidden in the background.
rem Also makes it start at every logon. Run it again any time; it never starts a second copy.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
