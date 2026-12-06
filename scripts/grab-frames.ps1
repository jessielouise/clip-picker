<#
.SYNOPSIS
  Finds recent game clips, estimates the kill moment in each, and extracts review stills.

.DESCRIPTION
  Looks in NVIDIA app Highlights (Temp) and saved folders, AMD ReLive, Xbox Game Bar
  Captures, Medal and OBS on Windows; OBS (Movies) and screen recordings on macOS; or in -Path. For every clip it finds the kill moment from the
  loudness spike of the shot / elimination sound, then writes into %TEMP%\clip-picker\<stamp>\:
    NN-sheet.jpg  4x2 contact sheet across the whole clip (480 px tiles)
    NN-kill.jpg   full frame (1280 px) just after the detected kill
    NN-strip.jpg  6 frames, 1 s before to 1.5 s after the kill (640 px each, 3x2)
    NN-end97.jpg  full frame (1280 px) at 97% (kill feed, XP and quest pops)

  Output: one block per clip, then "STREAK n: ..." lines for multi-kill streaks, then
  "FRAMES_DIR: <path>". Prints NO_CLIPS when nothing matches.

.PARAMETER Hours
  Only clips written in the last N hours (default 24; decimals fine, 0.5 = 30 min, 168 = a week).
  Ignored for -Path unless given.
.PARAMETER Since
  Only clips written at or after this local time, "yyyy-MM-dd HH:mm" (or "yyyy-MM-dd").
.PARAMETER Until
  Only clips written before this local time (a bare date = through the end of that day).
  Since/Until override -Hours.
.PARAMETER Game
  Only clips whose folder or filename contains this text, e.g. Fortnite.
.PARAMETER Recorder
  All (default), NVIDIA, AMD, Xbox, Medal, OBS or macOS (screen recordings).
.PARAMETER Path
  A clip file or a folder of clips to review instead of the recorder folders.
.PARAMETER StreakGap
  Clips whose timestamps are at most this many seconds apart share a streak id (default 45).
.PARAMETER Max
  Review at most this many clips, newest first (default 40).
.PARAMETER IncludeSaved
  NVIDIA only: also look in the NVIDIA save folder. Other recorders' folders are always searched.
.PARAMETER NewOnly
  Skip clips already looked at in an earlier review (from the clip-picker history).
.PARAMETER NoKillDetect
  Skip the loudness scan and assume the kill is at 85% of each clip.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File grab-frames.ps1 -Hours 6 -Game Fortnite
#>
param(
    [double]$Hours = 24,
    [string]$Since = '',
    [string]$Until = '',
    [string]$Game = '',
    [ValidateSet('All', 'NVIDIA', 'AMD', 'Xbox', 'Medal', 'OBS', 'macOS')][string]$Recorder = 'All',
    [string]$Path = '',
    [int]$StreakGap = 45,
    [int]$Max = 40,
    [switch]$IncludeSaved,
    [switch]$NewOnly,
    [switch]$NoKillDetect
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$useCutoff = $true
$tw = Get-TimeWindow -LastHours $Hours -Since $Since -Until $Until
$searched = @()
$found = @()   # objects: File, Recorder, Role

function Get-ClipFiles {
    param([string]$Root, [bool]$Recurse = $true)
    if (-not $Root -or -not (Test-Path -LiteralPath $Root)) { return @() }
    return @(Get-ChildItem -LiteralPath $Root -Recurse:$Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -match '^\.(mp4|mkv|mov)$' })
}

if ($Path) {
    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Output "PATH_NOT_FOUND: $Path"
        exit 1
    }
    $item = Get-Item -LiteralPath $Path
    $files = @()
    if ($item.PSIsContainer) { $files = @(Get-ClipFiles $item.FullName) } else { $files = @($item) }
    foreach ($f in $files) { $found += [pscustomobject]@{ File = $f; Recorder = 'Path'; Role = 'Path' } }
    $searched += $item.FullName
    if (-not ($PSBoundParameters.ContainsKey('Hours') -or $Since -or $Until)) { $useCutoff = $false }
} else {
    $sources = @(Get-ClipSources -Recorder $Recorder)
    foreach ($s in $sources) {
        if ($s.Recorder -eq 'NVIDIA' -and $s.Role -eq 'Saved' -and -not $IncludeSaved) { continue }
        $searched += ('{0} {1}: {2}{3}' -f $s.Recorder, $s.Role, $s.Path, $(if ($s.Exists) { '' } else { ' (missing)' }))
        if (-not $s.Exists) { continue }
        foreach ($f in @(Get-ClipFiles $s.Path $s.Recurse)) {
            $found += [pscustomobject]@{ File = $f; Recorder = $s.Recorder; Role = $s.Role }
        }
    }
}

