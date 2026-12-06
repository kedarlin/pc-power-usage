<#
  Game play time, shared by logger.ps1 and the tests: which games are installed, which of
  them are running, play sessions and their file. Dot-sourcing this file has no side effects.
  Needs core.ps1 ($Inv, Num, ConvertTo-JsonString).

  Games come from two places:
  - games folders in config.json (GamesFolders): each subfolder is a game, named after the
    folder, so "D:\Games\Elden Ring" is "Elden Ring";
  - game launchers (GameLaunchers): Steam, Epic, GOG, the Xbox app, Ubisoft Connect and the EA
    app keep lists of the games they installed and where, which are read without admin rights.
  A game counts as running while any of its programs (.exe files inside its folder) is running,
  except the helpers that ship with games: installers, uninstallers and crash reporters.
  Folders without programs (saves, backups) are not games. Games in GamesIgnored aren't tracked.

  Records are kept by game name in data\game-sessions.csv, so a game's history stays after the
  game is deleted, and carries on if it's installed again under the same folder name.
#>

$GameGapSeconds        = 120   # a game seen again within this continues the same session
$GameMinSessionSeconds = 60    # shorter sessions don't count (a game that crashed straight away)

# Helpers that come with games but aren't the game. Crash reporters often have the same name in
# several games (e.g. crs-handler.exe), so counting them could credit the wrong game.
$GameHelperExe    = '^(unins\d*|.*setup.*|.*redist.*|.*crash.*|crs-handler|quicksfv)\.exe$'
$GameHelperFolder = '^(_?redist|_?commonredist|__installer|directx|vcredist)$'

# $RelativePath is the exe's path inside the game folder, e.g. '_Redist\dxwebsetup.exe'.
function Test-GameHelper([string]$RelativePath) {
    $parts = $RelativePath.Split('\')
    if ($parts[-1] -match $GameHelperExe) { return $true }
    for ($i = 0; $i -lt $parts.Count - 1; $i++) { if ($parts[$i] -match $GameHelperFolder) { return $true } }
    $false
}

# ---- games folders ------------------------------------------------------------------------

# Checks a list of games folders sent from the dashboard. Each must be a full path to a folder
# that exists (environment variables allowed). Returns the list without duplicates; throws a
# readable message on the first bad one.
function ConvertTo-FolderList($Items) {
    $list = @()
    foreach ($item in @($Items)) {
        if ($null -eq $item) { continue }
        $f = ([string]$item).Trim()
        if ($f -eq '') { continue }
        if ($f.Length -gt 260 -or $f -match '[\x00-\x1f"<>|?*]') { throw "'$f' is not a valid folder path" }
        $full = [Environment]::ExpandEnvironmentVariables($f)
        if (-not [IO.Path]::IsPathRooted($full) -or $full -notmatch '^([a-zA-Z]:\\|\\\\)') { throw "'$f' must be a full path, like D:\Games" }
        if (-not (Test-Path -LiteralPath $full -PathType Container)) { throw "folder not found: $f" }
        if ($list -notcontains $f) { $list += $f }
    }
    if ($list.Count -gt 20) { throw 'too many games folders (20 at most)' }
    $list
}

# Games in the games folders: one per subfolder. @{ Entries = @(@{ Name; Dir; Source }); Missing }
function Get-FolderGames($Folders) {
    $entries = @(); $missing = @()
    foreach ($raw in $Folders) {
        $root = [Environment]::ExpandEnvironmentVariables([string]$raw)
        if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) { $missing += $raw; continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $entries += @{ Name = $dir.Name; Dir = $dir.FullName; Source = 'folder' }
        }
    }
    @{ Entries = $entries; Missing = $missing }
}

# ---- game launchers -----------------------------------------------------------------------
# Each reader returns @(@{ Name; Dir; Source }) and takes where to look as a parameter, so the
# tests can point it at sample files. Anything it can't read is skipped, never an error.

$GameLaunchers = [ordered]@{ steam = 'Steam'; epic = 'Epic Games'; gog = 'GOG Galaxy'; xbox = 'Xbox app'; ubisoft = 'Ubisoft Connect'; ea = 'EA app' }

# Steam apps that aren't games but run alongside them or all day: Steamworks redistributables,
# SteamVR, Wallpaper Engine, OBS Studio, Blender, and the Linux runtimes.
$SteamSkipApps = @('228980', '250820', '431960', '1905180', '365670', '1070560', '1391110', '1628350')

