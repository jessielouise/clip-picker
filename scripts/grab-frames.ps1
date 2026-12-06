<#
.SYNOPSIS
  Finds recent NVIDIA Highlights clips and extracts review stills for each one.

.DESCRIPTION
  For every clip it writes, into %TEMP%\clip-picker\<timestamp>\:
    NN-sheet.jpg  4x2 contact sheet across the whole clip (480 px tiles)
    NN-end85.jpg  full frame (1280 px wide) at 85% of the clip
    NN-end97.jpg  full frame (1280 px wide) at 97% of the clip
  The kill usually lands 80-95% of the way through an auto clip.

  Output: one block per clip (N, Game, Time, Kind, Seconds, MB, Streak, File, Sheet, End85, End97),
  then a "STREAK n: k kills, clips a, b, c" line per multi-kill streak, then "FRAMES_DIR: <path>".
  Prints NO_CLIPS when nothing matches.

.PARAMETER Hours
  Only clips written in the last N hours (default 24). Ignored for -Path unless given explicitly.
.PARAMETER Game
  Game folder under Highlights, e.g. Fortnite. Default: every game folder.
.PARAMETER Path
  A clip file or a folder of clips to review instead of the Highlights folder.
.PARAMETER StreakGap
  Clips whose timestamps are at most this many seconds apart share a streak id (default 45).
.PARAMETER Max
  Review at most this many clips, newest first (default 40).
.PARAMETER IncludeSaved
  Also look in the NVIDIA save folder (clips the player already saved).

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File grab-frames.ps1 -Hours 6 -Game Fortnite
#>
param(
    [double]$Hours = 24,
    [string]$Game = '',
    [string]$Path = '',
    [int]$StreakGap = 45,
    [int]$Max = 40,
    [switch]$IncludeSaved
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$folders = Get-NvidiaFolders
$cutoff = (Get-Date).AddHours(-1 * $Hours)
$useCutoff = $true
$searched = @()
$files = @()

function Get-ClipFiles {
    param([string]$Root)
    if (-not (Test-Path -LiteralPath $Root)) { return @() }
    return @(Get-ChildItem -LiteralPath $Root -Filter '*.mp4' -Recurse -File -ErrorAction SilentlyContinue)
}

if ($Path) {
    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Output "PATH_NOT_FOUND: $Path"
        exit 1
    }
    $item = Get-Item -LiteralPath $Path
    if ($item.PSIsContainer) {
        $files = @(Get-ClipFiles $item.FullName)
    } else {
        $files = @($item)
    }
    $searched += $item.FullName
    if (-not $PSBoundParameters.ContainsKey('Hours')) { $useCutoff = $false }
} else {
    $roots = @()
    if ($Game) {
        $roots += (Join-Path $folders.Highlights $Game)
        if ($IncludeSaved) { $roots += (Join-Path $folders.SaveFolder $Game) }
    } else {
        $roots += $folders.Highlights
        if ($IncludeSaved) { $roots += $folders.SaveFolder }
    }
    foreach ($r in $roots) {
        $searched += $r
        $files += @(Get-ClipFiles $r)
    }
}

if ($useCutoff) { $files = @($files | Where-Object { $_.LastWriteTime -ge $cutoff }) }
# De-duplicate by name+size (the same clip can be in Highlights and the save folder).
$seen = @{}
$unique = @()
foreach ($f in $files) {
    $k = $f.Name + '|' + $f.Length
    if (-not $seen.ContainsKey($k)) { $seen[$k] = $true; $unique += $f }
}
$files = $unique

if ($files.Count -eq 0) {
    Write-Output 'NO_CLIPS'
    Write-Output ('Searched: ' + ($searched -join '; '))
    if ($useCutoff) { Write-Output ("Window: last $Hours hour(s). Try a larger -Hours, -IncludeSaved, or -Path <folder>.") }
    Write-Output ('NVIDIA save folder: ' + $folders.SaveFolder)
    exit 0
}

$tools = Get-FFTools
$ffmpeg = $tools.ffmpeg
$ffprobe = $tools.ffprobe

