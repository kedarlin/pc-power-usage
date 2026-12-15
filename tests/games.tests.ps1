# Tests for games.ps1 (finding games, spotting running ones, sessions and their file).
# No modules needed; runs on Windows PowerShell 5.1:
#
#   powershell -ExecutionPolicy Bypass -File .\tests\games.tests.ps1

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\core.ps1')
. (Join-Path $PSScriptRoot '..\games.ps1')

$script:passed = 0
$script:failed = 0

function Check([string]$Name, $Actual, $Expected) {
    if ("$Actual" -ceq "$Expected") { $script:passed++; return }
    $script:failed++
    Write-Host "FAIL: $Name`n  expected: $Expected`n  actual:   $Actual" -ForegroundColor Red
}

function T([string]$Text) { [DateTime]::ParseExact($Text, 'yyyy-MM-dd HH:mm:ss', $Inv) }

# ---- helper programs ------------------------------------------------------------------------

Check 'game exe counts' (Test-GameHelper 'TT3.exe') $false
Check 'game exe in a subfolder counts' (Test-GameHelper 'bin\x64\Game.exe') $false
Check 'name with spaces counts' (Test-GameHelper 'Pure Badminton.exe') $false
Check 'uninstaller is skipped' (Test-GameHelper 'unins000.exe') $true
Check 'uninstaller, any case' (Test-GameHelper 'UNINS001.EXE') $true
Check 'crash reporter is skipped' (Test-GameHelper 'CRS\crs-handler.exe') $true
Check 'Unity crash handler is skipped' (Test-GameHelper 'UnityCrashHandler64.exe') $true
Check 'crashpad is skipped' (Test-GameHelper 'crashpad_handler.exe') $true
Check 'setup is skipped' (Test-GameHelper 'dxwebsetup.exe') $true
Check 'anything in _Redist is skipped' (Test-GameHelper '_Redist\QuickSFV.EXE') $true
Check 'anything in _CommonRedist is skipped' (Test-GameHelper '_CommonRedist\DirectX\Jun2010\DXSETUP.exe') $true
Check 'a folder merely named like a game part is fine' (Test-GameHelper 'redistributable-free\Game.exe') $false

