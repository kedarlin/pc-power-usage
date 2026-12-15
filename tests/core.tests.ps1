# Tests for core.ps1 (PC parts, prices, bill periods, CSV files, budget alerts).
# No modules needed; runs on Windows PowerShell 5.1:
#
#   powershell -ExecutionPolicy Bypass -File .\tests\core.tests.ps1

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\core.ps1')

$script:passed = 0
$script:failed = 0

function Check([string]$Name, $Actual, $Expected) {
    if ("$Actual" -ceq "$Expected") { $script:passed++; return }
    $script:failed++
    Write-Host "FAIL: $Name`n  expected: $Expected`n  actual:   $Actual" -ForegroundColor Red
}

function Check-Throws([string]$Name, [scriptblock]$Code, [string]$MessageLike) {
    try { & $Code } catch {
        if ($_.Exception.Message -like $MessageLike) { $script:passed++; return }
        $script:failed++
        Write-Host "FAIL: $Name`n  expected error like: $MessageLike`n  actual error: $($_.Exception.Message)" -ForegroundColor Red
        return
    }
    $script:failed++
    Write-Host "FAIL: $Name (no error was thrown)" -ForegroundColor Red
}

function D([string]$Key) { [DateTime]::ParseExact($Key, 'yyyy-MM-dd', $Inv) }
function Key($Cycle) { (ConvertTo-DateKey $Cycle.Start) + '..' + (ConvertTo-DateKey $Cycle.End) }

# ---- number formatting ignores the Windows region setting ----------------------------------

$culture = [Threading.Thread]::CurrentThread.CurrentCulture
try {
    [Threading.Thread]::CurrentThread.CurrentCulture = 'de-DE'   # uses ',' as the decimal point
    Check 'Num uses a dot in any region' (Num 1.5 2) '1.50'
    Check 'JsonNum uses a dot in any region' (JsonNum 0.88) '0.88'
    $parsed = ConvertFrom-DailyCsv @('Date,OnHours,CpuKWh,GpuKWh,WallKWh', '2026-11-10,1.5,0.1,0.2,0.5')
    Check 'CSV parsing uses a dot in any region' $parsed.Rows['2026-11-10'].WallWh 500
} finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture }

Check 'Format-Money' (Format-Money 'Rs ' 12.345) 'Rs 12.35'

# ---- price lists ----------------------------------------------------------------------------

$prices = @(ConvertTo-PriceList @(@{ From = '2027-04-01'; Rate = 9 }, @{ From = ''; Rate = '8' }))
Check 'prices are sorted, start price first' (($prices | ForEach-Object { "$($_.From)=$($_.Rate)" }) -join ' ') '=8 2027-04-01=9'
Check 'empty input gives no prices' @(ConvertTo-PriceList @()).Count 0
Check-Throws 'rejects a duplicate start date' { ConvertTo-PriceList @(@{ From = '2027-01-01'; Rate = 1 }, @{ From = '2027-01-01'; Rate = 2 }) } '*same day*'
Check-Throws 'rejects a bad date' { ConvertTo-PriceList @(@{ From = '2027-13-01'; Rate = 1 }) } '*not a valid date*'
Check-Throws 'rejects a non-number' { ConvertTo-PriceList @(@{ From = ''; Rate = 'abc' }) } '*not a valid number*'
Check-Throws 'rejects a negative price' { ConvertTo-PriceList @(@{ From = ''; Rate = -1 }) } '*not a valid number*'

Check 'no price set gives null' ($null -eq (Get-RateFor @() '2026-11-15')) $true
Check 'first price covers earlier days' (Get-RateFor $prices '2020-01-01') 8
Check 'price on its start day' (Get-RateFor $prices '2027-04-01') 9
Check 'price after its start day' (Get-RateFor $prices '2030-01-01') 9
Check 'old price the day before a change' (Get-RateFor $prices '2027-03-31') 8

# ---- time-of-use bands ----------------------------------------------------------------------