# Newest -Max clips, then oldest-first so N follows the match timeline.
$clips = @()
foreach ($f in $files) {
    $clips += [pscustomobject]@{ File = $f; Time = (Get-ClipTime $f); Game = (Get-ClipGame $f) }
}
$clips = @($clips | Sort-Object Time -Descending | Select-Object -First $Max | Sort-Object Time)

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$framesDir = Join-Path (Join-Path $env:TEMP 'clip-picker') $stamp
New-Item -ItemType Directory -Path $framesDir -Force | Out-Null

$rows = @()
$timeOf = @{}
$n = 0
$streak = 0
$prev = $null
foreach ($c in $clips) {
    $n++
    $info = Get-MediaInfo -FFprobe $ffprobe -Path $c.File.FullName
    if (-not $info.Duration -or $info.Duration -le 0) {
        Write-Warning ("Skipping unreadable clip: " + $c.File.FullName)
        continue
    }
    $dur = [double]$info.Duration

    if ($null -eq $prev -or $prev.Game -ne $c.Game -or ($c.Time - $prev.Time).TotalSeconds -gt $StreakGap) {
        $streak++
    }
    $prev = $c

    $tag = '{0:D2}' -f $n
    $sheet = Join-Path $framesDir "$tag-sheet.jpg"
    $end85 = Join-Path $framesDir "$tag-end85.jpg"
    $end97 = Join-Path $framesDir "$tag-end97.jpg"

    # 8 evenly spaced frames tiled 4x2.
    $vf = 'fps=' + (Format-Num (8.0 / $dur) '0.######') + ',scale=480:-2,tile=4x2'
    $null = Invoke-Native -Exe $ffmpeg -Arguments @('-hide_banner', '-loglevel', 'error', '-y',
        '-i', $c.File.FullName, '-vf', $vf, '-frames:v', '1', '-q:v', '3', $sheet)

    foreach ($pair in @(@(0.85, $end85), @(0.97, $end97))) {
        $at = Format-Num ($dur * $pair[0]) '0.###'
        $null = Invoke-Native -Exe $ffmpeg -Arguments @('-hide_banner', '-loglevel', 'error', '-y',
            '-ss', $at, '-i', $c.File.FullName, '-frames:v', '1', '-vf', 'scale=1280:-2', '-q:v', '2', $pair[1])
    }

    $missing = @()
    foreach ($p in @($sheet, $end85, $end97)) { if (-not (Test-Path -LiteralPath $p)) { $missing += $p } }
    if ($missing.Count -gt 0) { Write-Warning ("Frame extraction failed for: " + ($missing -join ', ')) }

    $timeOf[$n] = $c.Time
    $rows += [pscustomobject]@{
        N       = $n
        Game    = $c.Game
        Time    = $c.Time.ToString('yyyy-MM-dd HH:mm:ss', $script:Inv)
        Kind    = Get-ClipKind $c.File.Name
        Seconds = [math]::Round($dur, 1)
        MB      = [math]::Round($c.File.Length / 1MB, 1)
        Streak  = $streak
        File    = $c.File.FullName
        Sheet   = $sheet
        End85   = $end85
        End97   = $end97
    }
}

if ($rows.Count -eq 0) {
    Write-Output 'NO_CLIPS'
    Write-Output 'Clips were found but none could be read by ffprobe.'
    Remove-Item -LiteralPath $framesDir -Recurse -Force -ErrorAction SilentlyContinue
    exit 0
}

Write-Output ('HIGHLIGHTS: ' + $folders.Highlights)
Write-Output ('SAVE_FOLDER: ' + $folders.SaveFolder)
Write-Output ($rows | Format-List | Out-String -Width 400)

$groups = $rows | Group-Object Streak | Sort-Object { [int]$_.Name }
foreach ($g in $groups) {
    $kills = @($g.Group | Where-Object { $_.Kind -eq 'Kill' })
    if ($kills.Count -ge 2) {
        $span = [int]($timeOf[$kills[$kills.Count - 1].N] - $timeOf[$kills[0].N]).TotalSeconds
        $line = 'STREAK {0}: {1} kills, clips {2} (over ~{3} s)' -f $g.Name, $kills.Count, (($kills | ForEach-Object { $_.N }) -join ', '), $span
        $deaths = @($g.Group | Where-Object { $_.Kind -eq 'Death' })
        if ($deaths.Count -gt 0) { $line += ' - died in clip ' + (($deaths | ForEach-Object { $_.N }) -join ', ') }
        Write-Output $line
    }
}

Write-Output ('FRAMES_DIR: ' + $framesDir)