# ---- scanning the games folders -------------------------------------------------------------

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('games-test-' + [Guid]::NewGuid().ToString('N'))
function Touch([string]$Rel) {
    $p = Join-Path $tmp $Rel
    New-Item -ItemType Directory -Force -Path (Split-Path $p) | Out-Null
    [IO.File]::WriteAllText($p, '')
}
try {
    Touch 'Games\Ghost of Tsushima\GhostOfTsushima.exe'
    Touch 'Games\Ghost of Tsushima\crs-handler.exe'
    Touch 'Games\Ghost of Tsushima\unins000.exe'
    Touch 'Games\Ghost of Tsushima\NoDVD\Goldberg\GhostOfTsushima.exe'
    Touch 'Games\Horizon, Forbidden West\HorizonForbiddenWest.exe'
    Touch 'Games\Horizon, Forbidden West\CRS\crs-handler.exe'
    Touch 'Games\Horizon, Forbidden West\Launcher.exe'
    Touch 'Games\Racer\Launcher.exe'
    Touch 'Games\Racer\_Redist\dxwebsetup.exe'
    Touch 'Games\Past saves\slot1.sav'
    Touch 'Games\Only setup\setup.exe'
    Touch 'Games\Not an exe\game.exe_'
    Touch 'More games\Badminton\Badminton.exe'

    $folders = @((Join-Path $tmp 'Games'), (Join-Path $tmp 'More games'), (Join-Path $tmp 'Unplugged drive'))
    $cat = Get-GameCatalog $folders
    Check 'games found, one per folder with a program' (@($cat.Games.Keys | Sort-Object) -join ' / ') 'Badminton / Ghost of Tsushima / Horizon, Forbidden West / Racer'
    Check 'a missing folder is reported' (@($cat.Missing) -join ',') (Join-Path $tmp 'Unplugged drive')
    Check 'helpers are not programs' $cat.Exes.ContainsKey('crs-handler') $false
    Check 'a program in two games lists both' (@($cat.Exes['Launcher'] | Sort-Object) -join ' / ') 'Horizon, Forbidden West / Racer'
    Check 'copies of the same exe count once' @($cat.Exes['GhostOfTsushima']).Count 1
    Check 'program names ignore case' $cat.Exes.ContainsKey('ghostoftsushima') $true
    Check 'game folder path' @($cat.Games['Racer'])[0] (Join-Path $tmp 'Games\Racer')

    $env:GAMES_TEST_ROOT = $tmp
    $viaEnv = Get-GameCatalog @('%GAMES_TEST_ROOT%\More games')
    Check 'folders may use environment variables' (@($viaEnv.Games.Keys) -join ',') 'Badminton'
    Check 'no folders, no games' (Get-GameCatalog @()).Games.Count 0

    # ---- folder fingerprint ----
    $stamp = Get-GameFoldersStamp $folders
    Check 'fingerprint is stable' (Get-GameFoldersStamp $folders) $stamp
    Touch 'Games\New Game\NewGame.exe'
    Check 'a new game changes the fingerprint' ((Get-GameFoldersStamp $folders) -ne $stamp) $true

    # ---- running games ----
    $ghostDir = Join-Path $tmp 'Games\Ghost of Tsushima'
    $racerDir = Join-Path $tmp 'Games\Racer'
    Check 'nothing running' (@(Find-RunningGames $cat @()).Count) 0
    Check 'game running, path known' ((Find-RunningGames $cat @(@{ Name = 'GhostOfTsushima'; Path = "$ghostDir\GhostOfTsushima.exe" })) -join ',') 'Ghost of Tsushima'
    Check 'game running from a subfolder' ((Find-RunningGames $cat @(@{ Name = 'GhostOfTsushima'; Path = "$ghostDir\NoDVD\Goldberg\GhostOfTsushima.exe" })) -join ',') 'Ghost of Tsushima'
    Check 'path compare ignores case' ((Find-RunningGames $cat @(@{ Name = 'ghostoftsushima'; Path = "$ghostDir\GHOSTOFTSUSHIMA.EXE".ToUpper() })) -join ',') 'Ghost of Tsushima'
    Check 'same name elsewhere does not count' (@(Find-RunningGames $cat @(@{ Name = 'GhostOfTsushima'; Path = 'C:\Other\GhostOfTsushima.exe' })).Count) 0
    Check 'a folder starting with the same name does not count' (@(Find-RunningGames $cat @(@{ Name = 'Launcher'; Path = "$racerDir 2\Launcher.exe" })).Count) 0
    Check 'running as admin (no path): name decides' ((Find-RunningGames $cat @(@{ Name = 'Badminton'; Path = $null })) -join ',') 'Badminton'
    Check 'no path and a name two games share: not counted' (@(Find-RunningGames $cat @(@{ Name = 'Launcher'; Path = $null })).Count) 0
    Check 'shared name with a path: the right game' ((Find-RunningGames $cat @(@{ Name = 'Launcher'; Path = "$racerDir\Launcher.exe" })) -join ',') 'Racer'
    Check 'two games at once, each once' ((Find-RunningGames $cat @(
        @{ Name = 'Badminton'; Path = $null }, @{ Name = 'Launcher'; Path = "$racerDir\Launcher.exe" },
        @{ Name = 'GhostOfTsushima'; Path = "$ghostDir\GhostOfTsushima.exe" }, @{ Name = 'GhostOfTsushima'; Path = "$ghostDir\NoDVD\Goldberg\GhostOfTsushima.exe" })) -join ',') 'Badminton,Ghost of Tsushima,Racer'
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item Env:\GAMES_TEST_ROOT -ErrorAction SilentlyContinue
}

# ---- sessions -------------------------------------------------------------------------------

$sessions = @{}
$last = @{}
$t0 = T '2026-12-06 20:00:00'
$started = @(Add-GameSample $sessions $last @('Racer') $t0 5 10)
Check 'first sight starts a session' ($started -join ',') 'Racer'
for ($i = 1; $i -le 11; $i++) { [void](Add-GameSample $sessions $last @('Racer') $t0.AddSeconds(5 * $i) 5 10) }
$s = $last['Racer']
Check 'one session' $sessions.Count 1
Check 'session starts one sample before first sight' $s.Start.ToString('HH:mm:ss') '19:59:55'
Check 'session time adds up' $s.Sec 60
Check 'session energy adds up' $s.Wh 120

# Not seen for 90 s (e.g. launcher handing over), then back: same session, the gap isn't counted.
$started = @(Add-GameSample $sessions $last @('Racer') $t0.AddSeconds(55 + 90) 5 10)
Check 'back within the gap: no new session' $started.Count 0
Check 'back within the gap: still one session' $sessions.Count 1
Check 'the gap is not counted' $s.Sec 65