if ($Game) { $found = @($found | Where-Object { $_.File.FullName -like "*$Game*" }) }
if ($useCutoff -and $tw) { $found = @($found | Where-Object { $_.File.LastWriteTime -ge $tw.From -and $_.File.LastWriteTime -lt $tw.To }) }

# De-duplicate by name+size (the same clip can be in Temp and in a saved folder).
$seen = @{}
$unique = @()
foreach ($x in $found) {
    $k = $x.File.Name + '|' + $x.File.Length
    if (-not $seen.ContainsKey($k)) { $seen[$k] = $true; $unique += $x }
}
$found = $unique

# What earlier reviews saw / rated (key = name|size).
$history = @(Get-History)
$lastSeen = $null
$prevTier = @{}
$seenKeys = @{}
foreach ($h in $history) {
    $key = Get-ClipKey $h.Name $h.Size
    $seenKeys[$key] = $true
    if ($h.Action -eq 'rated' -and $h.Tier) { $prevTier[$key] = $h.Tier + ' (' + $h.When.Substring(0, 10) + ')' }
    if ($h.Action -eq 'seen') { $lastSeen = $h.When }
}
if ($lastSeen) { Write-Output ('LAST_REVIEW: ' + $lastSeen) }
if ($NewOnly) {
    $before = $found.Count
    $found = @($found | Where-Object { -not $seenKeys.ContainsKey((Get-ClipKey $_.File.Name $_.File.Length)) })
    Write-Output ('NEW_ONLY: {0} of {1} clip(s) not reviewed before' -f $found.Count, $before)
    if ($found.Count -eq 0 -and $before -gt 0) {
        Write-Output 'NO_NEW_CLIPS'
        exit 0
    }
}

if ($found.Count -eq 0) {
    Write-Output 'NO_CLIPS'
    Write-Output 'Searched:'
    foreach ($s in $searched) { Write-Output ('  ' + $s) }
    if ($useCutoff -and $tw) { Write-Output ('Window: ' + $tw.Label + '. Try a wider -Hours / -Since, -IncludeSaved, or -Path <folder>.') }
    exit 0
}

$tools = Get-FFTools
$ffmpeg = $tools.ffmpeg
$ffprobe = $tools.ffprobe

# Newest -Max clips, then oldest-first so N follows the match timeline.
$clips = @()
foreach ($x in $found) {
    $clips += [pscustomobject]@{ File = $x.File; Recorder = $x.Recorder; Time = (Get-ClipTime $x.File); Game = (Get-ClipGame $x.File) }
}
$clips = @($clips | Sort-Object Time -Descending | Select-Object -First $Max | Sort-Object Time)

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$framesDir = Join-Path (Join-Path (Get-TempDir) 'clip-picker') $stamp
New-Item -ItemType Directory -Path $framesDir -Force | Out-Null