$fromPage = '[{"from":"","rate":8,"bands":[{"from":22,"to":6,"rate":"5"},{"from":18,"to":22,"rate":12}]}]' | ConvertFrom-Json
$tou = @(ConvertTo-PriceList $fromPage)
Check 'bands are kept and sorted by start hour' (($tou[0].Bands | ForEach-Object { "$($_.From)-$($_.To)=$($_.Rate)" }) -join ' ') '18-22=12 22-6=5'
Check 'a price without bands has none' @(@(ConvertTo-PriceList @(@{ From = ''; Rate = 8 }))[0].Bands).Count 0
Check 'base rate without an hour' (Get-RateFor $tou '2027-01-01') 8
Check 'band rate inside a band' (Get-RateFor $tou '2027-01-01' 19) 12
Check 'band end hour is not in the band' (Get-RateFor $tou '2027-01-01' 22) 5
Check 'a band can wrap past midnight' (Get-RateFor $tou '2027-01-01' 3) 5
Check 'base rate outside every band' (Get-RateFor $tou '2027-01-01' 10) 8
Check 'hour 0 in a band to 24' (Get-RateFor @(@{ From = ''; Rate = 8; Bands = @(@{ From = 20; To = 24; Rate = 3 }) }) '2027-01-01' 23) 3
Check-Throws 'bands may not overlap' { ConvertTo-PriceList @(@{ From = ''; Rate = 8; Bands = @(@{ From = 18; To = 23; Rate = 1 }, @{ From = 22; To = 6; Rate = 2 }) }) } '*both cover the hour from 22:00*'
Check-Throws 'a band needs some length' { ConvertTo-PriceList @(@{ From = ''; Rate = 8; Bands = @(@{ From = 5; To = 5; Rate = 1 }) }) } '*'
Check-Throws 'band hours must be whole hours in range' { ConvertTo-PriceList @(@{ From = ''; Rate = 8; Bands = @(@{ From = 25; To = 2; Rate = 1 }) }) } '*'
Check-Throws 'a band rate must be a number' { ConvertTo-PriceList @(@{ From = ''; Rate = 8; Bands = @(@{ From = 1; To = 2; Rate = 'x' }) }) } '*'

# ---- PC parts -------------------------------------------------------------------------------

# From the dashboard (lower-case keys, as JSON objects) and from config.json (as written).
$fromPage = '[{"name":" RAM ","watts":"6"},{"name":"Mouse","watts":0.5}]' | ConvertFrom-Json
$parts = @(ConvertTo-PartList $fromPage)
Check 'parts keep their order, names trimmed' (($parts | ForEach-Object { "$($_.Name)=$($_.Watts)" }) -join ' ') 'RAM=6 Mouse=0.5'
Check 'parts add up' (Get-PartsWatts $parts) 6.5
Check 'no parts add up to nothing' (Get-PartsWatts @()) 0
Check 'empty input gives no parts' @(ConvertTo-PartList @()).Count 0
Check-Throws 'a part needs a name' { ConvertTo-PartList @(@{ Name = '  '; Watts = 1 }) } '*needs a name*'
Check-Throws 'the same name twice is refused, whatever the case' { ConvertTo-PartList @(@{ Name = 'RAM'; Watts = 1 }, @{ Name = 'ram'; Watts = 2 }) } '*listed twice*'
Check-Throws 'watts must be a number' { ConvertTo-PartList @(@{ Name = 'Fans'; Watts = 'lots' }) } '*0 to 1000*'
Check-Throws 'watts can''t be negative' { ConvertTo-PartList @(@{ Name = 'Fans'; Watts = -2 }) } '*0 to 1000*'
Check-Throws 'a very long name is refused' { ConvertTo-PartList @(@{ Name = ('x' * 41); Watts = 1 }) } '*longer than*'
Check-Throws 'control characters are refused' { ConvertTo-PartList @(@{ Name = "a`tb"; Watts = 1 }) } '*can''t be saved*'

# ---- bill periods ---------------------------------------------------------------------------

Check 'calendar month' (Key (Get-Cycle '' 1 (D '2026-11-15'))) '2026-11-01..2026-12-01'
Check 'calendar month length' (Get-Cycle '' 1 (D '2026-11-15')).Days 30
Check 'custom start day' (Key (Get-Cycle '2026-01-12' 1 (D '2026-11-15'))) '2026-11-12..2026-12-12'
Check 'custom start day, before it in the month' (Key (Get-Cycle '2026-01-12' 1 (D '2026-11-05'))) '2026-10-12..2026-11-12'
Check 'the 31st falls on 28 Feb' (Key (Get-Cycle '2026-01-31' 1 (D '2026-02-28'))) '2026-02-28..2026-03-31'
Check '1 Mar is still in the period from 28 Feb' (Key (Get-Cycle '2026-01-31' 1 (D '2026-03-01'))) '2026-02-28..2026-03-31'
Check 'the 31st in a leap year falls on 29 Feb' (Key (Get-Cycle '2026-01-31' 1 (D '2028-02-29'))) '2028-02-29..2028-03-31'
Check 'two-month period across new year' (Key (Get-Cycle '2026-12-12' 2 (D '2027-01-05'))) '2026-12-12..2027-02-12'
Check 'two-month period before the anchor' (Key (Get-Cycle '2026-12-12' 2 (D '2026-11-15'))) '2026-10-12..2026-12-12'
Check 'two-month period length' (Get-Cycle '2026-10-31' 2 (D '2026-11-15')).Days 61
Check 'period label' (Format-Cycle (Get-Cycle '2026-12-12' 2 (D '2027-01-05'))) '12 Dec 2026 - 11 Feb 2027'

