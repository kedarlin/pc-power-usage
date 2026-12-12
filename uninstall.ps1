# Removes the logon entry and stops the running logger. Your settings and history are kept.
#
#   powershell -ExecutionPolicy Bypass -File .\uninstall.ps1

$Root = $PSScriptRoot
. (Join-Path $Root 'core.ps1')

$ShortcutPath = Join-Path ([Environment]::GetFolderPath('Startup')) 'Power Usage Logger.lnk'
if (Test-Path $ShortcutPath) {
    Remove-Item $ShortcutPath -Force
    Write-Host 'Startup entry removed.'
}

# Ask the logger to stop cleanly (it saves today's totals on the way out).
$stopped = $false
try {
    $stopEvent = [System.Threading.EventWaitHandle]::OpenExisting('Local\PowerUsageLoggerStop')
    [void]$stopEvent.Set()
    for ($i = 0; $i -lt 20 -and -not $stopped; $i++) {
        Start-Sleep -Milliseconds 250
        # Close the handle straight away: holding it would keep the named mutex alive.
        try { [System.Threading.Mutex]::OpenExisting('Local\PowerUsageLogger').Close() } catch { $stopped = $true }
    }
    $stopEvent.Close()
} catch {
    $stopped = $true   # no stop event means no logger is running
}

if (-not $stopped) {
    # Didn't respond in 5 s: kill it. At most the last 30 s of data are lost.
    $loggerPath = Join-Path $Root 'logger.ps1'
    Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
        Where-Object { $_.CommandLine -and $_.CommandLine.Contains($loggerPath) } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
}
Write-Host "Logger stopped. Your settings and history are still in $(Get-DataHome)"