# Not seen for 10 minutes: a new session.
$started = @(Add-GameSample $sessions $last @('Racer') $t0.AddMinutes(15) 5 10)
Check 'back after the gap: new session' ($started -join ',') 'Racer'
Check 'two sessions now' $sessions.Count 2

# Two games at once: both get the time, they share the energy.
$sessions2 = @{}; $last2 = @{}
[void](Add-GameSample $sessions2 $last2 @('A', 'B') $t0 5 30)
Check 'two games each get the time' "$($last2['A'].Sec) $($last2['B'].Sec)" '5 5'
Check 'two games share the energy' "$($last2['A'].Wh) $($last2['B'].Wh)" '15 15'
[void](Add-GameSample $sessions2 $last2 @() $t0.AddSeconds(5) 5 30)
Check 'no games running changes nothing' $last2['A'].Sec 5

# Short sessions don't count.
$counted = @(Get-CountedSessions $sessions)
Check 'a 5-second session does not count' $counted.Count 1
Check 'counted sessions oldest first' $counted[0].Start.ToString('HH:mm:ss') '19:59:55'

# ---- what limits a game ---------------------------------------------------------------------

Check 'graphics card flat out: it limits the game' (Get-LimitKind 97 100) 'gpu'
Check 'one core flat out, graphics card not: the processor limits it' (Get-LimitKind 70 95) 'cpu'
Check 'neither flat out: capped' (Get-LimitKind 60 50) 'capped'
Check 'a busy core that Windows moved around (80%) still counts' (Get-LimitKind 60 80) 'cpu'
$ls = @{}; $ll = @{}
$tl = T '2026-12-10 20:00:00'
[void](Add-GameSample $ls $ll @('Shooter') $tl 5 10)                                              # no reading yet
[void](Add-GameSample $ls $ll @('Shooter') $tl.AddSeconds(5) 5 10 @{ GpuUtil = 99; TopCore = 60 })
[void](Add-GameSample $ls $ll @('Shooter') $tl.AddSeconds(10) 5 10 @{ GpuUtil = 99; TopCore = 70 })
[void](Add-GameSample $ls $ll @('Shooter') $tl.AddSeconds(15) 5 10 @{ GpuUtil = 80; TopCore = 98 })
[void](Add-GameSample $ls $ll @('Shooter') $tl.AddSeconds(20) 5 10 @{ GpuUtil = 40; TopCore = 40 })
$sl = $ll['Shooter']
Check 'measured time leaves out samples with no reading' $sl.MeasSec 20
Check 'time limited by the graphics card' $sl.GpuSec 10
Check 'time limited by the processor' $sl.CpuSec 5
$sl.Sec = 3600; $sl.MeasSec = 3600; $sl.GpuSec = 1800; $sl.CpuSec = 900; $sl.GpuUtilSum = 79.5 * 3600; $sl.CoreSum = 67 * 3600
$lrow = ((Format-GameSessionsCsv $ls).TrimEnd().Split("`n") | ForEach-Object { $_.TrimEnd("`r") })[1]
Check 'load columns in the file' $lrow 'Shooter,2026-12-10 19:59:55,2026-12-10 20:00:20,1.0000,0.05000,1.0000,0.5000,0.2500,79.5,67.0'
$lb = (ConvertFrom-GameSessionsCsv @('h', $lrow)).Rows['Shooter|2026-12-10 19:59:55']
Check 'load columns read back' "$($lb.MeasSec) $($lb.GpuSec) $($lb.CpuSec) $($lb.GpuUtilSum / $lb.MeasSec) $($lb.CoreSum / $lb.MeasSec)" '3600 1800 900 79.5 67'

# ---- sessions file --------------------------------------------------------------------------