# ---- period status and budget alerts --------------------------------------------------------

$days = @{
    '2026-10-20' = @{ WallWh = 5000 }   # previous period, must not count
    '2026-11-01' = @{ WallWh = 1000 }
    '2026-11-05' = @{ WallWh = 2000 }
}
$cfg = @{ BillCycleStart = ''; BillCycleMonths = 1
          Prices = @(@{ From = ''; Rate = 8 }, @{ From = '2026-11-05'; Rate = 10 }) }
$st = Get-PeriodStatus $days $cfg (D '2026-11-11')
Check 'energy this period' $st.WallKWh 3
Check 'cost uses each day''s price' $st.Cost 28
# 10 days elapsed, 3 kWh -> 9 kWh over 30 days; the 6 kWh still to come at today's price (10)
Check 'projected bill' $st.ProjCost 88
Check 'no projection before 3 days' ($null -eq (Get-PeriodStatus $days $cfg (D '2026-11-02')).ProjCost) $true

# Hour by hour: day 2026-11-05 has hourly rows; peak 18-22 costs 20, the rest 10.
$cfgTou = @{ BillCycleStart = ''; BillCycleMonths = 1
             Prices = @(@{ From = ''; Rate = 10; Bands = @(@{ From = 18; To = 22; Rate = 20 }) }) }
$hours = @{ '2026-11-05 19' = 500.0; '2026-11-05 03' = 500.0 }   # Wh, as the logger keeps them
$stTou = Get-PeriodStatus $days $cfgTou (D '2026-11-11') $hours
# 1 Nov: 1 kWh at 10 = 10; 5 Nov: 0.5 at 20 + 0.5 at 10 + the 1 kWh not in hourly rows at 10 = 25
Check 'peak hours cost the band rate' $stTou.Cost 35
Check 'without hourly rows the base rate is used' (Get-PeriodStatus $days $cfgTou (D '2026-11-11')).Cost 30
$cfg.Prices = @()
Check 'no cost without a price' ($null -eq (Get-PeriodStatus $days $cfg (D '2026-11-11')).Cost) $true

$alerts = @(Get-BudgetAlerts $st 50 'Rs ')
Check 'projected over budget' $alerts[0].Key '2026-11-01|50|projected'
Check 'alert text' $alerts[0].Text 'At this pace the bill for 1 Nov - 30 Nov 2026 will be about Rs 88.00, over your Rs 50.00 budget.'
Check 'budget reached' @(Get-BudgetAlerts $st 20 'Rs ')[0].Key '2026-11-01|20|reached'
Check 'on track: no alert' @(Get-BudgetAlerts $st 100 'Rs ').Count 0
Check 'no budget: no alert' @(Get-BudgetAlerts $st 0 'Rs ').Count 0

# ---- data files -----------------------------------------------------------------------------

$old = ConvertFrom-DailyCsv @('Date,OnHours,CpuKWh,GpuKWh,WallKWh', '2026-11-10,3.000,0.1000,0.2000,0.5000')
Check 'old 5-column rows load' $old.Rows['2026-11-10'].WallWh 500
Check 'old rows get zero idle' $old.Rows['2026-11-10'].IdleSec 0
$eight = ConvertFrom-DailyCsv @('Date,OnHours,CpuKWh,GpuKWh,WallKWh,IdleHours,IdleKWh,MonitorKWh', '2026-11-10,3,0.1,0.2,0.5,1,0.1,0.05')
Check 'rows from before the awake columns load' "$($eight.Rows['2026-11-10'].MonitorWh) $($eight.Rows['2026-11-10'].AwakeSec) $($eight.Rows['2026-11-10'].AwakeWh)" '50 0 0'

$bad = ConvertFrom-DailyCsv @('header', '2026-11-10,1,2', 'not-a-date,1,1,1,1', '2026-11-11,1,x,1,1', '')
Check 'bad lines are reported, blank lines ignored' $bad.Bad.Count 3
Check 'bad lines are skipped' $bad.Rows.Count 0

