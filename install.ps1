# Makes the logger start hidden at every logon (Startup-folder shortcut, no admin needed),
# starts it right now, and opens the dashboard.
#
#   powershell -ExecutionPolicy Bypass -File .\install.ps1

$ErrorActionPreference = 'Stop'

$Root      = $PSScriptRoot
. (Join-Path $Root 'core.ps1')
$Logger    = Join-Path $Root 'logger.ps1'
$PowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$ArgLine   = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Logger`""

# The logger creates config.json in the data folder on its first run (from config.example.json,
# or by copying the one older versions kept in this folder). Until then the old one has the port.
function Get-Port {
    foreach ($path in (Join-Path (Get-DataHome) 'config.json'), (Join-Path $Root 'config.json')) {
        try { if (Test-Path $path) { return [int]((Get-Content $path -Raw | ConvertFrom-Json).Port) } } catch { }
    }
    47800
}
$Port = Get-Port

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
$Port = Get-Port
Start-Process "http://localhost:$Port/"
Write-Host "Dashboard: http://localhost:$Port/"
Write-Host "Your settings and history: $(Get-DataHome)"