$sessions3 = @{}
foreach ($x in @(
    @{ Game = 'Horizon, "Forbidden" West'; Start = (T '2026-12-05 21:00:00'); End = (T '2026-12-05 23:30:10'); Sec = 9010; Wh = 812.5 },
    @{ Game = 'Racer'; Start = (T '2026-12-06 10:00:00'); End = (T '2026-12-06 10:00:30'); Sec = 30; Wh = 2 },
    @{ Game = 'Racer'; Start = (T '2026-12-04 18:00:00'); End = (T '2026-12-04 19:00:00'); Sec = 3600; Wh = 300 })) {
    $sessions3[(Get-SessionKey $x)] = $x
}
$csv = Format-GameSessionsCsv $sessions3
$lines = $csv.TrimEnd().Split("`n") | ForEach-Object { $_.TrimEnd("`r") }
Check 'file header' $lines[0] 'Game,Start,End,Hours,WallKWh,MeasuredHours,GpuLimitedHours,CpuLimitedHours,AvgGpuUse,AvgTopCoreUse'
Check 'sorted oldest first, short sessions left out' $lines.Count 3
Check 'plain row' $lines[1] 'Racer,2026-12-04 18:00:00,2026-12-04 19:00:00,1.0000,0.30000,0.0000,0.0000,0.0000,0.0,0.0'
Check 'name with a comma and quotes is quoted' $lines[2] '"Horizon, ""Forbidden"" West",2026-12-05 21:00:00,2026-12-05 23:30:10,2.5028,0.81250,0.0000,0.0000,0.0000,0.0,0.0'
Check 'a row from before the load columns still loads' (ConvertFrom-GameSessionsCsv @('h', 'Old,2026-11-01 18:00:00,2026-11-01 19:00:00,1,0.2')).Rows['Old|2026-11-01 18:00:00'].MeasSec 0

$back = ConvertFrom-GameSessionsCsv ($lines + @('', 'garbage line', 'Racer,not a date,2026-12-04 19:00:00,1,0.3'))
Check 'reads back every row' $back.Rows.Count 2
Check 'bad lines are reported' $back.Bad.Count 2
$h = $back.Rows['Horizon, "Forbidden" West|2026-12-05 21:00:00']
Check 'quoted name reads back' $h.Game 'Horizon, "Forbidden" West'
Check 'end reads back' $h.End.ToString('yyyy-MM-dd HH:mm:ss') '2026-12-05 23:30:10'
Check 'energy reads back' $h.Wh 812.5
Check 'CSV field splitting' ((Split-CsvLine 'a,"b,c",,"d""e"') -join '|') 'a|b,c||d"e'

# After a restart the latest session of each game is found again, so it can continue.
$lastBack = Get-LastSessions $back.Rows
Check 'latest session per game' $lastBack['Racer'].Start.ToString('yyyy-MM-dd HH:mm') '2026-12-04 18:00'
$started = @(Add-GameSample $back.Rows $lastBack @('Racer') (T '2026-12-04 19:01:00') 5 1)
Check 'logger restart within the gap continues the session' "$($started.Count) $($back.Rows.Count)" '0 2'

# Numbers are written with a dot whatever the Windows region setting.
$culture = [Threading.Thread]::CurrentThread.CurrentCulture
try {
    [Threading.Thread]::CurrentThread.CurrentCulture = 'de-DE'
    Check 'file uses a dot in any region' ((Format-GameSessionsCsv $sessions3) -match '1\.0000,0\.30000,0\.0000') $true
    Check 'reading uses a dot in any region' (ConvertFrom-GameSessionsCsv $lines).Rows['Racer|2026-12-04 18:00:00'].Wh 300
} finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture }

# ---- dashboard JSON -------------------------------------------------------------------------

$cat = @{ Games = @{ 'Racer' = @('C:\G\Racer'); 'New' = @('C:\G\New'); 'Shooter' = @('C:\Steam\common\Shooter') }; Exes = @{}
          Sources = @{ 'Racer' = 'folder'; 'New' = 'folder'; 'Shooter' = 'steam' }; Missing = @('E:\Games') }
$cfg = @{ GamesFolders = @('C:\G', 'E:\Games'); GameLaunchers = @('steam', 'gog'); GamesIgnored = @('Wallpaper Tool') }
$json = Format-GamesJson $cfg $cat $sessions3 @('Racer') | ConvertFrom-Json
Check 'json folders' (($json.folders | ForEach-Object { "$($_.path)=$($_.found)" }) -join ' ') 'C:\G=True E:\Games=False'
Check 'json launchers' (($json.launchers | ForEach-Object { "$($_.id):$($_.enabled):$($_.games)" }) -join ' ') 'steam:True:1 epic:False:0 gog:True:0 xbox:False:0 ubisoft:False:0 ea:False:0'
Check 'json installed games with their source' (($json.installed | ForEach-Object { "$($_.name)/$($_.source)" }) -join ',') 'New/folder,Racer/folder,Shooter/steam'
Check 'json ignored games' ($json.ignored -join ',') 'Wallpaper Tool'
Check 'json playing' ($json.playing -join ',') 'Racer'
Check 'json sessions, counted only' $json.sessions.Count 2
Check 'json session row' (($json.sessions[0][0..2] -join '|') + '|' + [double]$json.sessions[0][3] + '|' + [double]$json.sessions[0][4]) 'Racer|2026-12-04T18:00:00|2026-12-04T19:00:00|1|0.3'
Check 'json session row has the load figures' $json.sessions[0].Count 10
$none = @{ GamesFolders = @(); GameLaunchers = @(); GamesIgnored = @() }
$empty = Format-GamesJson $none @{ Games = @{}; Exes = @{}; Sources = @{}; Missing = @() } @{} $null | ConvertFrom-Json
Check 'json with nothing set up' "$($empty.folders.Count) $($empty.installed.Count) $($empty.playing.Count) $($empty.sessions.Count)" '0 0 0 0'