$d = New-DayRecord
$d.OnSec = 7200; $d.CpuWh = 150; $d.GpuWh = 250; $d.WallWh = 600; $d.IdleSec = 1800; $d.IdleWh = 80; $d.MonitorWh = 40
$d.AwakeSec = 900; $d.AwakeWh = 50
$text = Format-DailyCsv @{ '2026-11-15' = $d }
Check 'daily.csv header' ($text.Trim() -split "`r?`n")[0] 'Date,OnHours,CpuKWh,GpuKWh,WallKWh,IdleHours,IdleKWh,MonitorKWh,AwakeHours,AwakeKWh'
Check 'daily.csv format' ($text.Trim() -split "`r?`n")[1] '2026-11-15,2.000,0.1500,0.2500,0.6000,0.500,0.0800,0.0400,0.250,0.0500'
$back = (ConvertFrom-DailyCsv ($text.Trim() -split "`r?`n")).Rows['2026-11-15']
Check 'daily.csv round trip' "$($back.OnSec) $($back.WallWh) $($back.IdleSec) $($back.IdleWh) $($back.MonitorWh) $($back.AwakeSec) $($back.AwakeWh)" '7200 600 1800 80 40 900 50'

# ---- per-app power ---------------------------------------------------------------------------

Check 'app name: commas and control characters become spaces' (ConvertTo-AppName "Game, The`tSequel") 'Game The Sequel'
Check 'app name: empty is Unknown app' (ConvertTo-AppName '  ') 'Unknown app'
Check 'app name: cut to 60 characters' (ConvertTo-AppName ('x' * 80)).Length 60
$sp = Split-AppPower @{ 'Chrome' = 300; 'Game' = 100; 'Gone' = 0 } @{ 'Game' = 90; 'Chrome' = 10 } 40 100
Check 'CPU watts shared by CPU time' $sp['Chrome'].Cpu 30
Check 'and the rest to the other app' $sp['Game'].Cpu 10
Check 'GPU watts shared by GPU use' $sp['Game'].Gpu 90
Check 'an app with no use gets nothing' $sp.ContainsKey('Gone') $false
Check 'all the watts are shared out' ($sp['Chrome'].Cpu + $sp['Chrome'].Gpu + $sp['Game'].Cpu + $sp['Game'].Gpu) 140
Check 'no power above idle: nothing shared' (Split-AppPower @{ 'A' = 5 } @{} 0 0).Count 0
Check 'no GPU use: the GPU part is not shared' (Split-AppPower @{ 'A' = 5 } @{} 10 50)['A'].Gpu 0
$apps = @{}
Add-AppEnergy $apps '2026-12-14' $sp 3600
Add-AppEnergy $apps '2026-12-14' (Split-AppPower @{ 'Tiny' = 1 } @{} 0.36 0) 1
Add-AppEnergy $apps '2026-12-15' $sp 36
Check 'energy adds up in watt-hours' $apps['2026-12-14|Game'].GpuWh 90
Check 'a day per key' $apps['2026-12-15|Chrome'].CpuWh 0.3
$atext = Format-AppsCsv $apps '2026-12-15' '2026-12-01'
Check 'apps.csv: small apps on past days fold into Other apps' (($atext.Trim() -split "`r?`n") -join '|') 'Date,App,CpuWh,GpuWh|2026-12-14,Chrome,30.00,10.00|2026-12-14,Game,10.00,90.00|2026-12-14,Other apps,0.00,0.00|2026-12-15,Chrome,0.30,0.10|2026-12-15,Game,0.10,0.90'
Check 'apps.csv: old days dropped' ((Format-AppsCsv $apps '2026-12-15' '2026-12-15').Trim() -split "`r?`n").Count 3
$aback = ConvertFrom-AppsCsv ($atext.Trim() -split "`r?`n")
Check 'apps.csv round trip' $aback.Rows['2026-12-14|Game'].GpuWh 90
Check 'apps.csv rejects a line with an extra comma' (ConvertFrom-AppsCsv @('h', '2026-12-14,A,B,1,2')).Bad.Count 1
Check 'apps.csv rejects a bad date' (ConvertFrom-AppsCsv @('h', '2026-13-14,A,1,2')).Bad.Count 1

# ---- graphics card busy while you're away ---------------------------------------------------

Check 'a card at its idle draw is not busy' (Test-GpuAwake 12 10) $false
Check 'below 40 W is never busy' (Test-GpuAwake 39 5) $false
Check 'at 40 W over a low idle draw is busy' (Test-GpuAwake 40 8) $true
Check 'a card that idles high needs 3 times its idle draw' (Test-GpuAwake 100 35) $false
Check 'and is busy above that' (Test-GpuAwake 105 35) $true
Check 'no floor yet: 40 W counts' (Test-GpuAwake 45 $null) $true
$ga = Get-GpuAwakeAlert 142.6 15.4
Check 'alert title' $ga.Title 'Graphics card busy while you''re away'
Check 'alert text' $ga.Text 'It has drawn about 143 W for 15 minutes with no keyboard or mouse use. A game or app may still be running.'