$rows = @()
$rowsByPath = @{}
$timeOf = @{}
$n = 0
$streak = 0
$prev = $null
foreach ($c in $clips) {
    $n++
    $info = Get-MediaInfo -FFprobe $ffprobe -Path $c.File.FullName
    if (-not $info.Duration -or $info.Duration -le 0) {
        Write-Warning ('Skipping unreadable clip: ' + $c.File.FullName)
        continue
    }
    $dur = [double]$info.Duration

    if ($null -eq $prev -or $prev.Game -ne $c.Game -or ($c.Time - $prev.Time).TotalSeconds -gt $StreakGap) {
        $streak++
    }
    $prev = $c

    if ($NoKillDetect) {
        $km = [pscustomobject]@{ Time = [math]::Round($dur * 0.85, 2); Confidence = 'guess'; Rise = 0.0; Alternatives = '' }
    } else {
        $km = Get-KillMoment -FFmpeg $ffmpeg -Path $c.File.FullName -Duration $dur -HasAudio $info.HasAudio
    }

    $tag = '{0:D2}' -f $n
    $sheet = Join-Path $framesDir "$tag-sheet.jpg"
    $killJpg = Join-Path $framesDir "$tag-kill.jpg"
    $strip = Join-Path $framesDir "$tag-strip.jpg"
    $end97 = Join-Path $framesDir "$tag-end97.jpg"

    # 8 evenly spaced frames tiled 4x2.
    $vf = 'fps=' + (Format-Num (8.0 / $dur) '0.######') + ',scale=480:-2,tile=4x2'
    $null = Invoke-Native -Exe $ffmpeg -Arguments @('-hide_banner', '-loglevel', 'error', '-y',
        '-i', $c.File.FullName, '-vf', $vf, '-frames:v', '1', '-q:v', '3', $sheet)
    $null = Save-Frame -FFmpeg $ffmpeg -Path $c.File.FullName -At ([math]::Min($km.Time + 0.15, $dur - 0.05)) -Out $killJpg
    $null = Save-KillStrip -FFmpeg $ffmpeg -Path $c.File.FullName -At $km.Time -Duration $dur -Out $strip
    $null = Save-Frame -FFmpeg $ffmpeg -Path $c.File.FullName -At ($dur * 0.97) -Out $end97

    $missing = @()
    foreach ($p in @($sheet, $killJpg, $strip, $end97)) { if (-not (Test-Path -LiteralPath $p)) { $missing += $p } }
    if ($missing.Count -gt 0) { Write-Warning ('Frame extraction failed for: ' + ($missing -join ', ')) }

    $ck = Get-ClipKey $c.File.Name $c.File.Length
    $rated = 'new'
    if ($prevTier.ContainsKey($ck)) { $rated = $prevTier[$ck] } elseif ($seenKeys.ContainsKey($ck)) { $rated = 'seen before' }
    $timeOf[$n] = $c.Time
    $rowsByPath[$c.File.FullName] = $true
    $rows += [pscustomobject]@{
        N         = $n
        Recorder  = $c.Recorder
        Game      = $c.Game
        Time      = $c.Time.ToString('yyyy-MM-dd HH:mm:ss', $script:Inv)
        Kind      = Get-ClipKind $c.File.Name
        Seconds   = [math]::Round($dur, 1)
        MB        = [math]::Round($c.File.Length / 1MB, 1)
        Streak    = $streak
        Rated     = $rated
        Kill      = $km.Time
        KillConf  = $km.Confidence
        KillAlt   = $km.Alternatives
        File      = $c.File.FullName
        Sheet     = $sheet
        KillFrame = $killJpg
        KillStrip = $strip
        End97     = $end97
    }
}

if ($rows.Count -eq 0) {
    Write-Output 'NO_CLIPS'
    Write-Output 'Clips were found but none could be read by ffprobe.'
    Remove-Item -LiteralPath $framesDir -Recurse -Force -ErrorAction SilentlyContinue
    exit 0
}

Write-Output 'SEARCHED:'
foreach ($s in $searched) { Write-Output ('  ' + $s) }
Write-Output ($rows | Format-List | Out-String -Width 400)

$groups = $rows | Group-Object Streak | Sort-Object { [int]$_.Name }
foreach ($g in $groups) {
    $kills = @($g.Group | Where-Object { $_.Kind -ne 'Death' })
    if ($kills.Count -ge 2) {
        $span = [int]($timeOf[$kills[$kills.Count - 1].N] - $timeOf[$kills[0].N]).TotalSeconds
        $line = 'STREAK {0}: {1} kills, clips {2} (over ~{3} s)' -f $g.Name, $kills.Count, (($kills | ForEach-Object { $_.N }) -join ', '), $span
        $deaths = @($g.Group | Where-Object { $_.Kind -eq 'Death' })
        if ($deaths.Count -gt 0) { $line += ' - died in clip ' + (($deaths | ForEach-Object { $_.N }) -join ', ') }
        Write-Output $line
    }
}

foreach ($c in $clips) {
    if ($rowsByPath.ContainsKey($c.File.FullName)) { Add-HistoryRecord -File $c.File -Action 'seen' }
}

Write-Output ('FRAMES_DIR: ' + $framesDir)