# ---- settings from the dashboard ------------------------------------------------------------

function Check-Throws([string]$Name, [scriptblock]$Code, [string]$MessageLike) {
    try { & $Code } catch {
        if ($_.Exception.Message -like $MessageLike) { $script:passed++; return }
        $script:failed++; Write-Host "FAIL: $Name`n  expected error like: $MessageLike`n  actual: $($_.Exception.Message)" -ForegroundColor Red; return
    }
    $script:failed++; Write-Host "FAIL: $Name (no error was thrown)" -ForegroundColor Red
}
$win = $env:SystemRoot
Check 'folder list keeps valid folders, drops blanks and repeats' ((ConvertTo-FolderList @($win, '', $win, '%SystemRoot%')) -join '|') "$win|%SystemRoot%"
Check-Throws 'a folder must exist' { ConvertTo-FolderList @('C:\No such folder 123') } 'folder not found*'
Check-Throws 'a folder must be a full path' { ConvertTo-FolderList @('Games') } '*full path*'
Check-Throws 'odd characters are refused' { ConvertTo-FolderList @('C:\Games\<x>') } '*not a valid folder path*'
Check 'game names are trimmed, repeats dropped' ((ConvertTo-GameNameList @(' A ', 'B', 'A', '')) -join '|') 'A|B'