$hours = @{ '2026-11-15 09' = 120.5; '2026-11-15 23' = 10 }
$htext = Format-HourlyCsv $hours
Check 'hourly.csv format' (($htext.Trim() -split "`r?`n") -join '|') 'Date,Hour,WallKWh|2026-11-15,9,0.12050|2026-11-15,23,0.01000'
$hback = ConvertFrom-HourlyCsv ($htext.Trim() -split "`r?`n")
Check 'hourly.csv round trip' $hback.Rows['2026-11-15 09'] 120.5
Check 'hourly.csv rejects hour 24' (ConvertFrom-HourlyCsv @('h', '2026-11-15,24,1')).Bad.Count 1

# ---- data folder ----------------------------------------------------------------------------

$saved = $env:PC_POWER_USAGE_DATA_DIR
try {
    $env:PC_POWER_USAGE_DATA_DIR = ''
    Check 'data folder is in Local AppData' (Get-DataHome) (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'PC Power Usage')
    $env:PC_POWER_USAGE_DATA_DIR = 'C:\Temp\pcpu-test\..\pcpu-data'
    Check 'PC_POWER_USAGE_DATA_DIR overrides the data folder' (Get-DataHome) 'C:\Temp\pcpu-data'
} finally { $env:PC_POWER_USAGE_DATA_DIR = $saved }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('data-folder-test-' + [Guid]::NewGuid().ToString('N'))
try {
    $old = Join-Path $tmp 'app'
    $new = Join-Path $tmp 'home'
    New-Item -ItemType Directory -Force -Path (Join-Path $old 'data') | Out-Null
    Set-Content (Join-Path $old 'config.json') '{ "Port": 47801 }'
    Set-Content (Join-Path $old 'data\daily.csv') 'old history'
    # The desktop app's browser profile may already be in the data folder: that must not stop the copy.
    New-Item -ItemType Directory -Force -Path (Join-Path $new 'WebView2') | Out-Null

    $copied = Copy-LegacyData $old $new
    Check 'copies settings and history' ($copied -join ',') 'config.json,data'
    Check 'history arrives' (Get-Content (Join-Path $new 'data\daily.csv')) 'old history'
    Check 'settings arrive' (Get-Content (Join-Path $new 'config.json')) '{ "Port": 47801 }'
    Check 'the originals stay' (Get-Content (Join-Path $old 'data\daily.csv')) 'old history'
    Check 'no temporary copies are left' @(Get-ChildItem $new -Force -Filter '*.copying').Count 0

    Set-Content (Join-Path $new 'data\daily.csv') 'newer history'
    Set-Content (Join-Path $old 'data\daily.csv') 'stale history'
    Check 'copies nothing a second time' @(Copy-LegacyData $old $new).Count 0
    Check 'never overwrites history in the data folder' (Get-Content (Join-Path $new 'data\daily.csv')) 'newer history'

    Remove-Item (Join-Path $new 'config.json')
    Check 'copies only what is missing' ((Copy-LegacyData $old $new) -join ',') 'config.json'
    Check 'history is still untouched' (Get-Content (Join-Path $new 'data\daily.csv')) 'newer history'

    # A copy that was cut short (e.g. the PC lost power) is redone, not taken as finished.
    $fresh = Join-Path $tmp 'fresh'
    New-Item -ItemType Directory -Force -Path (Join-Path $fresh '.data.copying') | Out-Null
    Set-Content (Join-Path $fresh '.data.copying\daily.csv') 'half'
    Check 'redoes an interrupted copy' ((Copy-LegacyData $old $fresh) -join ',') 'config.json,data'
    Check 'the redone copy is complete' (Get-Content (Join-Path $fresh 'data\daily.csv')) 'stale history'

    Check 'nothing to copy from a new install' @(Copy-LegacyData (Join-Path $tmp 'nothing-here') (Join-Path $tmp 'home2')).Count 0
    Check 'a new install gets no data folder yet' (Test-Path (Join-Path $tmp 'home2')) $false
    Check 'copying a folder onto itself does nothing' @(Copy-LegacyData $old "$old\").Count 0
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

# ---- result ---------------------------------------------------------------------------------

Write-Host "$script:passed passed, $script:failed failed"
if ($script:failed) { exit 1 }