# A "key" "value" pair from Steam's text files (.vdf / .acf). Backslashes come doubled.
function Get-VdfValue([string]$Text, [string]$Key) {
    $m = [regex]::Match($Text, '"' + [regex]::Escape($Key) + '"\s+"((?:[^"\\]|\\.)*)"')
    if ($m.Success) { $m.Groups[1].Value.Replace('\\', '\') } else { $null }
}

function Get-SteamRoot {
    try { ([string](Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath).Replace('/', '\') } catch { $null }
}

# Steam: steamapps\libraryfolders.vdf lists every library folder; each holds one
# appmanifest_<id>.acf per installed app, with its name and folder under steamapps\common.
function Get-SteamGames([string]$SteamRoot) {
    if (-not $SteamRoot -or -not (Test-Path -LiteralPath $SteamRoot -PathType Container)) { return @() }
    $libs = @($SteamRoot)
    $vdf = Join-Path $SteamRoot 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        foreach ($m in [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"((?:[^"\\]|\\.)*)"')) { $libs += $m.Groups[1].Value.Replace('\\', '\') }
    }
    $seen = @{}
    $out = @()
    foreach ($lib in $libs) {
        $apps = Join-Path $lib.TrimEnd('\') 'steamapps'
        if ($seen[$apps]) { continue }
        $seen[$apps] = $true
        foreach ($f in @(Get-ChildItem -LiteralPath $apps -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)) {
            try { $t = [IO.File]::ReadAllText($f.FullName) } catch { continue }
            $name = Get-VdfValue $t 'name'
            $dir = Get-VdfValue $t 'installdir'
            if (-not $name -or -not $dir -or $SteamSkipApps -contains (Get-VdfValue $t 'appid')) { continue }
            $out += @{ Name = $name; Dir = (Join-Path $apps "common\$dir"); Source = 'steam' }
        }
    }
    $out
}

# Epic: one JSON .item file per installed app; tools and half-finished installs are skipped.
function Get-EpicGames([string]$ManifestDir) {
    $out = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $ManifestDir -Filter '*.item' -File -ErrorAction SilentlyContinue)) {
        try { $j = [IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json } catch { continue }
        if ($j.bIsIncompleteInstall) { continue }
        if ($null -ne $j.AppCategories -and @($j.AppCategories) -notcontains 'games') { continue }
        if ($j.DisplayName -and $j.InstallLocation) { $out += @{ Name = [string]$j.DisplayName; Dir = [string]$j.InstallLocation; Source = 'epic' } }
    }
    $out
}

# GOG, Ubisoft and EA: one registry key per game, holding its folder and usually its name. A game
# without a name value is named after its folder.
function Get-RegistryGames([string]$Key, [string]$NameValue, [string]$DirValue, [string]$Source) {
    $out = @()
    foreach ($k in @(Get-ChildItem -LiteralPath $Key -ErrorAction SilentlyContinue)) {
        try { $p = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction Stop } catch { continue }
        $dir = ([string]$p.$DirValue).Replace('/', '\').TrimEnd('\')
        if (-not $dir) { continue }
        $name = if ($NameValue -and $p.$NameValue) { [string]$p.$NameValue } else { Split-Path $dir -Leaf }
        $out += @{ Name = $name; Dir = $dir; Source = $Source }
    }
    $out
}

# The Xbox app installs to <drive>:\XboxGames\<game>\Content by default. A drive's .GamingRoot
# file names that folder: 'RGBX', a 4-byte count, then the path in UTF-16.
function Read-GamingRoot([byte[]]$Bytes) {
    if ($Bytes.Length -lt 10 -or [Text.Encoding]::ASCII.GetString($Bytes, 0, 4) -ne 'RGBX') { return $null }
    $path = [Text.Encoding]::Unicode.GetString($Bytes, 8, $Bytes.Length - 8).Split([char]0)[0]
    if ($path) { $path } else { $null }
}

function Get-XboxGames($DriveRoots) {
    $out = @()
    foreach ($root in $DriveRoots) {
        $folder = 'XboxGames'
        $gr = Join-Path $root '.GamingRoot'
        if (Test-Path -LiteralPath $gr) {
            try { $p = Read-GamingRoot ([IO.File]::ReadAllBytes($gr)); if ($p) { $folder = $p } } catch { }
        }
        $base = Join-Path $root $folder
        foreach ($d in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue)) {
            # Only real installs have a Content folder; XboxGames also holds GameSave, Shaders, etc.
            $content = Join-Path $d.FullName 'Content'
            if (Test-Path -LiteralPath $content -PathType Container) { $out += @{ Name = $d.Name; Dir = $content; Source = 'xbox' } }
        }
    }
    $out
}

# Games from the enabled launchers (ids from $GameLaunchers), only those whose folder exists.
function Get-LauncherGames($Enabled) {
    $all = @()
    foreach ($id in $Enabled) {
        try {
            $found = switch ($id) {
                'steam'   { Get-SteamGames (Get-SteamRoot) }
                'epic'    { Get-EpicGames (Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests') }
                'gog'     { Get-RegistryGames 'HKLM:\SOFTWARE\WOW6432Node\GOG.com\Games' 'gameName' 'path' 'gog' }
                'xbox'    { Get-XboxGames @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | Where-Object { $_.Root -match '^[A-Z]:\\$' } | ForEach-Object { $_.Root }) }
                'ubisoft' { Get-RegistryGames 'HKLM:\SOFTWARE\WOW6432Node\Ubisoft\Launcher\Installs' '' 'InstallDir' 'ubisoft' }
                'ea'      { Get-RegistryGames 'HKLM:\SOFTWARE\WOW6432Node\EA Games' 'DisplayName' 'Install Dir' 'ea' }
            }
            $all += @($found | Where-Object { $_ -and (Test-Path -LiteralPath $_.Dir -PathType Container) })
        } catch { }
    }
    $all
}

# ---- installed games ----------------------------------------------------------------------

# Finds every game and its programs. $Entries are @{ Name; Dir; Source } from the folders and
# launchers; a game in $Ignored is left out.
# Returns @{ Games = @{ name = @(folder paths) }; Exes = @{ program name = @(game names) };
#            Sources = @{ name = 'folder' / 'steam' / ... }; Missing = @(folders not found) }
# Program names are without '.exe', as Windows names running processes. Hashtable keys ignore case.
function New-GameCatalog($Entries, $Ignored, $Missing) {
    $games = @{}; $exes = @{}; $sources = @{}
    foreach ($e in $Entries) {
        if ($Ignored -contains $e.Name) { continue }
        $dir = ([string]$e.Dir).TrimEnd('\')
        if ($games.ContainsKey($e.Name) -and $games[$e.Name] -contains $dir) { continue }
        $names = @()
        # Six levels down reaches e.g. Unreal games' Binaries\Win64 without walking every asset folder.
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -Recurse -Depth 6 -File -Filter *.exe -ErrorAction SilentlyContinue)) {
            # -Filter *.exe also matches e.g. '.exe_' through old 8.3 short names.
            if ($f.Extension -ne '.exe') { continue }
            if (Test-GameHelper $f.FullName.Substring($dir.Length + 1)) { continue }
            $names += $f.BaseName
        }
        if (-not $names.Count) { continue }
        if (-not $games.ContainsKey($e.Name)) { $games[$e.Name] = @(); $sources[$e.Name] = $e.Source }
        $games[$e.Name] += $dir
        foreach ($n in ($names | Sort-Object -Unique)) {
            if (-not $exes.ContainsKey($n)) { $exes[$n] = @() }
            if ($exes[$n] -notcontains $e.Name) { $exes[$n] += $e.Name }
        }
    }
    @{ Games = $games; Exes = $exes; Sources = $sources; Missing = @($Missing) }
}

# Scans the games folders and the enabled launchers. Folder paths may use environment
# variables (%USERPROFILE%).
function Get-GameCatalog($Folders, $Launchers = @(), $Ignored = @()) {
    $f = Get-FolderGames $Folders
    New-GameCatalog (@($f.Entries) + @(Get-LauncherGames $Launchers)) $Ignored $f.Missing
}

# A cheap fingerprint of where games are: each game folder's name and last change, and the games
# the launchers list. It changes when a game is installed, removed or renamed, or files are added
# to or removed from a game folder's top level (where installers put the game's program), so the
# logger can rescan then instead of waiting for its regular rescan.
function Get-GameFoldersStamp($Folders, $Launchers = @()) {
    $parts = foreach ($raw in $Folders) {
        $root = [Environment]::ExpandEnvironmentVariables([string]$raw)
        if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) { "$raw|missing"; continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $dir.FullName + '|' + $dir.LastWriteTimeUtc.Ticks
        }
    }
    $launched = foreach ($e in @(Get-LauncherGames $Launchers)) { $e.Source + '|' + $e.Name + '|' + $e.Dir }
    (@($parts) + @($launched | Sort-Object)) -join "`n"
}

# ---- running games ------------------------------------------------------------------------

# Which games are running, given the processes whose name is one of the catalog's programs:
# @(@{ Name = process name; Path = full exe path, or $null if Windows wouldn't say }).
# When the path is known it decides, so another program elsewhere with the same name doesn't
# count. Windows may not give the path of a program running as administrator; then the name
# decides, as long as only one game has a program by that name.
function Find-RunningGames($Catalog, $Procs) {
    $found = @{}
    foreach ($p in $Procs) {
        if (-not $p -or -not $p.Name) { continue }
        $games = $Catalog.Exes[$p.Name]
        if (-not $games) { continue }
        if ($p.Path) {
            foreach ($g in $games) {
                foreach ($dir in $Catalog.Games[$g]) {
                    if ($p.Path.StartsWith($dir + '\', [StringComparison]::OrdinalIgnoreCase)) { $found[$g] = $true }
                }
            }
        } elseif (@($games).Count -eq 1) {
            $found[$games[0]] = $true
        }
    }
    @($found.Keys | Sort-Object)
}

# ---- sessions -----------------------------------------------------------------------------
# A session is @{ Game; Start; End (local times); Sec (seconds running); Wh (PC energy at the
# wall meanwhile) }. All sessions are kept in a hashtable keyed 'game|start'.

$GameTimeFormat     = 'yyyy-MM-dd HH:mm:ss'
$GameJsonTimeFormat = "yyyy-MM-dd'T'HH:mm:ss"   # read by the dashboard's JavaScript as local time

function Get-SessionKey($Session) { $Session.Game + '|' + $Session.Start.ToString($GameTimeFormat, $Inv) }

# Each game's latest session, so a game seen again soon after continues it.
function Get-LastSessions($Sessions) {
    $last = @{}
    foreach ($s in $Sessions.Values) {
        if (-not $last.ContainsKey($s.Game) -or $s.End -gt $last[$s.Game].End) { $last[$s.Game] = $s }
    }
    $last
}

# Adds one sample (lasting $Seconds and using $Wh at the wall) to the running games' sessions.
# A game seen again within $GameGapSeconds of its last session continues it: a launcher handing
# over to the game, or the logger restarting, doesn't start a new one. Time between samples where
# the game wasn't seen isn't counted. When several games run at once each gets the time, and
# they share the energy so the games never add up to more than the PC used.
# Returns the games whose session just started.
function Add-GameSample($Sessions, $Last, $Games, [DateTime]$Now, [double]$Seconds, [double]$Wh) {
    $list = @($Games | Where-Object { $_ })
    $started = @()
    foreach ($g in $list) {
        $s = $Last[$g]
        if (-not $s -or ($Now - $s.End).TotalSeconds -gt $GameGapSeconds) {
            $s = @{ Game = $g; Start = $Now.AddSeconds(-$Seconds); End = $Now; Sec = 0.0; Wh = 0.0 }
            $Sessions[(Get-SessionKey $s)] = $s
            $Last[$g] = $s
            $started += $g
        }
        $s.End = $Now
        $s.Sec += $Seconds
        $s.Wh += $Wh / $list.Count
    }
    $started
}

# Sessions long enough to count, oldest first.
function Get-CountedSessions($Sessions) {
    @($Sessions.Values | Where-Object { $_.Sec -ge $GameMinSessionSeconds } | Sort-Object { $_.Start }, { $_.Game })
}

# ---- sessions file ------------------------------------------------------------------------
# data\game-sessions.csv: one row per session. Game names can contain commas, so they're quoted
# the way Excel does when needed.

$GameSessionsHeader = 'Game,Start,End,Hours,WallKWh'

function ConvertTo-CsvField([string]$Text) {
    if ($Text -match '[",\r\n]') { '"' + $Text.Replace('"', '""') + '"' } else { $Text }
}

# Splits one CSV line into its fields, handling quoted fields ("a, b" and "" for a quote).
function Split-CsvLine([string]$Line) {
    $fields = New-Object 'System.Collections.Generic.List[string]'
    $sb = New-Object System.Text.StringBuilder
    $quoted = $false
    for ($i = 0; $i -lt $Line.Length; $i++) {
        $c = $Line[$i]
        if ($quoted) {
            if ($c -eq '"') {
                if ($i + 1 -lt $Line.Length -and $Line[$i + 1] -eq '"') { [void]$sb.Append('"'); $i++ } else { $quoted = $false }
            } else { [void]$sb.Append($c) }
        } elseif ($c -eq '"') { $quoted = $true }
        elseif ($c -eq ',') { $fields.Add($sb.ToString()); [void]$sb.Clear() }
        else { [void]$sb.Append($c) }
    }
    $fields.Add($sb.ToString())
    , $fields.ToArray()
}

# Parses game-sessions.csv lines (header included): @{ Rows = hashtable; Bad = @(bad lines) }
function ConvertFrom-GameSessionsCsv([string[]]$Lines) {
    $rows = @{}
    $bad = @()
    foreach ($line in @($Lines | Select-Object -Skip 1)) {
        if ($line.Trim() -eq '') { continue }
        try {
            $p = Split-CsvLine $line
            if ($p.Count -lt 5 -or $p[0] -eq '') { throw 'bad line' }
            $s = @{
                Game  = $p[0]
                Start = [DateTime]::ParseExact($p[1], $GameTimeFormat, $Inv)
                End   = [DateTime]::ParseExact($p[2], $GameTimeFormat, $Inv)
                Sec   = [double]::Parse($p[3], $Inv) * 3600
                Wh    = [double]::Parse($p[4], $Inv) * 1000
            }
            $rows[(Get-SessionKey $s)] = $s
        } catch { $bad += $line }
    }
    @{ Rows = $rows; Bad = $bad }
}

function Format-GameSessionsCsv($Sessions) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine($GameSessionsHeader)
    foreach ($s in (Get-CountedSessions $Sessions)) {
        [void]$sb.AppendLine((@((ConvertTo-CsvField $s.Game), $s.Start.ToString($GameTimeFormat, $Inv), $s.End.ToString($GameTimeFormat, $Inv),
            (Num ($s.Sec / 3600) 4), (Num ($s.Wh / 1000) 5)) -join ','))
    }
    $sb.ToString()
}

# ---- dashboard ----------------------------------------------------------------------------

# GET /api/games:
#   {"folders":[{"path","full","found"}], "launchers":[{"id","name","enabled","games"}],
#    "installed":[{"name","source"}], "ignored":[names], "playing":[names],
#    "sessions":[[game, start, end, hours, kWh], ...]}  (times local, oldest first)
# $Cfg needs GamesFolders, GameLaunchers and GamesIgnored.
function Format-GamesJson($Cfg, $Catalog, $Sessions, $Playing) {
    $folders = foreach ($f in $Cfg.GamesFolders) {
        $found = if ($Catalog.Missing -contains $f) { 'false' } else { 'true' }
        '{"path":' + (ConvertTo-JsonString $f) + ',"full":' + (ConvertTo-JsonString ([Environment]::ExpandEnvironmentVariables([string]$f))) + ',"found":' + $found + '}'
    }
    $launchers = foreach ($id in $GameLaunchers.Keys) {
        $count = @($Catalog.Sources.Values | Where-Object { $_ -eq $id }).Count
        $on = if ($Cfg.GameLaunchers -contains $id) { 'true' } else { 'false' }
        '{"id":"' + $id + '","name":' + (ConvertTo-JsonString $GameLaunchers[$id]) + ',"enabled":' + $on + ',"games":' + $count + '}'
    }
    $installed = foreach ($g in ($Catalog.Games.Keys | Sort-Object)) {
        '{"name":' + (ConvertTo-JsonString $g) + ',"source":"' + $Catalog.Sources[$g] + '"}'
    }
    $ignored = foreach ($g in $Cfg.GamesIgnored) { ConvertTo-JsonString $g }
    $playing = foreach ($g in $Playing) { if ($g) { ConvertTo-JsonString $g } }
    $rows = foreach ($s in (Get-CountedSessions $Sessions)) {
        '[' + (ConvertTo-JsonString $s.Game) + ',"' + $s.Start.ToString($GameJsonTimeFormat, $Inv) + '","' +
            $s.End.ToString($GameJsonTimeFormat, $Inv) + '",' + (Num ($s.Sec / 3600) 4) + ',' + (Num ($s.Wh / 1000) 5) + ']'
    }
    '{"folders":[' + (@($folders) -join ',') + '],"launchers":[' + (@($launchers) -join ',') + '],"installed":[' +
        (@($installed) -join ',') + '],"ignored":[' + (@($ignored) -join ',') + '],"playing":[' + (@($playing) -join ',') +
        '],"sessions":[' + (@($rows) -join ',') + ']}'
}

# Checks a list of game names sent from the dashboard (the games not to track).
function ConvertTo-GameNameList($Items) {
    $list = @()
    foreach ($item in @($Items)) {
        if ($null -eq $item) { continue }
        $n = ([string]$item).Trim()
        if ($n -eq '') { continue }
        if ($n.Length -gt 260 -or $n -match '[\x00-\x1f]') { throw "'$n' is not a valid game name" }
        if ($list -notcontains $n) { $list += $n }
    }
    if ($list.Count -gt 500) { throw 'too many games (500 at most)' }
    $list
}
