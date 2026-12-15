<#
  Power usage logger.

  Every few seconds it reads GPU power from the NVIDIA or AMD driver, estimates CPU
  power from CPU usage, adds an allowance for the rest of the system, PSU losses and
  (optionally) the monitor, and accumulates energy per day and per hour into data\.
  It also notices when you're away from the keyboard, warns you when the bill is heading over
  your budget, records how long each game in your games folders runs (games.ps1), and serves
  the live dashboard at http://localhost:<Port>/ (this PC only).

  Started by the desktop app or by the browser-only install.ps1 launcher.
  Settings live in config.json; edits are picked up within ~30 seconds (except Port,
  which needs a restart). All settings but Port can also be changed from the dashboard.
#>

$ErrorActionPreference = 'Stop'

$Root = $PSScriptRoot
. (Join-Path $Root 'core.ps1')
. (Join-Path $Root 'games.ps1')

$DataHome   = Get-DataHome   # settings and history; the file paths are set once it's ready below

$HistoryMs        = 30 * 60 * 1000  # live history kept for the dashboard chart
$SaveEverySeconds = 30              # most that is lost if the PC loses power
$HourlyDaysSent   = 70              # hourly totals sent to the dashboard (covers a 2-month bill)
$AppDaysKept      = 400             # per-app totals kept in apps.csv
$GameRescanMinutes = 30             # full rescan of the games folders; changes are noticed sooner

function Write-Log([string]$Message) {
    try {
        # Keep one previous log rather than deleting it, so the history survives a noisy day.
        if ((Test-Path $LogPath) -and (Get-Item $LogPath).Length -gt 1MB) { Move-Item $LogPath $OldLogPath -Force }
        Add-Content -Path $LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', $Inv), $Message)
    } catch { }
}

# Logs a problem the first time it happens, not on every retry, so one stuck error can't
# flood the log. Clear-Problem logs when it goes away.
$Problems = @{}
function Write-Problem([string]$Key, [string]$Message) {
    if (-not $Problems[$Key]) { $Problems[$Key] = $true; Write-Log $Message }
}
function Clear-Problem([string]$Key, [string]$Message) {
    if ($Problems[$Key]) { $Problems[$Key] = $false; Write-Log $Message }
}

# ---- single instance --------------------------------------------------------------------

$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\PowerUsageLogger', [ref]$createdNew)
if (-not $createdNew) { exit }

# uninstall.ps1 sets this to ask for a clean stop, so today's totals get saved first.
$stopEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::ManualReset, 'Local\PowerUsageLoggerStop')
[void]$stopEvent.Reset()

# ---- data folder ----------------------------------------------------------------------------
# Only now, as the one running copy, bring over settings and history from the app folder (where
# older versions kept them). Nothing may write to the data folder before this, or a half-made
# data\ would stop the real one being copied.

$copied = @()
$copyError = $null
try { $copied = @(Copy-LegacyData $Root $DataHome) } catch { $copyError = $_ }
# If the copy failed, keep using the old folder for now rather than starting an empty history.
# The copy is tried again at the next start.
if ($copyError) { $DataHome = $Root }

$DataDir    = Join-Path $DataHome 'data'
$CsvPath    = Join-Path $DataDir 'daily.csv'
$HourlyPath = Join-Path $DataDir 'hourly.csv'
$GamesPath  = Join-Path $DataDir 'game-sessions.csv'
$AppsPath   = Join-Path $DataDir 'apps.csv'
$AlertsPath = Join-Path $DataDir 'alerts.txt'
$LogPath    = Join-Path $DataDir 'logger.log'
$OldLogPath = Join-Path $DataDir 'logger.old.log'
$ConfigPath = Join-Path $DataHome 'config.json'

New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
if ($copied.Count) { Write-Log "copied $($copied -join ' and ') from $Root to $DataHome (the originals are still there)" }
if ($copyError) { Write-Log "could not copy settings and history to $(Get-DataHome), using them where they are for now: $copyError" }

# A first run starts from the example settings, so there's a config.json to edit.
$ExampleConfig = Join-Path $Root 'config.example.json'
if (-not (Test-Path $ConfigPath) -and (Test-Path $ExampleConfig)) { Copy-Item $ExampleConfig $ConfigPath }

# ---- config -------------------------------------------------------------------------------

$DefaultConfig = [ordered]@{
    Port            = 47800
    SampleSeconds   = 5
    CpuIdleWatts    = 25
    CpuMaxWatts     = 88
    OtherWatts      = 40
    PsuEfficiency   = 0.88
    MonitorWatts    = 0     # counted while you're at the PC (not idle); 0 = leave the monitor out
    IdleMinutes     = 10    # no keyboard/mouse input for this long = idle
    Currency        = ''
    BillCycleStart  = ''    # start date of any bill period ('' = calendar months)
    BillCycleMonths = 1     # 1 = monthly bills, 2 = every two months
    Budget          = 0     # per bill period; 0 = no budget alerts
    Co2KgPerKWh     = 0     # grid emission factor; 0 = don't show CO2
    Theme           = 'auto'  # dashboard colours: auto (follows Windows), sand, sage or midnight
    GpuAwakeAlert   = $true   # notify when the graphics card stays busy while you're away
    TrackApps       = $true   # share the power out between the apps using it (apps.csv)
}
$Themes = @('auto', 'sand', 'sage', 'midnight')
# Prices and Parts are lists (see core.ps1), and so are GamesFolders, GameLaunchers and
# GamesIgnored (see games.ps1). They're kept separately because they're not single values.
$NumericKeys = @('Port', 'SampleSeconds', 'CpuIdleWatts', 'CpuMaxWatts', 'OtherWatts', 'PsuEfficiency',
                 'MonitorWatts', 'IdleMinutes', 'BillCycleMonths', 'Budget', 'Co2KgPerKWh')
$MaxCurrencyLength = 10

function Read-Config {
    $cfg = @{}
    foreach ($k in $DefaultConfig.Keys) { $cfg[$k] = $DefaultConfig[$k] }
    $cfg.Prices = @()
    $cfg.Parts = @()
    $cfg.GamesFolders = @()
    $cfg.GameLaunchers = @($GameLaunchers.Keys)   # every launcher, unless config.json says otherwise
    $cfg.GamesIgnored = @()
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
    if ($cfg.MonitorWatts -lt 0 -or $cfg.MonitorWatts -gt 1000) { $cfg.MonitorWatts = 0.0 }
    if ($cfg.IdleMinutes -lt 1 -or $cfg.IdleMinutes -gt 1440) { $cfg.IdleMinutes = 10.0 }
    if ($cfg.Budget -lt 0) { $cfg.Budget = 0.0 }
    if ($cfg.Co2KgPerKWh -lt 0 -or $cfg.Co2KgPerKWh -gt 5) { $cfg.Co2KgPerKWh = 0.0 }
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
            $cfg.Prices = @(@{ From = ''; Rate = $old; Bands = @() })
        }
    }
    if ($json -and $null -ne $json.Parts) {
        try { $cfg.Parts = @(ConvertTo-PartList $json.Parts) } catch { Write-Log "config.json: Parts ignored, $_" }
    }
    # Kept as written (e.g. '%USERPROFILE%\Saved Games'); games.ps1 expands it when scanning.
    if ($json -and $null -ne $json.GamesFolders) {
        $cfg.GamesFolders = @(@($json.GamesFolders) | Where-Object { $_ -is [string] -and $_.Trim() } | ForEach-Object { $_.Trim() })
    }
    if ($json -and $null -ne $json.GameLaunchers) {
        $on = @(@($json.GameLaunchers) | ForEach-Object { ([string]$_).ToLowerInvariant() })
        $cfg.GameLaunchers = @($GameLaunchers.Keys | Where-Object { $on -contains $_ })
    }
    if ($json -and $null -ne $json.GamesIgnored) {
        try { $cfg.GamesIgnored = @(ConvertTo-GameNameList $json.GamesIgnored) } catch { Write-Log "config.json: GamesIgnored ignored, $_" }
    }
    $cfg.Theme = ([string]$cfg.Theme).ToLowerInvariant()
    if ($Themes -notcontains $cfg.Theme) { $cfg.Theme = 'auto' }
    # Only false (or "false") turns it off; [string]$false is "False".
    $cfg.GpuAwakeAlert = [string]$cfg.GpuAwakeAlert -ne 'false'
    $cfg.TrackApps = [string]$cfg.TrackApps -ne 'false'
    $cfg
}

