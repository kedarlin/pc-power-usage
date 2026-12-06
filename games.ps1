<#
  Game play time, shared by logger.ps1 and the tests: which games are installed, which of
  them are running, play sessions and their file. Dot-sourcing this file has no side effects.
  Needs core.ps1 ($Inv, Num, ConvertTo-JsonString).

  A game is a subfolder of one of the games folders in config.json (GamesFolders), named after
  the folder: "D:\Games\Elden Ring" is "Elden Ring". It counts as running while any of its
  programs (.exe files anywhere inside that folder) is running, except the helpers that ship
  with games: installers, uninstallers and crash reporters. Folders without programs (saves,
  backups) are not games.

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

# ---- installed games ----------------------------------------------------------------------

# Scans the games folders. Folder paths may use environment variables (%USERPROFILE%).
# Returns @{ Games = @{ name = @(game folder paths) }; Exes = @{ program name = @(game names) };
#            Missing = @(configured folders that don't exist) }
# Program names are without '.exe', as Windows names running processes. Hashtable keys ignore case.
function Get-GameCatalog($Folders) {
    $games = @{}; $exes = @{}; $missing = @()
    foreach ($raw in $Folders) {
        $root = [Environment]::ExpandEnvironmentVariables([string]$raw)
        if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) { $missing += $raw; continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $names = @()
            foreach ($f in @(Get-ChildItem -LiteralPath $dir.FullName -Recurse -File -Filter *.exe -ErrorAction SilentlyContinue)) {
                # -Filter *.exe also matches e.g. '.exe_' through old 8.3 short names.
                if ($f.Extension -ne '.exe') { continue }
                if (Test-GameHelper $f.FullName.Substring($dir.FullName.Length + 1)) { continue }
                $names += $f.BaseName
            }
            if (-not $names.Count) { continue }
            $game = $dir.Name
            if (-not $games.ContainsKey($game)) { $games[$game] = @() }
            $games[$game] += $dir.FullName.TrimEnd('\')
            foreach ($n in ($names | Sort-Object -Unique)) {
                if (-not $exes.ContainsKey($n)) { $exes[$n] = @() }
                if ($exes[$n] -notcontains $game) { $exes[$n] += $game }
            }
        }
    }
    @{ Games = $games; Exes = $exes; Missing = $missing }
}

# A cheap fingerprint of the games folders: each game folder's name and last change. It changes
# when a game folder is added, removed or renamed, or files are added to or removed from a game
# folder's top level (where installers put the game's program), so the logger can rescan then
# instead of waiting for its regular rescan.
function Get-GameFoldersStamp($Folders) {
    $parts = foreach ($raw in $Folders) {
        $root = [Environment]::ExpandEnvironmentVariables([string]$raw)
        if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) { "$raw|missing"; continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $dir.FullName + '|' + $dir.LastWriteTimeUtc.Ticks
        }
    }
    @($parts) -join "`n"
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

# GET /api/games: {"folders":[{"path","found"}],"installed":[names],"playing":[names],
#                  "sessions":[[game, start, end, hours, kWh], ...]} (times local, oldest first)
function Format-GamesJson($Folders, $Catalog, $Sessions, $Playing) {
    $folders = foreach ($f in $Folders) {
        $found = if ($Catalog.Missing -contains $f) { 'false' } else { 'true' }
        '{"path":' + (ConvertTo-JsonString ([Environment]::ExpandEnvironmentVariables([string]$f))) + ',"found":' + $found + '}'
    }
    $installed = foreach ($g in ($Catalog.Games.Keys | Sort-Object)) { ConvertTo-JsonString $g }
    $playing = foreach ($g in $Playing) { if ($g) { ConvertTo-JsonString $g } }
    $rows = foreach ($s in (Get-CountedSessions $Sessions)) {
        '[' + (ConvertTo-JsonString $s.Game) + ',"' + $s.Start.ToString($GameJsonTimeFormat, $Inv) + '","' +
            $s.End.ToString($GameJsonTimeFormat, $Inv) + '",' + (Num ($s.Sec / 3600) 4) + ',' + (Num ($s.Wh / 1000) 5) + ']'
    }
    '{"folders":[' + (@($folders) -join ',') + '],"installed":[' + (@($installed) -join ',') + '],"playing":[' +
        (@($playing) -join ',') + '],"sessions":[' + (@($rows) -join ',') + ']}'
}
