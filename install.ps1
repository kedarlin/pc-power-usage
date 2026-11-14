# Makes the logger start hidden at every logon (Startup-folder shortcut, no admin needed),
# starts it right now, and opens the dashboard.
#
#   powershell -ExecutionPolicy Bypass -File .\install.ps1

$ErrorActionPreference = 'Stop'

$Root      = $PSScriptRoot
$Logger    = Join-Path $Root 'logger.ps1'
$PowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$ArgLine   = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Logger`""

# config.json holds your own settings and isn't in git; start it from the template.
$ConfigPath  = Join-Path $Root 'config.json'
$ExamplePath = Join-Path $Root 'config.example.json'
if (-not (Test-Path $ConfigPath) -and (Test-Path $ExamplePath)) {
    Copy-Item $ExamplePath $ConfigPath
    Write-Host 'Created config.json from config.example.json - edit it to match your PC.'
}

$Port = 47800
try { $Port = [int]((Get-Content $ConfigPath -Raw | ConvertFrom-Json).Port) } catch { }

$ShortcutPath = Join-Path ([Environment]::GetFolderPath('Startup')) 'Power Usage Logger.lnk'
$shell = New-Object -ComObject WScript.Shell
$lnk = $shell.CreateShortcut($ShortcutPath)
$lnk.TargetPath       = $PowerShell
$lnk.Arguments        = $ArgLine
$lnk.WorkingDirectory = $Root
$lnk.WindowStyle      = 7   # minimized, so nothing flashes up at logon
$lnk.Description      = "Logs CPU/GPU power use; dashboard at http://localhost:$Port/"
$lnk.Save()
Write-Host "Startup entry created: $ShortcutPath"

# If it's already running this second copy exits immediately (single-instance mutex).
Start-Process -FilePath $PowerShell -ArgumentList $ArgLine -WindowStyle Hidden
Write-Host 'Logger started.'

Start-Sleep -Seconds 2
Start-Process "http://localhost:$Port/"
Write-Host "Dashboard: http://localhost:$Port/"