# ---- game launchers -------------------------------------------------------------------------

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('launchers-test-' + [Guid]::NewGuid().ToString('N'))
function Put([string]$Rel, [string]$Text) {
    $p = Join-Path $tmp $Rel
    New-Item -ItemType Directory -Force -Path (Split-Path $p) | Out-Null
    [IO.File]::WriteAllText($p, $Text)
}
try {
    # Steam: the main folder and a second library on another drive.
    $lib2 = Join-Path $tmp 'D\SteamLibrary'
    Put 'Steam\steamapps\libraryfolders.vdf' ("`"libraryfolders`"`n{`n`t`"0`"`n`t{`n`t`t`"path`"`t`t`"" + (Join-Path $tmp 'Steam').Replace('\', '\\') +
        "`"`n`t}`n`t`"1`"`n`t{`n`t`t`"path`"`t`t`"" + $lib2.Replace('\', '\\') + "`"`n`t}`n}")
    Put 'Steam\steamapps\appmanifest_578080.acf' "`"AppState`"`n{`n`t`"appid`"`t`t`"578080`"`n`t`"name`"`t`t`"PUBG: BATTLEGROUNDS`"`n`t`"installdir`"`t`t`"PUBG`"`n}"
    Put 'Steam\steamapps\appmanifest_228980.acf' "`"AppState`"`n{`n`t`"appid`"`t`t`"228980`"`n`t`"name`"`t`t`"Steamworks Common Redistributables`"`n`t`"installdir`"`t`t`"Steamworks Shared`"`n}"
    Put 'D\SteamLibrary\steamapps\appmanifest_1245620.acf' "`"AppState`"`n{`n`t`"appid`"`t`t`"1245620`"`n`t`"name`"`t`t`"ELDEN RING`"`n`t`"installdir`"`t`t`"ELDEN RING`"`n}"
    $steam = @(Get-SteamGames (Join-Path $tmp 'Steam'))
    Check 'steam: games from every library, tools skipped' (($steam | ForEach-Object { $_.Name } | Sort-Object) -join ' / ') 'ELDEN RING / PUBG: BATTLEGROUNDS'
    Check 'steam: game folder under steamapps\common' (($steam | Where-Object { $_.Name -eq 'ELDEN RING' }).Dir) (Join-Path $lib2 'steamapps\common\ELDEN RING')
    Check 'steam: not installed gives nothing' @(Get-SteamGames (Join-Path $tmp 'nowhere')).Count 0
    Check 'vdf values unescape backslashes' (Get-VdfValue '"path"   "D:\\Games\\Steam"' 'path') 'D:\Games\Steam'

    # Epic: games only, finished installs only.
    Put 'Epic\a.item' '{ "DisplayName": "Fortnite", "InstallLocation": "C:\\Epic\\Fortnite", "AppCategories": ["public", "games", "applications"] }'
    Put 'Epic\b.item' '{ "DisplayName": "Unreal Engine", "InstallLocation": "C:\\Epic\\UE_5", "AppCategories": ["engines"] }'
    Put 'Epic\c.item' '{ "DisplayName": "Half Done", "InstallLocation": "C:\\Epic\\HD", "AppCategories": ["games"], "bIsIncompleteInstall": true }'
    Put 'Epic\d.item' 'not json'
    $epic = @(Get-EpicGames (Join-Path $tmp 'Epic'))
    Check 'epic: finished games only' (($epic | ForEach-Object { "$($_.Name)=$($_.Dir)" }) -join ' ') 'Fortnite=C:\Epic\Fortnite'

    # Xbox app: games have a Content folder; GameSave and Shaders don't.
    New-Item -ItemType Directory -Force -Path (Join-Path $tmp 'X\Games\Forza\Content'), (Join-Path $tmp 'X\Games\GameSave') | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $tmp 'X\.GamingRoot'), [byte[]](@(0x52, 0x47, 0x42, 0x58, 1, 0, 0, 0) + [Text.Encoding]::Unicode.GetBytes("Games`0")))
    $xbox = @(Get-XboxGames @((Join-Path $tmp 'X') + '\'))
    Check 'xbox: .GamingRoot names the folder, only real installs count' (($xbox | ForEach-Object { "$($_.Name)=$($_.Dir)" }) -join ' ') ('Forza=' + (Join-Path $tmp 'X\Games\Forza\Content'))
    Check 'gaming root without the header is ignored' ($null -eq (Read-GamingRoot ([byte[]](1, 2, 3, 4, 5, 6, 7, 8, 9, 10)))) $true

    # GOG / Ubisoft / EA: registry keys (a test key under HKCU).
    $reg = 'HKCU:\Software\PowerUsageLoggerTest-' + [Guid]::NewGuid().ToString('N')
    try {
        New-Item -Path "$reg\1207658924" -Force | Out-Null
        New-ItemProperty -Path "$reg\1207658924" -Name gameName -Value 'The Witcher 3' | Out-Null
        New-ItemProperty -Path "$reg\1207658924" -Name path -Value 'D:\GOG Games\The Witcher 3' | Out-Null
        New-Item -Path "$reg\541" -Force | Out-Null
        New-ItemProperty -Path "$reg\541" -Name path -Value 'D:/Ubisoft/Far Cry 6/' | Out-Null
        New-Item -Path "$reg\empty" -Force | Out-Null
        $gog = @(Get-RegistryGames $reg 'gameName' 'path' 'gog')
        Check 'registry: name from its value, or from the folder' (($gog | ForEach-Object { "$($_.Name)=$($_.Dir)" } | Sort-Object) -join ' | ') 'Far Cry 6=D:\Ubisoft\Far Cry 6 | The Witcher 3=D:\GOG Games\The Witcher 3'
    } finally { Remove-Item -Path $reg -Recurse -Force -ErrorAction SilentlyContinue }

    # A launcher game in the catalog, and the ignore list.
    Put 'Lib\Shooter\Binaries\Win64\Shooter.exe' ''
    Put 'Lib\Tool\Tool.exe' ''
    $entries = @(@{ Name = 'Shooter'; Dir = (Join-Path $tmp 'Lib\Shooter'); Source = 'steam' }, @{ Name = 'Wallpaper Tool'; Dir = (Join-Path $tmp 'Lib\Tool'); Source = 'steam' })
    $cat2 = New-GameCatalog $entries @('Wallpaper Tool') @()
    Check 'launcher game found, with its source' "$(@($cat2.Games.Keys) -join ',')/$($cat2.Sources['Shooter'])" 'Shooter/steam'
    Check 'its program, a few folders down' (@($cat2.Exes['Shooter']) -join ',') 'Shooter'
    Check 'an ignored game is not tracked' $cat2.Exes.ContainsKey('Tool') $false
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }

# ---- result ---------------------------------------------------------------------------------

Write-Host "$script:passed passed, $script:failed failed"
if ($script:failed) { exit 1 }