# Everything that decides which games are tracked, to notice when it changes.
function Get-GamesConfigKey($Cfg) {
    ($Cfg.GamesFolders -join '|') + '#' + ($Cfg.GameLaunchers -join '|') + '#' + ($Cfg.GamesIgnored -join '|')
}

function Get-ConfigStamp {
    if (Test-Path $ConfigPath) { (Get-Item $ConfigPath).LastWriteTimeUtc } else { [DateTime]::MinValue }
}

# Write a temp file and swap it in, so a crash mid-write can't leave a half-written file.
# [NullString]::Value, not $null: PowerShell would pass "" as the backup path, which fails.
function Write-FileSafely([string]$Path, [string]$Text) {
    $tmp = "$Path.tmp"
    [IO.File]::WriteAllText($tmp, $Text)
    if (Test-Path $Path) { [IO.File]::Replace($tmp, $Path, [NullString]::Value) } else { [IO.File]::Move($tmp, $Path) }
}

# Writes config.json by hand (rather than ConvertTo-Json) so it stays tidy for people who edit it.
function Write-Config($Cfg) {
    $prices = @($Cfg.Prices | ForEach-Object {
        $bands = @(@($_.Bands) | Where-Object { $null -ne $_ } | ForEach-Object { '{ "From": ' + $_.From + ', "To": ' + $_.To + ', "Rate": ' + (JsonNum $_.Rate) + ' }' })
        '    { "From": "' + $_.From + '", "Rate": ' + (JsonNum $_.Rate) + $(if ($bands.Count) { ', "Bands": [' + ($bands -join ', ') + ']' }) + ' }'
    })
    $pricesJson = if ($prices.Count) { "[`r`n" + ($prices -join ",`r`n") + "`r`n  ]" } else { '[]' }
    $parts = @($Cfg.Parts | ForEach-Object { '    { "Name": ' + (ConvertTo-JsonString $_.Name) + ', "Watts": ' + (JsonNum $_.Watts) + ' }' })
    $partsJson = if ($parts.Count) { "[`r`n" + ($parts -join ",`r`n") + "`r`n  ]" } else { '[]' }
    $lines = @('{', ('  "Port": ' + $Cfg.Port + ','))
    foreach ($k in @('SampleSeconds', 'CpuIdleWatts', 'CpuMaxWatts', 'OtherWatts', 'PsuEfficiency', 'MonitorWatts', 'IdleMinutes')) {
        $lines += '  "' + $k + '": ' + (JsonNum $Cfg[$k]) + ','
    }
    $lines += @(
        '  "Parts": ' + $partsJson + ','
        '  "Currency": ' + (ConvertTo-JsonString $Cfg.Currency) + ','
        '  "Prices": ' + $pricesJson + ','
        '  "BillCycleStart": "' + $Cfg.BillCycleStart + '",'
        '  "BillCycleMonths": ' + $Cfg.BillCycleMonths + ','
        '  "Budget": ' + (JsonNum $Cfg.Budget) + ','
        '  "Co2KgPerKWh": ' + (JsonNum $Cfg.Co2KgPerKWh) + ','
        '  "Theme": "' + $Cfg.Theme + '",'
        '  "GpuAwakeAlert": ' + $(if ($Cfg.GpuAwakeAlert) { 'true' } else { 'false' }) + ','
        '  "TrackApps": ' + $(if ($Cfg.TrackApps) { 'true' } else { 'false' }) + ','
        '  "GamesFolders": [' + (@($Cfg.GamesFolders | ForEach-Object { ConvertTo-JsonString $_ }) -join ', ') + '],'
        '  "GameLaunchers": [' + (@($Cfg.GameLaunchers | ForEach-Object { '"' + $_ + '"' }) -join ', ') + '],'
        '  "GamesIgnored": [' + (@($Cfg.GamesIgnored | ForEach-Object { ConvertTo-JsonString $_ }) -join ', ') + ']'
        '}'
    )
    Write-FileSafely $ConfigPath (($lines -join "`r`n") + "`r`n")
}

$cfg      = Read-Config
$cfgStamp = Get-ConfigStamp

# ---- data files ---------------------------------------------------------------------------

# Loads a data file. If a newer .tmp file is lying next to it, the last save was interrupted
# after writing the new totals but before swapping them in, so use those instead, as long as
# the .tmp file reads cleanly and isn't missing rows.
function Read-DataFile([string]$Path, [scriptblock]$Parse) {
    $name = Split-Path $Path -Leaf
    $main = @{ Rows = @{}; Bad = @() }
    if (Test-Path $Path) {
        $main = & $Parse ([IO.File]::ReadAllLines($Path))
        foreach ($line in $main.Bad) { Write-Log "skipping bad line in ${name}: $line" }
    }
    $tmpPath = "$Path.tmp"
    if (Test-Path $tmpPath) {
        try {
            $newer = -not (Test-Path $Path) -or (Get-Item $tmpPath).LastWriteTimeUtc -gt (Get-Item $Path).LastWriteTimeUtc
            $tmp = & $Parse ([IO.File]::ReadAllLines($tmpPath))
            if ($newer -and $tmp.Bad.Count -eq 0 -and $tmp.Rows.Count -ge $main.Rows.Count) {
                Write-Log "recovered newer totals from $name.tmp (the last save didn't finish)"
                return $tmp.Rows
            }
        } catch { Write-Log "could not read ${name}.tmp: $_" }
    }
    $main.Rows
}

function Save-DataFile([string]$Path, [string]$Text) {
    $name = Split-Path $Path -Leaf
    try {
        Write-FileSafely $Path $Text
        Clear-Problem "save:$name" "$name saved again"
    } catch {
        # Usually means the file is open in Excel. Totals stay in memory; we retry next save.
        Write-Problem "save:$name" "could not save $name (retrying every $SaveEverySeconds s, totals are kept in memory): $_"
    }
}

function Save-All {
    Save-DataFile $CsvPath (Format-DailyCsv $Days)
    Save-DataFile $HourlyPath (Format-HourlyCsv $Hours)
    # No file until a game has been played, for people who don't use game tracking.
    if ($GameSessions.Count -or (Test-Path $GamesPath)) { Save-DataFile $GamesPath (Format-GameSessionsCsv $GameSessions) }
    if ($Apps.Count -or (Test-Path $AppsPath)) {
        $today = Get-Date
        Save-DataFile $AppsPath (Format-AppsCsv $Apps (ConvertTo-DateKey $today) (ConvertTo-DateKey $today.AddDays(-$AppDaysKept)))
    }
}

