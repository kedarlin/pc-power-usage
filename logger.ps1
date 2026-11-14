<#
  Power usage logger.

  Every few seconds it reads GPU power from the NVIDIA driver (nvidia-smi), estimates CPU
  power from CPU usage, adds an allowance for the rest of the system and PSU losses, and
  accumulates energy per day into data\daily.csv. It also serves the live dashboard at
  http://localhost:<Port>/ (reachable from this PC only).

  Started hidden at logon by the Startup shortcut that install.ps1 creates.
  Settings live in config.json; edits are picked up within ~30 seconds (except Port,
  which needs a restart). Price and bill period can also be set from the dashboard.
#>

$ErrorActionPreference = 'Stop'

$Root       = $PSScriptRoot
$DataDir    = Join-Path $Root 'data'
$CsvPath    = Join-Path $DataDir 'daily.csv'
$LogPath    = Join-Path $DataDir 'logger.log'
$ConfigPath = Join-Path $Root 'config.json'
$Inv        = [Globalization.CultureInfo]::InvariantCulture

$HistoryMs        = 30 * 60 * 1000  # live history kept for the dashboard chart
$SaveEverySeconds = 30              # most that is lost if the PC loses power

New-Item -ItemType Directory -Force -Path $DataDir | Out-Null

function Write-Log([string]$Message) {
    try {
        if ((Test-Path $LogPath) -and (Get-Item $LogPath).Length -gt 1MB) { Remove-Item $LogPath -Force }
        Add-Content -Path $LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', $Inv), $Message)
    } catch { }
}

# Numbers always use '.' as the decimal point, whatever the Windows region setting is.
function Num([double]$Value, [int]$Decimals) { $Value.ToString("F$Decimals", $Inv) }

# ---- single instance --------------------------------------------------------------------

$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\PowerUsageLogger', [ref]$createdNew)
if (-not $createdNew) { exit }

# uninstall.ps1 sets this to ask for a clean stop, so today's totals get saved first.
$stopEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::ManualReset, 'Local\PowerUsageLoggerStop')
[void]$stopEvent.Reset()

# ---- config -------------------------------------------------------------------------------

$DefaultConfig = [ordered]@{
    Port            = 47800
    SampleSeconds   = 5
    CpuIdleWatts    = 25
    CpuMaxWatts     = 88
    OtherWatts      = 40
    PsuEfficiency   = 0.88
    Currency        = ''
    BillCycleStart  = ''   # start date of any bill period ('' = calendar months)
    BillCycleMonths = 1    # 1 = monthly bills, 2 = every two months
}
# Prices is a list of @{ From = 'yyyy-MM-dd' or ''; Rate = price per kWh }, sorted by From.
# Each price applies from its date onwards; the first one also covers every earlier day.
$NumericKeys = @('Port', 'SampleSeconds', 'CpuIdleWatts', 'CpuMaxWatts', 'OtherWatts', 'PsuEfficiency', 'BillCycleMonths')
$MaxCurrencyLength = 10

function Test-DateKey([string]$Text) {
    $d = [DateTime]::MinValue
    [DateTime]::TryParseExact($Text, 'yyyy-MM-dd', $Inv, [Globalization.DateTimeStyles]::None, [ref]$d)
}

# Validates and sorts a price list (from config.json or the dashboard). Throws a readable
# message on the first bad entry.
function ConvertTo-PriceList($Items) {
    $list = @()
    foreach ($item in @($Items)) {
        if ($null -eq $item) { continue }
        $from = [string]$item.From
        if ($from -ne '' -and -not (Test-DateKey $from)) { throw "price start date '$from' is not a valid date" }
        $rate = 0.0
        if (-not [double]::TryParse([string]$item.Rate, [Globalization.NumberStyles]::Float, $Inv, [ref]$rate) -or
            $rate -lt 0 -or $rate -gt 1e6) { throw "price '$($item.Rate)' is not a valid number" }
        $list += @{ From = $from; Rate = $rate }
    }
    if ($list.Count -gt 100) { throw 'too many prices (100 at most)' }
    $sorted = @($list | Sort-Object { $_.From })
    for ($i = 1; $i -lt $sorted.Count; $i++) {
        if ($sorted[$i].From -eq $sorted[$i - 1].From) { throw "two prices start on the same day ($($sorted[$i].From))" }
    }
    $sorted
}

