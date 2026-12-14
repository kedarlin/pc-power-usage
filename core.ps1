<#
  Pure helpers shared by logger.ps1 and the tests: number formatting, prices, bill periods,
  CSV reading/writing and budget checks. Dot-sourcing this file has no side effects.
#>

$Inv = [Globalization.CultureInfo]::InvariantCulture

# ---- formatting ---------------------------------------------------------------------------

# Numbers always use '.' as the decimal point, whatever the Windows region setting is.
function Num([double]$Value, [int]$Decimals) { $Value.ToString("F$Decimals", $Inv) }

# Shortest text that reads back as the same number.
function JsonNum([double]$Value) { $Value.ToString('R', $Inv) }

function ConvertTo-JsonString([string]$Text) { '"' + $Text.Replace('\', '\\').Replace('"', '\"') + '"' }

function Format-Money([string]$Currency, [double]$Amount) { $Currency + (Num $Amount 2) }

function Test-DateKey([string]$Text) {
    $d = [DateTime]::MinValue
    [DateTime]::TryParseExact($Text, 'yyyy-MM-dd', $Inv, [Globalization.DateTimeStyles]::None, [ref]$d)
}

function ConvertTo-DateKey([DateTime]$Date) { $Date.ToString('yyyy-MM-dd', $Inv) }

# ---- data folder ----------------------------------------------------------------------------
# Settings (config.json) and history (data\) live outside the app folder, so updating or
# reinstalling the app can never touch them. The desktop app works it out the same way.

# PC_POWER_USAGE_DATA_DIR points somewhere else, e.g. to develop or test without touching your
# own history.
function Get-DataHome {
    if ($env:PC_POWER_USAGE_DATA_DIR) { return [IO.Path]::GetFullPath($env:PC_POWER_USAGE_DATA_DIR) }
    Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'PC Power Usage'
}

# Copies config.json and data\ from the app folder, where versions before 1.0 kept them, into the
# data folder. Each one is copied only if the data folder doesn't have it yet, and under a
# temporary name first, so an interrupted copy is never taken for a finished one and is simply
# redone next time. The originals are left where they are. Returns the names it copied.
function Copy-LegacyData([string]$From, [string]$To) {
    $copied = @()
    $fromFull = [IO.Path]::GetFullPath($From).TrimEnd('\')
    $toFull = [IO.Path]::GetFullPath($To).TrimEnd('\')
    if ($fromFull -eq $toFull) { return }
    foreach ($name in 'config.json', 'data') {
        $old = Join-Path $fromFull $name
        $new = Join-Path $toFull $name
        if (-not (Test-Path -LiteralPath $old) -or (Test-Path -LiteralPath $new)) { continue }
        New-Item -ItemType Directory -Force -Path $toFull | Out-Null
        $tmp = Join-Path $toFull ".$name.copying"
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
        Copy-Item -LiteralPath $old -Destination $tmp -Recurse
        Move-Item -LiteralPath $tmp -Destination $new
        $copied += $name
    }
    $copied
}

# ---- PC parts -----------------------------------------------------------------------------
# Parts and accessories the PC powers (RAM, drives, fans, keyboard...), each with its own watts:
# @(@{ Name = 'RAM'; Watts = 6 }, ...). They're counted on top of OtherWatts ("everything else"),
# all the time the PC is on, like OtherWatts.

$MaxPartNameLength = 40
$MaxParts = 50

# Validates a parts list (from config.json or the dashboard). Throws a readable message on the
# first bad entry. Names are matched without case, so 'RAM' and 'ram' can't both be listed.
function ConvertTo-PartList($Items) {
    $list = @()
    $seen = @{}
    foreach ($item in @($Items)) {
        if ($null -eq $item) { continue }
        $name = ([string]$item.Name).Trim()
        if ($name -eq '') { throw 'every part needs a name' }
        if ($name.Length -gt $MaxPartNameLength) { throw "part name '$name' is longer than $MaxPartNameLength characters" }
        if ($name -match '[\x00-\x1f]') { throw "part name '$name' has characters that can't be saved" }
        $watts = 0.0
        if (-not [double]::TryParse([string]$item.Watts, [Globalization.NumberStyles]::Float, $Inv, [ref]$watts) -or
            $watts -lt 0 -or $watts -gt 1000) { throw "watts for '$name' must be a number from 0 to 1000" }
        if ($seen.ContainsKey($name)) { throw "'$name' is listed twice" }
        $seen[$name] = $true
        $list += @{ Name = $name; Watts = $watts }
    }
    if ($list.Count -gt $MaxParts) { throw "too many parts ($MaxParts at most)" }
    $list
}

function Get-PartsWatts($Parts) {
    $total = 0.0
    foreach ($p in @($Parts)) { if ($null -ne $p) { $total += $p.Watts } }
    $total
}

# ---- prices -------------------------------------------------------------------------------
# A price list is @(@{ From = 'yyyy-MM-dd' or ''; Rate = price per kWh }, ...), sorted by From.
# Each price applies from its date onwards; the first one also covers every earlier day.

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

# Price per kWh on a given day, or $null when no price is set.
function Get-RateFor($Prices, [string]$DateKey) {
    $list = @($Prices)
    if ($list.Count -eq 0) { return $null }
    $rate = $list[0].Rate
    foreach ($p in $list) { if ($p.From -le $DateKey) { $rate = $p.Rate } else { break } }
    $rate
}

# ---- bill periods -------------------------------------------------------------------------
# A period starts on the day of BillCycleStart (any past bill's start date; '' = calendar
# months) and lasts BillCycleMonths months. A start day a month doesn't have (e.g. the 31st)
# falls on that month's last day. Same rules as the dashboard's JavaScript.

function Get-CycleStartAt([DateTime]$Anchor, [int]$Months, [int]$K) {
    $first = (New-Object DateTime($Anchor.Year, $Anchor.Month, 1)).AddMonths($K * $Months)
    $day = [Math]::Min($Anchor.Day, [DateTime]::DaysInMonth($first.Year, $first.Month))
    $first.AddDays($day - 1)
}

# The bill period containing $Date: @{ Start; End (exclusive); Days }
function Get-Cycle([string]$CycleStart, [int]$Months, [DateTime]$Date) {
    $anchor = if ($CycleStart) { [DateTime]::ParseExact($CycleStart, 'yyyy-MM-dd', $Inv) } else { New-Object DateTime(2000, 1, 1) }
    $d = $Date.Date
    $k = [int][Math]::Floor((($d.Year - $anchor.Year) * 12 + $d.Month - $anchor.Month) / $Months)
    while ((Get-CycleStartAt $anchor $Months $k) -gt $d) { $k-- }
    while ((Get-CycleStartAt $anchor $Months ($k + 1)) -le $d) { $k++ }
    $start = Get-CycleStartAt $anchor $Months $k
    $end = Get-CycleStartAt $anchor $Months ($k + 1)
    @{ Start = $start; End = $end; Days = [int]($end - $start).TotalDays }
}

function Format-Cycle($Cycle) {
    $last = $Cycle.End.AddDays(-1)
    $startYear = if ($Cycle.Start.Year -ne $last.Year) { ' ' + $Cycle.Start.Year } else { '' }
    $Cycle.Start.ToString('d MMM', $Inv) + $startYear + ' - ' + $last.ToString('d MMM yyyy', $Inv)
}

# Where the current bill period stands: energy and cost so far and the projected bill.
# The projection is the average per calendar day so far (days the PC was off count as zero),
# measured from the period start or the first day ever logged, whichever is later, and needs
# 3 days of data.
function Get-PeriodStatus($Days, $Cfg, [DateTime]$Now) {
    $c = Get-Cycle $Cfg.BillCycleStart $Cfg.BillCycleMonths $Now
    $startKey = ConvertTo-DateKey $c.Start
    $endKey = ConvertTo-DateKey $c.End
    $priced = @($Cfg.Prices).Count -gt 0
    $wall = 0.0; $cost = 0.0
    foreach ($key in @($Days.Keys)) {
        if ($key -ge $startKey -and $key -lt $endKey) {
            $kwh = $Days[$key].WallWh / 1000
            $wall += $kwh
            if ($priced) { $cost += $kwh * (Get-RateFor $Cfg.Prices $key) }
        }
    }
    $firstKey = @($Days.Keys | Sort-Object) | Select-Object -First 1
    $firstLogged = if ($firstKey) { [DateTime]::ParseExact($firstKey, 'yyyy-MM-dd', $Inv) } else { $Now }
    $from = if ($firstLogged -gt $c.Start) { $firstLogged } else { $c.Start }
    $elapsed = [Math]::Max(0, ($Now - $from).TotalDays)
    $proj = $null
    if ($priced -and $elapsed -ge 3) {
        $projKWh = $wall / $elapsed * $c.Days
        $proj = $cost + [Math]::Max(0, $projKWh - $wall) * (Get-RateFor $Cfg.Prices (ConvertTo-DateKey $Now))
    }
    @{ Cycle = $c; WallKWh = $wall; Cost = $(if ($priced) { $cost } else { $null }); ProjCost = $proj }
}

# ---- graphics card busy while you're away --------------------------------------------------
# While the PC is idle (no keyboard or mouse), a graphics card normally drops to its own idle
# draw, the lowest reading it gives. If it keeps drawing well above that, something is still
# running on it: a game left open, a video render, a miner. "Busy" is at least 40 W and at least
# 3 times the lowest reading, so a card that idles high (several monitors) doesn't count.

$GpuAwakeMinWatts = 40
$GpuAwakeAlertMinutes = 15

function Test-GpuAwake([double]$Watts, $FloorWatts) {
    $floor = if ($null -eq $FloorWatts) { 0.0 } else { [double]$FloorWatts }
    $Watts -ge [Math]::Max($GpuAwakeMinWatts, 3 * $floor)
}

# The notification after the card has been busy for $Minutes of idle time.
function Get-GpuAwakeAlert([double]$Watts, [double]$Minutes) {
    @{ Title = 'Graphics card busy while you''re away'
       Text  = "It has drawn about $([Math]::Round($Watts)) W for $([Math]::Floor($Minutes)) minutes with no keyboard or mouse use. A game or app may still be running." }
}

# Which budget alerts apply right now: @(@{ Key; Title; Text }). Key identifies the alert
# (period + kind + budget) so the logger sends each one only once.
function Get-BudgetAlerts($Status, [double]$Budget, [string]$Currency) {
    if ($Budget -le 0 -or $null -eq $Status.Cost) { return @() }
    $period = Format-Cycle $Status.Cycle
    $id = (ConvertTo-DateKey $Status.Cycle.Start) + '|' + (JsonNum $Budget)
    $budgetText = Format-Money $Currency $Budget
    if ($Status.Cost -ge $Budget) {
        return @(@{ Key = "$id|reached"; Title = 'PC electricity budget reached'
            Text = "You've used $(Format-Money $Currency $Status.Cost) of your $budgetText budget for $period." })
    }
    if ($null -ne $Status.ProjCost -and $Status.ProjCost -gt $Budget) {
        return @(@{ Key = "$id|projected"; Title = 'PC electricity bill heading over budget'
            Text = "At this pace the bill for $period will be about $(Format-Money $Currency $Status.ProjCost), over your $budgetText budget." })
    }
    @()
}

# ---- data files ---------------------------------------------------------------------------
# Daily totals are kept in memory as seconds / Wh, keyed 'yyyy-MM-dd' (local date), and written
# to daily.csv as hours / kWh. Rows from older versions with only the first five columns load
# with zeros for the rest.

# AwakeHours/AwakeKWh: idle time while the graphics card stayed busy (see Test-GpuAwake), part
# of IdleHours/IdleKWh. Older files have fewer columns; the missing ones load as 0.
$DailyHeader = 'Date,OnHours,CpuKWh,GpuKWh,WallKWh,IdleHours,IdleKWh,MonitorKWh,AwakeHours,AwakeKWh'

function New-DayRecord { @{ OnSec = 0.0; CpuWh = 0.0; GpuWh = 0.0; WallWh = 0.0; IdleSec = 0.0; IdleWh = 0.0; MonitorWh = 0.0; AwakeSec = 0.0; AwakeWh = 0.0 } }

# Parses daily.csv lines (header included): @{ Rows = hashtable; Bad = @(bad lines) }
function ConvertFrom-DailyCsv([string[]]$Lines) {
    $days = @{}
    $bad = @()
    foreach ($line in @($Lines | Select-Object -Skip 1)) {
        if ($line.Trim() -eq '') { continue }
        $p = $line.Split(',')
        try {
            if ($p.Count -lt 5 -or -not (Test-DateKey $p[0])) { throw 'bad line' }
            $v = @(for ($i = 1; $i -le 9; $i++) { if ($i -lt $p.Count) { [double]::Parse($p[$i], $Inv) } else { 0.0 } })
            $days[$p[0]] = @{ OnSec = $v[0] * 3600; CpuWh = $v[1] * 1000; GpuWh = $v[2] * 1000; WallWh = $v[3] * 1000
                              IdleSec = $v[4] * 3600; IdleWh = $v[5] * 1000; MonitorWh = $v[6] * 1000
                              AwakeSec = $v[7] * 3600; AwakeWh = $v[8] * 1000 }
        } catch { $bad += $line }
    }
    @{ Rows = $days; Bad = $bad }
}

function Format-DailyCsv($Days) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine($DailyHeader)
    foreach ($key in ($Days.Keys | Sort-Object)) {
        $d = $Days[$key]
        [void]$sb.AppendLine((@($key, (Num ($d.OnSec / 3600) 3), (Num ($d.CpuWh / 1000) 4), (Num ($d.GpuWh / 1000) 4),
            (Num ($d.WallWh / 1000) 4), (Num ($d.IdleSec / 3600) 3), (Num ($d.IdleWh / 1000) 4), (Num ($d.MonitorWh / 1000) 4),
            (Num ($d.AwakeSec / 3600) 3), (Num ($d.AwakeWh / 1000) 4)) -join ','))
    }
    $sb.ToString()
}

# Hourly totals: Wh at the wall keyed 'yyyy-MM-dd HH' (local time), for the hour-of-day chart.

$HourlyHeader = 'Date,Hour,WallKWh'

function ConvertFrom-HourlyCsv([string[]]$Lines) {
    $hours = @{}
    $bad = @()
    foreach ($line in @($Lines | Select-Object -Skip 1)) {
        if ($line.Trim() -eq '') { continue }
        $p = $line.Split(',')
        try {
            $h = [int]::Parse($p[1], $Inv)
            if ($p.Count -lt 3 -or -not (Test-DateKey $p[0]) -or $h -lt 0 -or $h -gt 23) { throw 'bad line' }
            $hours[$p[0] + ' ' + $h.ToString('00', $Inv)] = [double]::Parse($p[2], $Inv) * 1000
        } catch { $bad += $line }
    }
    @{ Rows = $hours; Bad = $bad }
}

function Format-HourlyCsv($Hours) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine($HourlyHeader)
    foreach ($key in ($Hours.Keys | Sort-Object)) {
        [void]$sb.AppendLine($key.Substring(0, 10) + ',' + [int]$key.Substring(11) + ',' + (Num ($Hours[$key] / 1000) 5))
    }
    $sb.ToString()
}