$Days  = Read-DataFile $CsvPath ${function:ConvertFrom-DailyCsv}
$Hours = Read-DataFile $HourlyPath ${function:ConvertFrom-HourlyCsv}
$GameSessions = Read-DataFile $GamesPath ${function:ConvertFrom-GameSessionsCsv}
$LastSession  = Get-LastSessions $GameSessions
$Apps = Read-DataFile $AppsPath ${function:ConvertFrom-AppsCsv}

# ---- sensors ------------------------------------------------------------------------------

$NvidiaSmi = (Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue).Source

# AMD graphics cards, through the driver's own library (atiadlxx.dll, installed with every
# Radeon driver; nothing else to install). Each separate graphics card that reports its power
# is read; integrated Radeon graphics is skipped, because its power is part of the processor's,
# which is already estimated. NEW AND UNTESTED ON REAL AMD CARDS: the log lists what was found,
# so a report can say what the driver gave.
$AmdOk = $false
if (Test-Path (Join-Path $env:SystemRoot 'System32\atiadlxx.dll')) {
    try {
        Add-Type -Namespace PowerUsage -Name Adl -MemberDefinition @'
public delegate IntPtr MallocCallback(int size);
[DllImport("atiadlxx.dll")] static extern int ADL2_Main_Control_Create(MallocCallback callback, int connectedOnly, out IntPtr context);
[DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_NumberOfAdapters_Get(IntPtr context, out int count);
[DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_AdapterInfo_Get(IntPtr context, IntPtr info, int size);
[DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_ASICFamilyType_Get(IntPtr context, int adapter, out int types, out int valid);
[DllImport("atiadlxx.dll")] static extern int ADL2_New_QueryPMLogData_Get(IntPtr context, int adapter, IntPtr output);
static readonly MallocCallback alloc = size => Marshal.AllocHGlobal(size);   // kept alive for the driver
static IntPtr context;
static readonly IntPtr log = Marshal.AllocHGlobal(4 + 256 * 8);   // ADLPMLogDataOutput: size, then 256 x { supported, value }
const int AdapterInfoSize = 1572, AsicPower = 23, GfxActivity = 19, Integrated = 2;
public static System.Collections.Generic.List<int> Cards = new System.Collections.Generic.List<int>();

// Finds the cards to read. Returns one line per AMD adapter, for the log.
public static string[] Init() {
    var notes = new System.Collections.Generic.List<string>();
    int count;
    if (ADL2_Main_Control_Create(alloc, 1, out context) != 0) return new[] { "AMD driver library didn't start" };
    if (ADL2_Adapter_NumberOfAdapters_Get(context, out count) != 0 || count <= 0) return new[] { "AMD driver reports no adapters" };
    IntPtr info = Marshal.AllocHGlobal(AdapterInfoSize * count);
    try {
        if (ADL2_Adapter_AdapterInfo_Get(context, info, AdapterInfoSize * count) != 0) return new[] { "AMD adapter list unavailable" };
        var buses = new System.Collections.Generic.HashSet<int>();
        for (int i = 0; i < count; i++) {
            IntPtr a = info + i * AdapterInfoSize;
            int index = Marshal.ReadInt32(a, 4), bus = Marshal.ReadInt32(a, 264), vendor = Marshal.ReadInt32(a, 276);
            string name = Marshal.PtrToStringAnsi(a + 280);
            // Each card is listed once per display output: read it once.
            if ((vendor != 1002 && vendor != 0x1002) || !buses.Add(bus)) continue;
            int types, valid;
            if (ADL2_Adapter_ASICFamilyType_Get(context, index, out types, out valid) == 0 && (types & valid & Integrated) != 0) {
                notes.Add(name + ": integrated graphics, counted with the processor");
                continue;
            }
            int[] r = Read(index);
            if (r == null) { notes.Add(name + ": the driver gives no power reading (it may be too old, or the card too old)"); continue; }
            Cards.Add(index);
            notes.Add(name + ": reading power, now " + r[0] + " W" + (r[1] >= 0 ? ", " + r[1] + "% busy" : ""));
        }
    } finally { Marshal.FreeHGlobal(info); }
    if (notes.Count == 0) notes.Add("no AMD graphics found");
    return notes.ToArray();
}

// { watts, busy % or -1 }, or null if the card gives no power reading.
public static int[] Read(int adapter) {
    if (ADL2_New_QueryPMLogData_Get(context, adapter, log) != 0) return null;
    if (Marshal.ReadInt32(log, 4 + AsicPower * 8) == 0) return null;
    int watts = Marshal.ReadInt32(log, 4 + AsicPower * 8 + 4);
    int busy = Marshal.ReadInt32(log, 4 + GfxActivity * 8) != 0 ? Marshal.ReadInt32(log, 4 + GfxActivity * 8 + 4) : -1;
    return new[] { watts, busy };
}
'@
        foreach ($note in [PowerUsage.Adl]::Init()) { Write-Log "AMD graphics: $note" }
        $AmdOk = [PowerUsage.Adl]::Cards.Count -gt 0
    } catch { Write-Log "AMD graphics: couldn't read the driver: $_" }
}
if (-not $NvidiaSmi -and -not $AmdOk) { Write-Log 'no NVIDIA or AMD graphics card to read; GPU power will read as 0 W' }

# Graphics card power at the board, summed over every card read (NVIDIA through nvidia-smi, AMD
# through its driver), and how busy the busiest one is (%):
# @{ Watts; Util ($null if not reported); Source ('nvidia', 'amd' or 'nvidia+amd') }. $null if none.
function Get-GpuReading {
    $total = 0.0; $util = $null; $sources = @()
    if ($NvidiaSmi) {
        try {
            $any = $false
            foreach ($line in @(& $NvidiaSmi --query-gpu=power.draw,utilization.gpu --format=csv,noheader,nounits 2>$null)) {
                $parts = ([string]$line).Split(',')
                $w = 0.0; $u = 0.0
                if ([double]::TryParse($parts[0].Trim(), [Globalization.NumberStyles]::Float, $Inv, [ref]$w)) {
                    $total += $w
                    $any = $true
                }
                if ($parts.Count -gt 1 -and [double]::TryParse($parts[1].Trim(), [Globalization.NumberStyles]::Float, $Inv, [ref]$u)) {
                    if ($null -eq $util -or $u -gt $util) { $util = $u }
                }
            }
            if ($any) { $sources += 'nvidia' }
        } catch { }
    }
    if ($AmdOk) {
        try {
            $any = $false
            foreach ($card in [PowerUsage.Adl]::Cards) {
                $r = [PowerUsage.Adl]::Read($card)
                if (-not $r) { continue }
                $total += $r[0]
                $any = $true
                if ($r[1] -ge 0 -and ($null -eq $util -or $r[1] -gt $util)) { $util = [double]$r[1] }
            }
            if ($any) { $sources += 'amd' }
        } catch { }
    }
    if (-not $sources.Count) { return $null }
    @{ Watts = $total; Util = $util; Source = ($sources -join '+') }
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

# The busiest processor core's use (%) since the last call, for telling whether a game is held
# back by the processor: games lean on one main thread, which the total hides. Read only while
# a game runs; $null on the first call after a pause, which has nothing recent to compare with.
$CoreCategory = $null; $CoreCounterName = $null
foreach ($spec in @(@('Processor Information', '% Processor Utility'), @('Processor', '% Processor Time'))) {
    try {
        $c = New-Object Diagnostics.PerformanceCounterCategory $spec[0]
        if ($c.ReadCategory().Contains($spec[1])) { $CoreCategory = $c; $CoreCounterName = $spec[1]; break }
    } catch { }
}
if (-not $CoreCategory) { Write-Log 'no per-core CPU counters; games will not show what limits them' }
$PrevCoreRead = $null; $PrevCoreUtc = [DateTime]::MinValue

function Get-TopCoreUtil {
    if (-not $CoreCategory) { return $null }
    $read = $CoreCategory.ReadCategory()[$CoreCounterName]
    $nowUtc = [DateTime]::UtcNow
    $prev = $script:PrevCoreRead
    $fresh = $prev -and ($nowUtc - $script:PrevCoreUtc).TotalSeconds -le $cfg.SampleSeconds * 3
    $script:PrevCoreRead = $read; $script:PrevCoreUtc = $nowUtc
    if (-not $fresh) { return $null }
    $top = 0.0
    foreach ($inst in @($read.Keys)) {
        if ($inst -like '*_Total' -or -not $prev.Contains($inst)) { continue }
        $v = [Diagnostics.CounterSample]::Calculate($prev[$inst].Sample, $read[$inst].Sample)
        if ($v -gt $top) { $top = $v }
    }
    [Math]::Min(100.0, $top)
}

# Seconds since the last keyboard or mouse input in this Windows session (GetLastInputInfo).
# Compiled once at startup; if that fails, idle detection is simply off.
$IdleTimerOk = $false
try {
    Add-Type -Namespace PowerUsage -Name UserInput -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)]
public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
[DllImport("user32.dll")]
static extern bool GetLastInputInfo(ref LASTINPUTINFO info);
public static double IdleSeconds() {
    var info = new LASTINPUTINFO();
    info.cbSize = (uint)Marshal.SizeOf(info);
    if (!GetLastInputInfo(ref info)) return 0;
    return unchecked((uint)Environment.TickCount - info.dwTime) / 1000.0;
}
'@
    $IdleTimerOk = $true
} catch { Write-Log "idle detection unavailable: $_" }

function Get-IdleSeconds {
    if (-not $IdleTimerOk) { return 0.0 }
    try { [PowerUsage.UserInput]::IdleSeconds() } catch { 0.0 }
}

# After how many minutes Windows puts the PC to sleep when plugged in (the active power plan's
# "sleep after" setting), read through the power API: 0 = never, $null = unknown.
$SleepReadOk = $false
try {
    Add-Type -Namespace PowerUsage -Name PowerPlan -MemberDefinition @'
[DllImport("powrprof.dll")]
static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr scheme);
[DllImport("powrprof.dll")]
static extern uint PowerReadACValueIndex(IntPtr root, IntPtr scheme, ref Guid subgroup, ref Guid setting, out uint value);
[DllImport("kernel32.dll")]
static extern IntPtr LocalFree(IntPtr mem);
public static long SleepAfterSeconds() {
    IntPtr scheme;
    if (PowerGetActiveScheme(IntPtr.Zero, out scheme) != 0) return -1;
    try {
        Guid sleep = new Guid("238c9fa8-0aad-41ed-83f4-97be242c8f20");
        Guid standbyIdle = new Guid("29f6c1db-86da-48c5-9fdb-f2b67b1f44da");
        uint value;
        if (PowerReadACValueIndex(IntPtr.Zero, scheme, ref sleep, ref standbyIdle, out value) != 0) return -1;
        return value;
    } finally { LocalFree(scheme); }
}
'@
    $SleepReadOk = $true
} catch { Write-Log "sleep setting unavailable: $_" }

function Get-SleepAfterMinutes {
    if (-not $SleepReadOk) { return $null }
    try {
        $s = [PowerUsage.PowerPlan]::SleepAfterSeconds()
        if ($s -lt 0) { $null } else { [Math]::Round($s / 60, 1) }
    } catch { $null }
}

# ---- apps ---------------------------------------------------------------------------------
# CPU time per process from the "Process" counters (every process, protected ones too) and
# GPU engine use per process from the "GPU Engine" counters (Windows 10 1709 and later, any
# graphics card). Each read takes a few milliseconds. Processes are grouped into apps by their
# description ("Google Chrome"), or their name when they have none.

$ProcCounters = $null; $GpuCounters = $null
try { $ProcCounters = New-Object Diagnostics.PerformanceCounterCategory 'Process'; [void]$ProcCounters.ReadCategory() } catch { $ProcCounters = $null; Write-Log "per-app CPU use unavailable: $_" }
try { $GpuCounters = New-Object Diagnostics.PerformanceCounterCategory 'GPU Engine'; [void]$GpuCounters.ReadCategory() } catch { $GpuCounters = $null; Write-Log "per-app GPU use unavailable: $_" }
$PrevProcTicks = @{}      # process id -> CPU time at the last read
$PrevGpuUse = $null       # the last read of 'Utilization Percentage'
$AppLabels = @{}          # process name -> app name
$AppsNow = @{}            # app -> @{ Cpu; Gpu } watts, smoothed, for the dashboard

function Get-AppLabel([string]$Name, [int]$ProcId) {
    if ($AppLabels.ContainsKey($Name)) { return $AppLabels[$Name] }
    $label = $Name
    # ImagePath is set up in the games section below, before the first sample is taken.
    if ($ProcPathOk) {
        try {
            $path = [PowerUsage.Processes]::ImagePath($ProcId)
            if ($path) {
                $desc = [Diagnostics.FileVersionInfo]::GetVersionInfo($path).FileDescription
                if ($desc -and $desc.Trim()) { $label = $desc }
            }
        } catch { }   # gone already: keep the process name
    }
    if ($label -ceq $label.ToLowerInvariant() -and $label.Length) { $label = $label.Substring(0, 1).ToUpperInvariant() + $label.Substring(1) }
    $label = ConvertTo-AppName $label
    $AppLabels[$Name] = $label
    $label
}

# CPU and GPU use per app since the last call: @{ Cpu = @{ app = ticks }; Gpu = @{ app = % } }.
function Get-AppUse {
    $cpu = @{}; $gpu = @{}; $names = @{}
    if ($ProcCounters) {
        $data = $ProcCounters.ReadCategory()
        $ids = $data['ID Process']; $times = $data['% Processor Time']
        $seen = @{}
        foreach ($inst in @($times.Keys)) {
            if ($inst -eq '_Total' -or $inst -eq 'Idle' -or -not $ids.Contains($inst)) { continue }
            $procId = [int]$ids[$inst].RawValue
            $ticks = $times[$inst].RawValue
            $names[$procId] = $inst -replace '#\d+$', ''
            $seen[$procId] = $ticks
            if ($PrevProcTicks.ContainsKey($procId)) {
                $d = $ticks - $PrevProcTicks[$procId]
                if ($d -gt 0) { $app = Get-AppLabel $names[$procId] $procId; $cpu[$app] = [double]$cpu[$app] + $d }
            }
        }
        $script:PrevProcTicks = $seen
    }
    if ($GpuCounters) {
        $use = $GpuCounters.ReadCategory()['Utilization Percentage']
        if ($PrevGpuUse) {
            # Like Task Manager: a process's GPU use is its busiest engine.
            $byId = @{}
            foreach ($inst in @($use.Keys)) {
                if ($inst -notmatch '^pid_(\d+)_' -or -not $PrevGpuUse.Contains($inst)) { continue }
                $v = [Diagnostics.CounterSample]::Calculate($PrevGpuUse[$inst].Sample, $use[$inst].Sample)
                $procId = [int]$Matches[1]
                if ($v -gt [double]$byId[$procId]) { $byId[$procId] = $v }
            }
            foreach ($procId in @($byId.Keys)) {
                if (-not $names.ContainsKey($procId)) { continue }
                $app = Get-AppLabel $names[$procId] $procId
                $gpu[$app] = [double]$gpu[$app] + $byId[$procId]
            }
        }
        $script:PrevGpuUse = $use
    }
    @{ Cpu = $cpu; Gpu = $gpu }
}

# Shares this reading's power above idle between the apps, at the wall (so with the power
# supply's loss), and keeps a smoothed "right now" per app.
function Add-AppSample([string]$DateKey, [double]$CpuW, $Gpu, [double]$Seconds) {
    if (-not $cfg.TrackApps) { $script:AppsNow = @{}; return }
    try {
        $use = Get-AppUse
        $cpuExtra = [Math]::Max(0, $CpuW - $cfg.CpuIdleWatts) / $cfg.PsuEfficiency
        $gpuExtra = if ($null -eq $Gpu -or $null -eq $GpuFloorW) { 0.0 } else { [Math]::Max(0, $Gpu - $GpuFloorW) / $cfg.PsuEfficiency }
        $split = Split-AppPower $use.Cpu $use.Gpu $cpuExtra $gpuExtra
        Add-AppEnergy $Apps $DateKey $split $Seconds
        $now = @{}
        foreach ($app in @($split.Keys) + @($AppsNow.Keys)) {
            if ($now.ContainsKey($app)) { continue }
            $old = if ($AppsNow.ContainsKey($app)) { $AppsNow[$app] } else { @{ Cpu = 0.0; Gpu = 0.0 } }
            $new = if ($split.ContainsKey($app)) { $split[$app] } else { @{ Cpu = 0.0; Gpu = 0.0 } }
            $e = @{ Cpu = 0.6 * $old.Cpu + 0.4 * $new.Cpu; Gpu = 0.6 * $old.Gpu + 0.4 * $new.Gpu }
            if ($e.Cpu + $e.Gpu -ge 0.2) { $now[$app] = $e }
        }
        $script:AppsNow = $now
        Clear-Problem 'apps' 'per-app power working again'
    } catch { Write-Problem 'apps' "per-app power failed: $_" }
}

# /api/apps: { now: [[app, cpuW, gpuW], ...] biggest first, days: [[date, app, cpuKWh, gpuKWh], ...] }
function Get-AppsJson {
    $now = @($AppsNow.Keys | Sort-Object { -($AppsNow[$_].Cpu + $AppsNow[$_].Gpu) } | Select-Object -First 10 | ForEach-Object {
        '[' + (ConvertTo-JsonString $_) + ',' + (Num $AppsNow[$_].Cpu 1) + ',' + (Num $AppsNow[$_].Gpu 1) + ']' })
    $cutoff = ConvertTo-DateKey (Get-Date).AddDays(-$HourlyDaysSent)
    $days = foreach ($k in ($Apps.Keys | Sort-Object)) {
        if ($k.Substring(0, 10) -lt $cutoff) { continue }
        '["' + $k.Substring(0, 10) + '",' + (ConvertTo-JsonString $k.Substring(11)) + ',' + (Num ($Apps[$k].CpuWh / 1000) 5) + ',' + (Num ($Apps[$k].GpuWh / 1000) 5) + ']'
    }
    '{"tracking":' + (JsonBool $cfg.TrackApps) + ',"now":[' + ($now -join ',') + '],"days":[' + (@($days) -join ',') + ']}'
}

# ---- games --------------------------------------------------------------------------------

# Full path of a running program's exe. PowerShell's own Process.Path asks for more access than
# Windows gives for programs running as administrator (which some games do); this asks only for
# the limited "query" access, which usually works for those too. $null if Windows refuses.
$ProcPathOk = $false
try {
    Add-Type -Namespace PowerUsage -Name Processes -UsingNamespace System.Text -MemberDefinition @'
[DllImport("kernel32.dll")]
static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
static extern bool QueryFullProcessImageName(IntPtr process, int flags, StringBuilder name, ref int size);
[DllImport("kernel32.dll")]
static extern bool CloseHandle(IntPtr handle);
public static string ImagePath(int pid) {
    IntPtr h = OpenProcess(0x1000, false, pid);   // PROCESS_QUERY_LIMITED_INFORMATION
    if (h == IntPtr.Zero) return null;
    try {
        var sb = new StringBuilder(1024);
        int size = sb.Capacity;
        return QueryFullProcessImageName(h, 0, sb, ref size) ? sb.ToString() : null;
    } finally { CloseHandle(h); }
}
'@
    $ProcPathOk = $true
} catch { Write-Log "program paths unavailable, games are matched by program name only: $_" }

$GameCatalog = @{ Games = @{}; Exes = @{}; Missing = @() }
$GameStamp   = $null

# Rescans the games folders and logs what changed.
function Update-GameCatalog {
    try {
        $new = Get-GameCatalog $cfg.GamesFolders $cfg.GameLaunchers $cfg.GamesIgnored
        foreach ($f in $cfg.GamesFolders) {
            if ($new.Missing -contains $f) { Write-Problem "games:$f" "games folder not found: $f" }
            else { Clear-Problem "games:$f" "games folder found: $f" }
        }
        $before = @($GameCatalog.Games.Keys | Sort-Object) -join ', '
        $after  = @($new.Games.Keys | Sort-Object) -join ', '
        if ($after -ne $before) { Write-Log "games: $(if ($after) { $after } else { 'none found' })" }
        $script:GameCatalog = $new
        $script:GameStamp = Get-GameFoldersStamp $cfg.GamesFolders $cfg.GameLaunchers
        Clear-Problem 'games-scan' 'games folders readable again'
    } catch { Write-Problem 'games-scan' "could not scan the games folders: $_" }
}

# Games running right now. Only processes named like one of the games' programs are looked at.
function Get-RunningGames {
    if ($GameCatalog.Exes.Count -eq 0) { return @() }
    $procs = @()
    foreach ($p in [Diagnostics.Process]::GetProcesses()) {
        try {
            if ($GameCatalog.Exes.ContainsKey($p.ProcessName)) {
                $path = if ($ProcPathOk) { [PowerUsage.Processes]::ImagePath($p.Id) } else { $null }
                $procs += @{ Name = $p.ProcessName; Path = $path }
            }
        } catch { } finally { $p.Dispose() }
    }
    Find-RunningGames $GameCatalog $procs
}

Update-GameCatalog

# ---- notifications ------------------------------------------------------------------------
# Windows toast notifications, sent as Windows PowerShell (no app registration needed).
# Clicking one opens the dashboard.

$ToastAppId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'

function Show-Toast([string]$Title, [string]$Text) {
    try {
        [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
        $esc = [Security.SecurityElement]
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml("<toast activationType=`"protocol`" launch=`"http://localhost:$($cfg.Port)/`"><visual><binding template=`"ToastGeneric`">" +
            "<text>$($esc::Escape($Title))</text><text>$($esc::Escape($Text))</text></binding></visual></toast>")
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($ToastAppId).Show(
            [Windows.UI.Notifications.ToastNotification]::new($xml))
        Clear-Problem 'toast' 'notifications working again'
    } catch { Write-Problem 'toast' "could not show a notification: $_" }
}

# Budget alerts already sent, one key per line (period start | budget | kind), so a restart
# doesn't repeat them.
$SentAlerts = New-Object 'System.Collections.Generic.HashSet[string]'
if (Test-Path $AlertsPath) { foreach ($line in [IO.File]::ReadAllLines($AlertsPath)) { [void]$SentAlerts.Add($line) } }

function Invoke-BudgetCheck {
    if ($cfg.Budget -le 0) { return }
    try {
        $status = Get-PeriodStatus $Days $cfg (Get-Date) $Hours
        foreach ($alert in @(Get-BudgetAlerts $status $cfg.Budget $cfg.Currency)) {
            if (-not $SentAlerts.Add($alert.Key)) { continue }
            Add-Content -Path $AlertsPath -Value $alert.Key
            Write-Log "budget alert: $($alert.Text)"
            Show-Toast $alert.Title $alert.Text
        }
        Clear-Problem 'budget' 'budget check working again'
    } catch { Write-Problem 'budget' "budget check failed: $_" }
}

# ---- sampling -----------------------------------------------------------------------------

$Live  = $null
$histT    = New-Object 'System.Collections.Generic.List[double]'
$histCpu  = New-Object 'System.Collections.Generic.List[double]'
$histGpu  = New-Object 'System.Collections.Generic.List[double]'
$histWall = New-Object 'System.Collections.Generic.List[double]'
$lastSampleUtc = [DateTime]::UtcNow
$GpuFloorW = $null        # the lowest GPU reading this run: the card's own idle draw
$AwakeSinceUtc = $null    # when the card started being busy during this idle stretch
$AwakeAlerted = $false    # already notified during this idle stretch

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
    $gpuRead = Get-GpuReading
    $gpu   = if ($gpuRead) { $gpuRead.Watts } else { $null }
    $gpuW  = if ($null -eq $gpu) { 0.0 } else { $gpu }
    $idleSec = Get-IdleSeconds
    $idle  = $idleSec -ge $cfg.IdleMinutes * 60
    # The monitor has its own plug (no PSU loss) and Windows usually switches it off while
    # you're away, so it's only counted while you're at the PC.
    $monW  = if ($idle) { 0.0 } else { $cfg.MonitorWatts }
    # Components draw DC from the PSU; the wall sees that plus the PSU's conversion loss.
    $restW = $cfg.OtherWatts + (Get-PartsWatts $cfg.Parts)
    $wallW = ($cpuW + $gpuW + $restW) / $cfg.PsuEfficiency + $monW
    $wallWh = $wallW * $dt / 3600

    $now = Get-Date
    $key = ConvertTo-DateKey $now
    if (-not $Days.ContainsKey($key)) { $Days[$key] = New-DayRecord }
    $d = $Days[$key]
    $d.OnSec     += $dt
    $d.CpuWh     += $cpuW * $dt / 3600
    $d.GpuWh     += $gpuW * $dt / 3600
    $d.WallWh    += $wallWh
    $d.MonitorWh += $monW * $dt / 3600
    if ($idle) { $d.IdleSec += $dt; $d.IdleWh += $wallWh }
    if ($null -ne $gpu -and $gpu -gt 0 -and ($null -eq $script:GpuFloorW -or $gpu -lt $script:GpuFloorW)) { $script:GpuFloorW = $gpu }
    $awake = $idle -and $null -ne $gpu -and (Test-GpuAwake $gpu $script:GpuFloorW)
    if ($awake) {
        $d.AwakeSec += $dt; $d.AwakeWh += $wallWh
        if ($null -eq $script:AwakeSinceUtc) { $script:AwakeSinceUtc = $nowUtc }
        $mins = ($nowUtc - $script:AwakeSinceUtc).TotalMinutes
        if (-not $script:AwakeAlerted -and $mins -ge $GpuAwakeAlertMinutes) {
            $script:AwakeAlerted = $true
            $alert = Get-GpuAwakeAlert $gpu $mins
            Write-Log "gpu busy while idle: $($alert.Text)"
            if ($cfg.GpuAwakeAlert) { Show-Toast $alert.Title $alert.Text }
        }
    } else {
        $script:AwakeSinceUtc = $null
        # One notification per time away: it can come again once you've been back.
        if (-not $idle) { $script:AwakeAlerted = $false }
    }
    Add-AppSample $key $cpuW $gpu $dt
    $hourKey = $key + ' ' + $now.ToString('HH', $Inv)
    $Hours[$hourKey] = [double]$Hours[$hourKey] + $wallWh

    $playing = @()
    try {
        $playing = @(Get-RunningGames)
        # What limits the game needs both figures; without GPU use (no card read) it isn't recorded.
        $load = $null
        if ($playing.Count) {
            $top = Get-TopCoreUtil
            if ($null -ne $top -and $gpuRead -and $null -ne $gpuRead.Util) { $load = @{ GpuUtil = $gpuRead.Util; TopCore = $top } }
        } else { $script:PrevCoreRead = $null }
        foreach ($g in @(Add-GameSample $GameSessions $LastSession $playing $now $dt $wallWh $load)) { Write-Log "game started: $g" }
        Clear-Problem 'games' 'game tracking working again'
    } catch { Write-Problem 'games' "game tracking failed: $_" }

    $ms = [double][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $script:Live = @{ T = $ms; CpuW = $cpuW; GpuW = $gpuW; MonW = $monW; WallW = $wallW; CpuUtil = $util
                      GpuOk = ($null -ne $gpu); GpuSource = $(if ($gpuRead) { $gpuRead.Source } else { '' }); Idle = $idle; IdleSec = $idleSec; Playing = $playing
                      Awake = $awake; AwakeSec = $(if ($awake) { ($nowUtc - $script:AwakeSinceUtc).TotalSeconds } else { 0.0 }) }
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

function JsonBool($Value) { if ($Value) { 'true' } else { 'false' } }

# The latest reading, or null before the first one. Also served alone at /api/now, which the
# desktop app's tray menu reads: much smaller than /api/live.
function Get-NowJson {
    if (-not $Live) { return 'null' }
    '{"t":' + (Num $Live.T 0) + ',"cpuW":' + (Num $Live.CpuW 1) + ',"gpuW":' + (Num $Live.GpuW 1) +
        ',"monW":' + (Num $Live.MonW 1) + ',"wallW":' + (Num $Live.WallW 1) + ',"cpuUtil":' + (Num $Live.CpuUtil 1) +
        ',"gpuOk":' + (JsonBool $Live.GpuOk) + ',"gpuSource":"' + $Live.GpuSource + '","idle":' + (JsonBool $Live.Idle) + ',"idleSec":' + (Num $Live.IdleSec 0) +
        ',"gpuAwake":' + (JsonBool $Live.Awake) + ',"awakeSec":' + (Num $Live.AwakeSec 0) +
        ',"playing":[' + (@($Live.Playing | ForEach-Object { ConvertTo-JsonString $_ }) -join ',') + ']}'
}

function Get-LiveJson {
    $now = Get-NowJson
    $sleepMin = Get-SleepAfterMinutes
    $parts = @($cfg.Parts | ForEach-Object { '{"name":' + (ConvertTo-JsonString $_.Name) + ',"watts":' + (JsonNum $_.Watts) + '}' })
    $config = '{"sampleSeconds":' + (JsonNum $cfg.SampleSeconds) + ',"cpuIdleWatts":' + (JsonNum $cfg.CpuIdleWatts) +
              ',"cpuMaxWatts":' + (JsonNum $cfg.CpuMaxWatts) + ',"otherWatts":' + (JsonNum $cfg.OtherWatts) +
              ',"parts":[' + ($parts -join ',') + ']' +
              ',"psuEfficiency":' + (JsonNum $cfg.PsuEfficiency) + ',"monitorWatts":' + (JsonNum $cfg.MonitorWatts) +
              ',"idleMinutes":' + (JsonNum $cfg.IdleMinutes) + ',"idleTimerOk":' + (JsonBool $IdleTimerOk) +
              ',"currency":' + (ConvertTo-JsonString $cfg.Currency) +
              ',"prices":[' + (@($cfg.Prices | ForEach-Object {
                  $bands = @(@($_.Bands) | Where-Object { $null -ne $_ } | ForEach-Object { '{"from":' + $_.From + ',"to":' + $_.To + ',"rate":' + (JsonNum $_.Rate) + '}' })
                  '{"from":"' + $_.From + '","rate":' + (JsonNum $_.Rate) + ',"bands":[' + ($bands -join ',') + ']}' }) -join ',') + ']' +
              ',"billCycleStart":"' + $cfg.BillCycleStart + '","billCycleMonths":' + $cfg.BillCycleMonths +
              ',"budget":' + (JsonNum $cfg.Budget) + ',"co2KgPerKWh":' + (JsonNum $cfg.Co2KgPerKWh) + ',"theme":"' + $cfg.Theme + '"' +
              ',"gpuAwakeAlert":' + (JsonBool $cfg.GpuAwakeAlert) + ',"trackApps":' + (JsonBool $cfg.TrackApps) + ',"sleepAfterMin":' + $(if ($null -eq $sleepMin) { 'null' } else { JsonNum $sleepMin }) + '}'
    $history = '{"t":' + (ConvertTo-JsonArray $histT 0) + ',"cpu":' + (ConvertTo-JsonArray $histCpu 1) +
               ',"gpu":' + (ConvertTo-JsonArray $histGpu 1) + ',"wall":' + (ConvertTo-JsonArray $histWall 1) + '}'
    # days rows: [date, onHours, cpuKWh, gpuKWh, wallKWh, idleHours, idleKWh, monitorKWh, awakeHours, awakeKWh]
    $rows = foreach ($key in ($Days.Keys | Sort-Object)) {
        $d = $Days[$key]
        '["' + $key + '",' + (Num ($d.OnSec / 3600) 4) + ',' + (Num ($d.CpuWh / 1000) 5) + ',' +
            (Num ($d.GpuWh / 1000) 5) + ',' + (Num ($d.WallWh / 1000) 5) + ',' + (Num ($d.IdleSec / 3600) 4) + ',' +
            (Num ($d.IdleWh / 1000) 5) + ',' + (Num ($d.MonitorWh / 1000) 5) + ',' + (Num ($d.AwakeSec / 3600) 4) + ',' +
            (Num ($d.AwakeWh / 1000) 5) + ']'
    }
    # hours rows (recent days only): [date, hour, wallKWh]
    $cutoff = ConvertTo-DateKey (Get-Date).AddDays(-$HourlyDaysSent)
    $hourRows = foreach ($key in ($Hours.Keys | Sort-Object)) {
        if ($key -lt $cutoff) { continue }
        '["' + $key.Substring(0, 10) + '",' + [int]$key.Substring(11) + ',' + (Num ($Hours[$key] / 1000) 5) + ']'
    }
    '{"now":' + $now + ',"config":' + $config + ',"history":' + $history + ',"days":[' + (@($rows) -join ',') +
        '],"hours":[' + (@($hourRows) -join ',') + ']}'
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

function Get-NumberSetting($Value, [double]$Min, [double]$Max, [string]$Name) {
    $n = 0.0
    if (-not [double]::TryParse([string]$Value, [Globalization.NumberStyles]::Float, $Inv, [ref]$n) -or $n -lt $Min -or $n -gt $Max) {
        throw "$Name must be a number from $Min to $Max"
    }
    $n
}

# POST /api/settings from the dashboard's Settings page. Only the settings sent are changed, so
# a single switch (a theme, a launcher) can be saved on its own and take effect at once.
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

    if ($null -eq $in) { Send-Error $Context 400 'no settings sent'; return }
    $sent = @($in.PSObject.Properties | ForEach-Object { $_.Name })
    $new = $cfg.Clone()
    try {
        if ($sent -contains 'currency') {
            $currency = [string]$in.currency
            if ($currency.Length -gt $MaxCurrencyLength) { throw "currency is longer than $MaxCurrencyLength characters" }
            if ($currency -match '[<>&"\\\x00-\x1f]') { throw 'currency can''t contain < > & " or \' }
            $new.Currency = $currency
        }
        if ($sent -contains 'billCycleStart') {
            $start = [string]$in.billCycleStart
            if ($start -ne '' -and -not (Test-DateKey $start)) { throw "bill start date '$start' is not a valid date" }
            $new.BillCycleStart = $start
        }
        if ($sent -contains 'billCycleMonths') {
            $months = [string]$in.billCycleMonths
            if ($months -ne '1' -and $months -ne '2') { throw 'bill period must be 1 or 2 months' }
            $new.BillCycleMonths = [int]$months
        }
        if ($sent -contains 'prices')       { $new.Prices       = @(ConvertTo-PriceList $in.prices) }
        if ($sent -contains 'budget')       { $new.Budget       = Get-NumberSetting $in.budget 0 1e9 'Budget' }
        if ($sent -contains 'monitorWatts') { $new.MonitorWatts = Get-NumberSetting $in.monitorWatts 0 1000 'Monitor watts' }
        if ($sent -contains 'idleMinutes')  { $new.IdleMinutes  = Get-NumberSetting $in.idleMinutes 1 1440 'Idle after (minutes)' }
        if ($sent -contains 'co2KgPerKWh')  { $new.Co2KgPerKWh  = Get-NumberSetting $in.co2KgPerKWh 0 5 'CO2 per kWh' }
        if ($sent -contains 'sampleSeconds') { $new.SampleSeconds = Get-NumberSetting $in.sampleSeconds 1 60 'Reading every (seconds)' }
        if ($sent -contains 'cpuIdleWatts') { $new.CpuIdleWatts = Get-NumberSetting $in.cpuIdleWatts 0 500 'CPU power at idle' }
        if ($sent -contains 'cpuMaxWatts')  { $new.CpuMaxWatts  = Get-NumberSetting $in.cpuMaxWatts 1 1000 'CPU power at full load' }
        if (($sent -contains 'cpuIdleWatts' -or $sent -contains 'cpuMaxWatts') -and $new.CpuMaxWatts -lt $new.CpuIdleWatts) { throw 'CPU power at full load can''t be lower than at idle' }
        if ($sent -contains 'otherWatts')   { $new.OtherWatts   = Get-NumberSetting $in.otherWatts 0 1000 'Everything else' }
        if ($sent -contains 'parts')        { $new.Parts        = @(ConvertTo-PartList $in.parts) }
        if ($sent -contains 'psuEfficiency') {
            # Read-Config falls back to 0.88 at 0.5 or below, so 0.51 is the lowest that sticks.
            $eff = 0.0
            if (-not [double]::TryParse([string]$in.psuEfficiency, [Globalization.NumberStyles]::Float, $Inv, [ref]$eff) -or
                $eff -lt 0.51 -or $eff -gt 1) { throw 'Power supply efficiency must be from 51% to 100%' }
            $new.PsuEfficiency = $eff
        }
        if ($sent -contains 'theme') {
            if ($Themes -notcontains [string]$in.theme) { throw "theme must be one of: $($Themes -join ', ')" }
            $new.Theme = [string]$in.theme
        }
        if ($sent -contains 'gamesFolders') { $new.GamesFolders = @(ConvertTo-FolderList $in.gamesFolders) }
        if ($sent -contains 'gameLaunchers') {
            $on = @(@($in.gameLaunchers) | ForEach-Object { [string]$_ })
            foreach ($id in $on) { if (-not $GameLaunchers.Contains($id)) { throw "unknown launcher '$id'" } }
            $new.GameLaunchers = @($GameLaunchers.Keys | Where-Object { $on -contains $_ })
        }
        if ($sent -contains 'gamesIgnored') { $new.GamesIgnored = @(ConvertTo-GameNameList $in.gamesIgnored) }
        if ($sent -contains 'trackApps') {
            if ($in.trackApps -isnot [bool]) { throw 'trackApps must be true or false' }
            $new.TrackApps = $in.trackApps
        }
        if ($sent -contains 'gpuAwakeAlert') {
            if ($in.gpuAwakeAlert -isnot [bool]) { throw 'gpuAwakeAlert must be true or false' }
            $new.GpuAwakeAlert = $in.gpuAwakeAlert
        }
    } catch { Send-Error $Context 400 "$($_.Exception.Message)"; return }

    try { Write-Config $new } catch {
        Write-Log "could not save config.json: $_"
        Send-Error $Context 500 'could not save config.json (is it open in another program?)'
        return
    }
    $oldGames = Get-GamesConfigKey $cfg
    $script:cfg = Read-Config
    $script:cfgStamp = Get-ConfigStamp
    Write-Log "settings saved from the dashboard: $($sent -join ', ')"
    # Rescan straight away, so the dashboard shows the new set of games in its next refresh.
    if ((Get-GamesConfigKey $cfg) -ne $oldGames) { Update-GameCatalog }
    Invoke-BudgetCheck
    Send-Response $Context '{"ok":true}' 'application/json; charset=utf-8'
}

# ---- dashboard files ----------------------------------------------------------------------
# The dashboard is plain files in web\ (no build step). Only those file types are served, and
# only from inside web\.

$WebDir = Join-Path $Root 'web'
$WebTypes = @{
    '.html' = 'text/html; charset=utf-8'; '.js' = 'text/javascript; charset=utf-8'; '.css' = 'text/css; charset=utf-8'
    '.svg' = 'image/svg+xml'; '.png' = 'image/png'; '.ico' = 'image/x-icon'
}

function Send-WebFile($Context, [string]$UrlPath) {
    $notFound = { Send-Response $Context 'Not found' 'text/plain; charset=utf-8' 404 }
    try {
        $rel = if ($UrlPath -eq '/') { 'index.html' } else { [Uri]::UnescapeDataString($UrlPath.TrimStart('/')).Replace('/', '\') }
        $full = [IO.Path]::GetFullPath((Join-Path $WebDir $rel))
    } catch { & $notFound; return }
    $type = $WebTypes[[IO.Path]::GetExtension($full).ToLowerInvariant()]
    if (-not $type -or -not $full.StartsWith($WebDir + '\', [StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $full -PathType Leaf)) {
        & $notFound; return
    }
    $bytes = [IO.File]::ReadAllBytes($full)
    $res = $Context.Response
    $res.StatusCode = 200
    $res.ContentType = $type
    $res.Headers['Cache-Control'] = 'no-cache'
    $res.ContentLength64 = $bytes.Length
    $res.OutputStream.Write($bytes, 0, $bytes.Length)
    $res.Close()
}

function Invoke-Request($Context) {
    try {
        # Windows listens on every network adapter; answer only requests from this PC itself,
        # whatever the firewall allows.
        if (-not $Context.Request.IsLocal) { Send-Error $Context 403 'this dashboard is only available on this PC'; return }
        $path = $Context.Request.Url.AbsolutePath
        switch ($path) {
            '/api/live'     { Send-Response $Context (Get-LiveJson) 'application/json; charset=utf-8' }
            '/api/now'      { Send-Response $Context (Get-NowJson) 'application/json; charset=utf-8' }
            '/api/apps'     { Send-Response $Context (Get-AppsJson) 'application/json; charset=utf-8' }
            '/api/games'    {
                $playing = if ($Live) { $Live.Playing } else { @() }
                Send-Response $Context (Format-GamesJson $cfg $GameCatalog $GameSessions $playing) 'application/json; charset=utf-8'
            }
            '/api/settings' { Save-Settings $Context }
            default         { Send-WebFile $Context $path }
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
$nextGameScanUtc = [DateTime]::UtcNow.AddMinutes($GameRescanMinutes)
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
            try { Add-Sample } catch { Write-Problem 'sample' "sample failed: $_" }
            $nextSampleUtc = $nowUtc.AddSeconds($cfg.SampleSeconds)
        }
        if ($nowUtc -ge $nextSaveUtc) {
            Save-All
            $stamp = Get-ConfigStamp
            $rescan = $nowUtc -ge $nextGameScanUtc
            if ($stamp -ne $cfgStamp) {
                $oldGames = Get-GamesConfigKey $cfg
                $cfg = Read-Config
                $cfgStamp = $stamp
                Write-Log 'config.json reloaded'
                if ((Get-GamesConfigKey $cfg) -ne $oldGames) { $rescan = $true }
            }
            # A new or removed game shows in the fingerprint, so it's picked up within 30 s; the
            # full rescan catches anything the fingerprint can't see.
            if (-not $rescan -and ($cfg.GamesFolders.Count -or $cfg.GameLaunchers.Count)) {
                try { $rescan = (Get-GameFoldersStamp $cfg.GamesFolders $cfg.GameLaunchers) -ne $GameStamp } catch { }
            }
            if ($rescan) {
                Update-GameCatalog
                $nextGameScanUtc = $nowUtc.AddMinutes($GameRescanMinutes)
            }
            Invoke-BudgetCheck
            $nextSaveUtc = $nowUtc.AddSeconds($SaveEverySeconds)
        }
    }
} finally {
    Save-All
    if ($listener) { try { $listener.Close() } catch { } }
    Write-Log 'stopped'
    $mutex.ReleaseMutex()
}