function Read-Config {
    $cfg = @{}
    foreach ($k in $DefaultConfig.Keys) { $cfg[$k] = $DefaultConfig[$k] }
    $cfg.Prices = @()
    $json = $null
    if (Test-Path $ConfigPath) {
        try {
            $json = [IO.File]::ReadAllText($ConfigPath) | ConvertFrom-Json
            foreach ($k in $DefaultConfig.Keys) {
                if ($null -ne $json.$k) { $cfg[$k] = $json.$k }
            }
        } catch { Write-Log "config.json could not be read, using defaults: $_" }
    }
    foreach ($k in $NumericKeys) {
        try { $cfg[$k] = [double]$cfg[$k] } catch { $cfg[$k] = [double]$DefaultConfig[$k] }
    }
    $cfg.Port = [int]$cfg.Port
    if ($cfg.SampleSeconds -lt 1) { $cfg.SampleSeconds = 1.0 }
    if ($cfg.PsuEfficiency -le 0.5 -or $cfg.PsuEfficiency -gt 1) { $cfg.PsuEfficiency = 0.88 }
    $cfg.BillCycleMonths = if ($cfg.BillCycleMonths -eq 2) { 2 } else { 1 }
    $cfg.BillCycleStart = [string]$cfg.BillCycleStart
    if ($cfg.BillCycleStart -ne '' -and -not (Test-DateKey $cfg.BillCycleStart)) {
        Write-Log "config.json: BillCycleStart '$($cfg.BillCycleStart)' is not a yyyy-MM-dd date, using calendar months"
        $cfg.BillCycleStart = ''
    }
    # The currency is shown inside the dashboard's HTML, so keep it to plain characters.
    $cfg.Currency = ([string]$cfg.Currency) -replace '[<>&"\\\x00-\x1f]', ''
    if ($cfg.Currency.Length -gt $MaxCurrencyLength) { $cfg.Currency = $cfg.Currency.Substring(0, $MaxCurrencyLength) }

    if ($json -and $null -ne $json.Prices) {
        try { $cfg.Prices = @(ConvertTo-PriceList $json.Prices) } catch { Write-Log "config.json: Prices ignored, $_" }
    } elseif ($json -and $null -ne $json.PricePerKWh) {
        # Older config files had one price for everything.
        $old = 0.0
        if ([double]::TryParse([string]$json.PricePerKWh, [Globalization.NumberStyles]::Float, $Inv, [ref]$old) -and $old -gt 0) {
            $cfg.Prices = @(@{ From = ''; Rate = $old })
        }
    }
    $cfg
}

function Get-ConfigStamp {
    if (Test-Path $ConfigPath) { (Get-Item $ConfigPath).LastWriteTimeUtc } else { [DateTime]::MinValue }
}

# Shortest text that reads back as the same number, always with '.' as the decimal point.
function JsonNum([double]$Value) { $Value.ToString('R', $Inv) }

