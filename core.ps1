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
# A price list is @(@{ From = 'yyyy-MM-dd' or ''; Rate = price per kWh; Bands = @(...) }, ...),
# sorted by From. Each price applies from its date onwards; the first one also covers every
# earlier day. Bands are optional time-of-use prices for that tariff: @{ From = 0-23; To = 1-24;
# Rate }, the hours From up to (not including) To; To at or before From wraps past midnight
# (22 to 6). Hours no band covers use Rate.

function Test-HourInBand($Band, [int]$Hour) {
    if ($Band.From -lt $Band.To) { return $Hour -ge $Band.From -and $Hour -lt $Band.To }
    $Hour -ge $Band.From -or $Hour -lt $Band.To
}

# Validates one price's time bands. Throws a readable message on the first bad one.
function ConvertTo-BandList($Items) {
    $bands = @()
    $taken = New-Object 'bool[]' 24
    foreach ($b in @($Items)) {
        if ($null -eq $b) { continue }
        $from = 0; $to = 0; $rate = 0.0
        if (-not [int]::TryParse([string]$b.From, [ref]$from) -or $from -lt 0 -or $from -gt 23) { throw "a time band's start hour must be 0 to 23, not '$($b.From)'" }
        if (-not [int]::TryParse([string]$b.To, [ref]$to) -or $to -lt 1 -or $to -gt 24) { throw "a time band's end hour must be 1 to 24, not '$($b.To)'" }
        if ($from -eq ($to % 24)) { throw 'a time band must cover at least one hour, and not the whole day' }
        if (-not [double]::TryParse([string]$b.Rate, [Globalization.NumberStyles]::Float, $Inv, [ref]$rate) -or
            $rate -lt 0 -or $rate -gt 1e6) { throw "time band price '$($b.Rate)' is not a valid number" }
        $h = $from
        do {
            if ($taken[$h]) { throw "two time bands both cover the hour from $($h):00" }
            $taken[$h] = $true
            $h = ($h + 1) % 24
        } while ($h -ne ($to % 24))
        $bands += @{ From = $from; To = $to; Rate = $rate }
    }
    if ($bands.Count -gt 12) { throw 'too many time bands (12 at most)' }
    @($bands | Sort-Object { $_.From })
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
        $list += @{ From = $from; Rate = $rate; Bands = @(ConvertTo-BandList $item.Bands) }
    }
    if ($list.Count -gt 100) { throw 'too many prices (100 at most)' }
    $sorted = @($list | Sort-Object { $_.From })
    for ($i = 1; $i -lt $sorted.Count; $i++) {
        if ($sorted[$i].From -eq $sorted[$i - 1].From) { throw "two prices start on the same day ($($sorted[$i].From))" }
    }
    $sorted
}