# Writes config.json by hand (rather than ConvertTo-Json) so it stays tidy for people who edit it.
function Write-Config($Cfg) {
    $prices = @($Cfg.Prices | ForEach-Object { '    { "From": "' + $_.From + '", "Rate": ' + (JsonNum $_.Rate) + ' }' })
    $pricesJson = if ($prices.Count) { "[`r`n" + ($prices -join ",`r`n") + "`r`n  ]" } else { '[]' }
    $text = @(
        '{'
        '  "Port": ' + $Cfg.Port + ','
        '  "SampleSeconds": ' + (JsonNum $Cfg.SampleSeconds) + ','
        '  "CpuIdleWatts": ' + (JsonNum $Cfg.CpuIdleWatts) + ','
        '  "CpuMaxWatts": ' + (JsonNum $Cfg.CpuMaxWatts) + ','
        '  "OtherWatts": ' + (JsonNum $Cfg.OtherWatts) + ','
        '  "PsuEfficiency": ' + (JsonNum $Cfg.PsuEfficiency) + ','
        '  "Currency": ' + (ConvertTo-JsonString $Cfg.Currency) + ','
        '  "Prices": ' + $pricesJson + ','
        '  "BillCycleStart": "' + $Cfg.BillCycleStart + '",'
        '  "BillCycleMonths": ' + $Cfg.BillCycleMonths
        '}'
    ) -join "`r`n"
    # Same write-then-swap as daily.csv. [NullString]::Value, not $null: PowerShell would pass "".
    $tmp = "$ConfigPath.tmp"
    [IO.File]::WriteAllText($tmp, $text + "`r`n")
    if (Test-Path $ConfigPath) { [IO.File]::Replace($tmp, $ConfigPath, [NullString]::Value) } else { [IO.File]::Move($tmp, $ConfigPath) }
}

$cfg      = Read-Config
$cfgStamp = Get-ConfigStamp

# ---- daily totals -------------------------------------------------------------------------
# Keyed 'yyyy-MM-dd' (local date). Kept as seconds / Wh in memory, written as hours / kWh.

function Read-Days {
    $days = @{}
    if (Test-Path $CsvPath) {
        foreach ($line in [IO.File]::ReadAllLines($CsvPath) | Select-Object -Skip 1) {
            $p = $line.Split(',')
            if ($p.Count -lt 5) { continue }
            try {
                $days[$p[0]] = @{
                    OnSec  = [double]::Parse($p[1], $Inv) * 3600
                    CpuWh  = [double]::Parse($p[2], $Inv) * 1000
                    GpuWh  = [double]::Parse($p[3], $Inv) * 1000
                    WallWh = [double]::Parse($p[4], $Inv) * 1000
                }
            } catch { Write-Log "skipping bad line in daily.csv: $line" }
        }
    }
    $days
}

function Save-Days {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('Date,OnHours,CpuKWh,GpuKWh,WallKWh')
    foreach ($key in ($Days.Keys | Sort-Object)) {
        $d = $Days[$key]
        [void]$sb.AppendLine((@($key, (Num ($d.OnSec / 3600) 3), (Num ($d.CpuWh / 1000) 4), (Num ($d.GpuWh / 1000) 4), (Num ($d.WallWh / 1000) 4)) -join ','))
    }
    # Write a temp file and swap it in, so a crash mid-write can't leave a half-written CSV.
    $tmp = "$CsvPath.tmp"
    try {
        [IO.File]::WriteAllText($tmp, $sb.ToString())
        if (Test-Path $CsvPath) { [IO.File]::Replace($tmp, $CsvPath, [NullString]::Value) } else { [IO.File]::Move($tmp, $CsvPath) }
    } catch {
        # Usually means daily.csv is open in Excel. Totals stay in memory; we retry next save.
        Write-Log "could not save daily.csv: $_"
    }
}

$Days = Read-Days

# ---- sensors ------------------------------------------------------------------------------

$NvidiaSmi = (Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue).Source
if (-not $NvidiaSmi) { Write-Log 'nvidia-smi not found; GPU power will read as 0 W' }

# Board power reported by the NVIDIA driver, summed over all NVIDIA GPUs. $null if unavailable.
function Get-GpuWatts {
    if (-not $NvidiaSmi) { return $null }
    try {
        $total = 0.0
        $any = $false
        foreach ($line in @(& $NvidiaSmi --query-gpu=power.draw --format=csv,noheader,nounits 2>$null)) {
            $w = 0.0
            if ([double]::TryParse(([string]$line).Trim(), [Globalization.NumberStyles]::Float, $Inv, [ref]$w)) {
                $total += $w
                $any = $true
            }
        }
        if ($any) { return $total }
    } catch { }
    $null
}

# '% Processor Utility' matches Task Manager's CPU figure; the older counter is a fallback.
# NextValue() returns the average since the previous call, i.e. over the whole sample interval.
function New-CpuCounter {
    foreach ($spec in @(@('Processor Information', '% Processor Utility'), @('Processor', '% Processor Time'))) {
        try {
            $c = New-Object System.Diagnostics.PerformanceCounter($spec[0], $spec[1], '_Total')
            [void]$c.NextValue()
            return $c
        } catch { }
    }
    Write-Log 'no CPU usage counter available; CPU power will read as idle'
    $null
}

$cpuCounter = New-CpuCounter

# ---- sampling -----------------------------------------------------------------------------

$Live  = $null
$histT    = New-Object 'System.Collections.Generic.List[double]'
$histCpu  = New-Object 'System.Collections.Generic.List[double]'
$histGpu  = New-Object 'System.Collections.Generic.List[double]'
$histWall = New-Object 'System.Collections.Generic.List[double]'
$lastSampleUtc = [DateTime]::UtcNow

function Add-Sample {
    $nowUtc = [DateTime]::UtcNow
    $dt = ($nowUtc - $script:lastSampleUtc).TotalSeconds
    $script:lastSampleUtc = $nowUtc
    # A big gap means the PC was asleep (or the clock jumped): don't bill that time.
    if ($dt -le 0 -or $dt -gt $cfg.SampleSeconds * 4) { $dt = $cfg.SampleSeconds }

    $util = 0.0
    if ($cpuCounter) {
        try { $util = [Math]::Min(100.0, [Math]::Max(0.0, [double]$cpuCounter.NextValue())) } catch { }
    }
    # CPU power is not readable without a kernel driver, so estimate it linearly from usage.
    $cpuW  = $cfg.CpuIdleWatts + ($cfg.CpuMaxWatts - $cfg.CpuIdleWatts) * $util / 100
    $gpu   = Get-GpuWatts
    $gpuW  = if ($null -eq $gpu) { 0.0 } else { $gpu }
    # Components draw DC from the PSU; the wall sees that plus the PSU's conversion loss.
    $wallW = ($cpuW + $gpuW + $cfg.OtherWatts) / $cfg.PsuEfficiency

    $key = (Get-Date).ToString('yyyy-MM-dd', $Inv)
    if (-not $Days.ContainsKey($key)) { $Days[$key] = @{ OnSec = 0.0; CpuWh = 0.0; GpuWh = 0.0; WallWh = 0.0 } }
    $d = $Days[$key]
    $d.OnSec  += $dt
    $d.CpuWh  += $cpuW  * $dt / 3600
    $d.GpuWh  += $gpuW  * $dt / 3600
    $d.WallWh += $wallW * $dt / 3600

    $ms = [double][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $script:Live = @{ T = $ms; CpuW = $cpuW; GpuW = $gpuW; WallW = $wallW; CpuUtil = $util; GpuOk = ($null -ne $gpu) }
    $histT.Add($ms); $histCpu.Add($cpuW); $histGpu.Add($gpuW); $histWall.Add($wallW)
    while ($histT.Count -gt 0 -and $histT[0] -lt $ms - $HistoryMs) {
        $histT.RemoveAt(0); $histCpu.RemoveAt(0); $histGpu.RemoveAt(0); $histWall.RemoveAt(0)
    }
}

# ---- dashboard server ---------------------------------------------------------------------

function ConvertTo-JsonArray($List, [int]$Decimals) {
    $parts = New-Object 'string[]' $List.Count
    for ($i = 0; $i -lt $List.Count; $i++) { $parts[$i] = Num $List[$i] $Decimals }
    '[' + ($parts -join ',') + ']'
}

function ConvertTo-JsonString([string]$Text) { '"' + $Text.Replace('\', '\\').Replace('"', '\"') + '"' }

function Get-LiveJson {
    $now = 'null'
    if ($Live) {
        $gpuOk = if ($Live.GpuOk) { 'true' } else { 'false' }
        $now = '{"t":' + (Num $Live.T 0) + ',"cpuW":' + (Num $Live.CpuW 1) + ',"gpuW":' + (Num $Live.GpuW 1) +
               ',"wallW":' + (Num $Live.WallW 1) + ',"cpuUtil":' + (Num $Live.CpuUtil 1) + ',"gpuOk":' + $gpuOk + '}'
    }
    $config = '{"sampleSeconds":' + (Num $cfg.SampleSeconds 0) + ',"cpuIdleWatts":' + (Num $cfg.CpuIdleWatts 1) +
              ',"cpuMaxWatts":' + (Num $cfg.CpuMaxWatts 1) + ',"otherWatts":' + (Num $cfg.OtherWatts 1) +
              ',"psuEfficiency":' + (Num $cfg.PsuEfficiency 3) +
              ',"currency":' + (ConvertTo-JsonString $cfg.Currency) +
              ',"prices":[' + (@($cfg.Prices | ForEach-Object { '{"from":"' + $_.From + '","rate":' + (JsonNum $_.Rate) + '}' }) -join ',') + ']' +
              ',"billCycleStart":"' + $cfg.BillCycleStart + '","billCycleMonths":' + $cfg.BillCycleMonths + '}'
    $history = '{"t":' + (ConvertTo-JsonArray $histT 0) + ',"cpu":' + (ConvertTo-JsonArray $histCpu 1) +
               ',"gpu":' + (ConvertTo-JsonArray $histGpu 1) + ',"wall":' + (ConvertTo-JsonArray $histWall 1) + '}'
    $rows = foreach ($key in ($Days.Keys | Sort-Object)) {
        $d = $Days[$key]
        '["' + $key + '",' + (Num ($d.OnSec / 3600) 4) + ',' + (Num ($d.CpuWh / 1000) 5) + ',' +
            (Num ($d.GpuWh / 1000) 5) + ',' + (Num ($d.WallWh / 1000) 5) + ']'
    }
    '{"now":' + $now + ',"config":' + $config + ',"history":' + $history + ',"days":[' + (@($rows) -join ',') + ']}'
}

function Send-Response($Context, [string]$Body, [string]$ContentType, [int]$Status = 200) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($Body)
    $res = $Context.Response
    $res.StatusCode = $Status
    $res.ContentType = $ContentType
    $res.Headers['Cache-Control'] = 'no-store'
    $res.ContentLength64 = $bytes.Length
    $res.OutputStream.Write($bytes, 0, $bytes.Length)
    $res.Close()
}

function Send-Error($Context, [int]$Status, [string]$Message) {
    Send-Response $Context ('{"error":' + (ConvertTo-JsonString $Message) + '}') 'application/json; charset=utf-8' $Status
}

# POST /api/settings from the dashboard's Settings dialog: price list, currency and bill period.
#
# "Localhost only" does not mean "only our page": any website open in the browser can send
# requests to localhost. Two checks keep other sites from changing settings:
#   - the body must be sent as application/json. A browser won't let another site send that
#     without first asking this server's permission (a CORS preflight), which we never give;
#   - if the browser says where the request came from (Origin), it must be this dashboard.
function Save-Settings($Context) {
    $req = $Context.Request
    if ($req.HttpMethod -ne 'POST') { Send-Error $Context 405 'use POST'; return }
    if (-not ([string]$req.ContentType).StartsWith('application/json')) { Send-Error $Context 415 'send JSON'; return }
    $origin = $req.Headers['Origin']
    if ($origin -and $origin -ne "http://localhost:$($cfg.Port)") { Send-Error $Context 403 'not allowed from this page'; return }
    if ($req.ContentLength64 -gt 65536) { Send-Error $Context 413 'too large'; return }

    try {
        $reader = New-Object IO.StreamReader($req.InputStream, [Text.Encoding]::UTF8)
        $in = $reader.ReadToEnd() | ConvertFrom-Json
        $reader.Close()
    } catch { Send-Error $Context 400 'could not read the settings sent'; return }

    try {
        $currency = [string]$in.currency
        if ($currency.Length -gt $MaxCurrencyLength) { throw "currency is longer than $MaxCurrencyLength characters" }
        if ($currency -match '[<>&"\\\x00-\x1f]') { throw 'currency can''t contain < > & " or \' }
        $start = [string]$in.billCycleStart
        if ($start -ne '' -and -not (Test-DateKey $start)) { throw "bill start date '$start' is not a valid date" }
        $months = [string]$in.billCycleMonths
        if ($months -ne '1' -and $months -ne '2') { throw 'bill period must be 1 or 2 months' }
        $prices = @(ConvertTo-PriceList $in.prices)
    } catch { Send-Error $Context 400 "$($_.Exception.Message)"; return }

    $new = $cfg.Clone()
    $new.Currency = $currency
    $new.BillCycleStart = $start
    $new.BillCycleMonths = [int]$months
    $new.Prices = $prices
    try { Write-Config $new } catch {
        Write-Log "could not save config.json: $_"
        Send-Error $Context 500 'could not save config.json (is it open in another program?)'
        return
    }
    $script:cfg = Read-Config
    $script:cfgStamp = Get-ConfigStamp
    Write-Log 'settings saved from the dashboard'
    Send-Response $Context '{"ok":true}' 'application/json; charset=utf-8'
}

function Invoke-Request($Context) {
    try {
        switch ($Context.Request.Url.AbsolutePath) {
            '/'             { Send-Response $Context ([IO.File]::ReadAllText((Join-Path $Root 'dashboard.html'))) 'text/html; charset=utf-8' }
            '/api/live'     { Send-Response $Context (Get-LiveJson) 'application/json; charset=utf-8' }
            '/api/settings' { Save-Settings $Context }
            default         { Send-Response $Context 'Not found' 'text/plain; charset=utf-8' 404 }
        }
    } catch {
        Write-Log "request failed: $_"
        try { $Context.Response.Abort() } catch { }
    }
}

function Start-Server {
    try {
        $l = New-Object System.Net.HttpListener
        $l.Prefixes.Add("http://localhost:$($cfg.Port)/")
        $l.Start()
        return $l
    } catch {
        Write-Log "dashboard could not start on port $($cfg.Port) (logging continues without it): $_"
        return $null
    }
}

# ---- main loop ----------------------------------------------------------------------------
# One thread: wait up to 250 ms for a dashboard request, then take a sample / save if due.

$listener = Start-Server
$pending  = if ($listener) { $listener.GetContextAsync() } else { $null }
$nextSampleUtc = [DateTime]::UtcNow.AddSeconds($cfg.SampleSeconds)
$nextSaveUtc   = [DateTime]::UtcNow.AddSeconds($SaveEverySeconds)
Write-Log "started (dashboard: http://localhost:$($cfg.Port)/)"

try {
    while (-not $stopEvent.WaitOne(0)) {
        if ($pending) {
            try {
                if ($pending.Wait(250)) {
                    $context = $pending.Result
                    $pending = $listener.GetContextAsync()
                    Invoke-Request $context
                }
            } catch {
                Write-Log "dashboard stopped after a listener error (logging continues): $_"
                $pending = $null
            }
        } else {
            Start-Sleep -Milliseconds 250
        }

        $nowUtc = [DateTime]::UtcNow
        if ($nowUtc -ge $nextSampleUtc) {
            try { Add-Sample } catch { Write-Log "sample failed: $_" }
            $nextSampleUtc = $nowUtc.AddSeconds($cfg.SampleSeconds)
        }
        if ($nowUtc -ge $nextSaveUtc) {
            Save-Days
            $stamp = Get-ConfigStamp
            if ($stamp -ne $cfgStamp) {
                $cfg = Read-Config
                $cfgStamp = $stamp
                Write-Log 'config.json reloaded'
            }
            $nextSaveUtc = $nowUtc.AddSeconds($SaveEverySeconds)
        }
    }
} finally {
    Save-Days
    if ($listener) { try { $listener.Close() } catch { } }
    Write-Log 'stopped'
    $mutex.ReleaseMutex()
}