# Price per kWh on a given day, at a given hour (0-23) if the tariff has time bands; $null when
# no price is set. Without an hour, the tariff's base rate.
function Get-RateFor($Prices, [string]$DateKey, [int]$Hour = -1) {
    $list = @($Prices)
    if ($list.Count -eq 0) { return $null }
    $price = $list[0]
    foreach ($p in $list) { if ($p.From -le $DateKey) { $price = $p } else { break } }
    if ($Hour -ge 0) {
        foreach ($b in @($price.Bands)) { if ($null -ne $b -and (Test-HourInBand $b $Hour)) { return $b.Rate } }
    }
    $price.Rate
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
# Days with hourly totals ($Hours, Wh keyed 'yyyy-MM-dd HH') are priced hour by hour, so time
# bands count; other days use the tariff's base rate. The projection is the average per calendar
# day so far (days the PC was off count as zero), measured from the period start or the first
# day ever logged, whichever is later, and needs 3 days of data. The rest of the period is
# priced at today's rate, or with time bands, at the average price paid so far.
function Get-PeriodStatus($Days, $Cfg, [DateTime]$Now, $Hours = $null) {
    $c = Get-Cycle $Cfg.BillCycleStart $Cfg.BillCycleMonths $Now
    $startKey = ConvertTo-DateKey $c.Start
    $endKey = ConvertTo-DateKey $c.End
    $priced = @($Cfg.Prices).Count -gt 0
    $hourKWh = @{}; $hourCost = @{}
    if ($priced -and $Hours) {
        foreach ($hk in @($Hours.Keys)) {
            $day = $hk.Substring(0, 10)
            if ($day -lt $startKey -or $day -ge $endKey) { continue }
            $kwh = $Hours[$hk] / 1000
            $hourKWh[$day] = [double]$hourKWh[$day] + $kwh
            $hourCost[$day] = [double]$hourCost[$day] + $kwh * (Get-RateFor $Cfg.Prices $day ([int]$hk.Substring(11)))
        }
    }
    $wall = 0.0; $cost = 0.0
    foreach ($key in @($Days.Keys)) {
        if ($key -ge $startKey -and $key -lt $endKey) {
            $kwh = $Days[$key].WallWh / 1000
            $wall += $kwh
            if ($priced) {
                # Anything the hourly totals miss (there shouldn't be much) at the base rate.
                $rest = [Math]::Max(0, $kwh - [double]$hourKWh[$key])
                $cost += [double]$hourCost[$key] + $rest * (Get-RateFor $Cfg.Prices $key)
            }
        }
    }
    $firstKey = @($Days.Keys | Sort-Object) | Select-Object -First 1
    $firstLogged = if ($firstKey) { [DateTime]::ParseExact($firstKey, 'yyyy-MM-dd', $Inv) } else { $Now }
    $from = if ($firstLogged -gt $c.Start) { $firstLogged } else { $c.Start }
    $elapsed = [Math]::Max(0, ($Now - $from).TotalDays)
    $proj = $null
    if ($priced -and $elapsed -ge 3) {
        $projKWh = $wall / $elapsed * $c.Days
        $todayKey = ConvertTo-DateKey $Now
        $rate = Get-RateFor $Cfg.Prices $todayKey
        $current = @($Cfg.Prices)[0]
        foreach ($p in @($Cfg.Prices)) { if ($p.From -le $todayKey) { $current = $p } }
        $banded = @(@($current.Bands) | Where-Object { $null -ne $_ }).Count -gt 0
        if ($banded -and $wall -gt 0) { $rate = $cost / $wall }
        $proj = $cost + [Math]::Max(0, $projKWh - $wall) * $rate
    }
    @{ Cycle = $c; WallKWh = $wall; Cost = $(if ($priced) { $cost } else { $null }); ProjCost = $proj }
}

# ---- per-app power --------------------------------------------------------------------------
# Each reading's power above idle is shared between the apps that caused it: the CPU part by
# each app's share of CPU time, the GPU part by its share of GPU engine use. The base draw (CPU
# at idle, the graphics card's own idle draw, the other parts) isn't any one app's. Kept per day
# as @{ 'yyyy-MM-dd|App name' = @{ CpuWh; GpuWh } }, in watt-hours at the wall.

$AppsHeader = 'Date,App,CpuWh,GpuWh'
$OtherApps = 'Other apps'
$AppFoldWh = 0.5          # on past days, apps under this are added up as "Other apps"
$AppNameMax = 60

# An app's name as shown and stored: no commas (it's a CSV field), no control characters.
function ConvertTo-AppName([string]$Name) {
    $n = ($Name -replace '[\x00-\x1f,]', ' ' -replace '\s+', ' ').Trim()
    if ($n.Length -gt $AppNameMax) { $n = $n.Substring(0, $AppNameMax).Trim() }
    if ($n -eq '') { 'Unknown app' } else { $n }
}

# Shares $CpuWatts by $CpuUse and $GpuWatts by $GpuUse (hashtables app -> any amount of use,
# e.g. CPU time). Returns @{ app = @{ Cpu = W; Gpu = W } }; nothing for no use or no watts.
function Split-AppPower($CpuUse, $GpuUse, [double]$CpuWatts, [double]$GpuWatts) {
    $out = @{}
    foreach ($pair in @(@($CpuUse, $CpuWatts, 'Cpu'), @($GpuUse, $GpuWatts, 'Gpu'))) {
        $use = $pair[0]; $watts = $pair[1]; $part = $pair[2]
        if (-not $use -or $watts -le 0) { continue }
        $sum = 0.0
        foreach ($v in $use.Values) { if ($v -gt 0) { $sum += $v } }
        if ($sum -le 0) { continue }
        foreach ($app in @($use.Keys)) {
            if ($use[$app] -le 0) { continue }
            if (-not $out.ContainsKey($app)) { $out[$app] = @{ Cpu = 0.0; Gpu = 0.0 } }
            $out[$app][$part] += $watts * $use[$app] / $sum
        }
    }
    $out
}

function Add-AppEnergy($Apps, [string]$DateKey, $Split, [double]$Seconds) {
    foreach ($app in @($Split.Keys)) {
        $k = $DateKey + '|' + $app
        if (-not $Apps.ContainsKey($k)) { $Apps[$k] = @{ CpuWh = 0.0; GpuWh = 0.0 } }
        $Apps[$k].CpuWh += $Split[$app].Cpu * $Seconds / 3600
        $Apps[$k].GpuWh += $Split[$app].Gpu * $Seconds / 3600
    }
}

function ConvertFrom-AppsCsv([string[]]$Lines) {
    $apps = @{}
    $bad = @()
    foreach ($line in @($Lines | Select-Object -Skip 1)) {
        if ($line.Trim() -eq '') { continue }
        $p = $line.Split(',')
        try {
            if ($p.Count -ne 4 -or -not (Test-DateKey $p[0]) -or $p[1].Trim() -eq '') { throw 'bad line' }
            $apps[$p[0] + '|' + $p[1]] = @{ CpuWh = [double]::Parse($p[2], $Inv); GpuWh = [double]::Parse($p[3], $Inv) }
        } catch { $bad += $line }
    }
    @{ Rows = $apps; Bad = $bad }
}

# Days before $KeepFrom are dropped. On days before $TodayKey, apps under $AppFoldWh are added
# up as "Other apps", so the file stays small; today's apps stay as they are while they grow.
function Format-AppsCsv($Apps, [string]$TodayKey, [string]$KeepFrom) {
    $rows = @{}
    foreach ($k in @($Apps.Keys)) {
        $date = $k.Substring(0, 10)
        if ($date -lt $KeepFrom) { continue }
        $e = $Apps[$k]
        $app = $k.Substring(11)
        if ($date -lt $TodayKey -and $e.CpuWh + $e.GpuWh -lt $AppFoldWh) { $app = $OtherApps }
        $key = $date + '|' + $app
        if (-not $rows.ContainsKey($key)) { $rows[$key] = @{ CpuWh = 0.0; GpuWh = 0.0 } }
        $rows[$key].CpuWh += $e.CpuWh; $rows[$key].GpuWh += $e.GpuWh
    }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine($AppsHeader)
    foreach ($key in ($rows.Keys | Sort-Object)) {
        $r = $rows[$key]
        [void]$sb.AppendLine($key.Substring(0, 10) + ',' + $key.Substring(11) + ',' + (Num $r.CpuWh 2) + ',' + (Num $r.GpuWh 2))
    }
    $sb.ToString()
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
