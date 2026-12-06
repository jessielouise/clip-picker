<#
.SYNOPSIS
  Joins several kill clips into one reel with exact cuts and no repeated footage.

.DESCRIPTION
  Clips are sorted by their filename timestamp (roughly each clip's END time).
  By default only the last -Keep seconds of each clip are used, and overlap with the
  previous clip is trimmed away:
      start_i = max(dur_i - Keep, dur_i - (time_i - time_(i-1)))
  -Full keeps every clip whole instead.

  The reel is re-encoded (one filter_complex concat) so cuts are frame-exact and the
  seams have no timestamp glitches. Encoder: h264_nvenc (-preset p5 -cq 19), falling
  back to libx264 (-crf 18 -preset veryfast). Audio is AAC; if any clip lacks audio,
  the reel is silent (-an). Size, frame rate and SAR follow the first clip.

  Default output: <NVIDIA save folder>\<Game>\<Game> <date> - <N>-kill reel <time>.mp4
  Prints REEL, DURATION, SIZE_MB and ENCODER lines.

.PARAMETER Clips
  Clip paths (any order). Pass them as separate arguments; comma-joined also works.
.PARAMETER Keep
  Seconds kept from the end of each clip (default 12).
.PARAMETER Full
  Keep whole clips (no Keep trim, no overlap trim).
.PARAMETER Out
  Output file path (optional).
.PARAMETER Game
  Game name used for the default folder and filename (default: from the first clip's name).
.PARAMETER TargetMB
  Aim for a file of about this size, e.g. 10, 50 or 500 for Discord upload limits.
  Sets the video bitrate from the reel's length, and lowers the resolution if needed.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File make-reel.ps1 "C:\...\a.mp4" "C:\...\b.mp4" -Keep 10
#>
param(
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
    [string[]]$Clips,
    [double]$Keep = 12,
    [switch]$Full,
    [string]$Out = '',
    [string]$Game = '',
    [double]$TargetMB = 0
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

# ---- resolve inputs ---------------------------------------------------------
$paths = @()
foreach ($c in @($Clips)) {
    if (-not $c) { continue }
    if (Test-Path -LiteralPath $c -PathType Leaf) { $paths += $c; continue }
    if ($c.Contains(',')) {
        foreach ($part in $c.Split(',')) {
            $p = $part.Trim().Trim('"').Trim("'")
            if ($p) { $paths += $p }
        }
        continue
    }
    $paths += $c
}

$items = @()
foreach ($p in $paths) {
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        Write-Output "CLIP_NOT_FOUND: $p"
        exit 1
    }
    $items += Get-Item -LiteralPath $p
}
if ($items.Count -lt 1) {
    Write-Output 'Usage: make-reel.ps1 <clip1.mp4> <clip2.mp4> [...] [-Keep 12] [-Full] [-TargetMB 10] [-Out path]'
    exit 1
}

$tools = Get-FFTools
$ffmpeg = $tools.ffmpeg
$ffprobe = $tools.ffprobe

$clipsInfo = @()
foreach ($it in $items) {
    $mi = Get-MediaInfo -FFprobe $ffprobe -Path $it.FullName
    if (-not $mi.Duration -or $mi.Duration -le 0) {
        Write-Output ('UNREADABLE_CLIP: ' + $it.FullName)
        exit 1
    }
    $clipsInfo += [pscustomobject]@{ File = $it; Time = (Get-ClipTime $it); Info = $mi }
}
$clipsInfo = @($clipsInfo | Sort-Object Time)

# ---- cut points -------------------------------------------------------------
$segments = @()
for ($i = 0; $i -lt $clipsInfo.Count; $i++) {
    $c = $clipsInfo[$i]
    $dur = [double]$c.Info.Duration
    $start = 0.0
    $gap = $null
    if (-not $Full) {
        $start = [math]::Max(0.0, $dur - $Keep)
        if ($i -gt 0) {
            $gap = ($c.Time - $clipsInfo[$i - 1].Time).TotalSeconds
            $start = [math]::Max($start, $dur - $gap)
        }
        # Always keep at least 1 s of every clip (e.g. near-duplicate timestamps).
        $start = [math]::Min($start, [math]::Max(0.0, $dur - 1.0))
    }
    $segments += [pscustomobject]@{
        N      = $i + 1
        Clip   = $c.File.Name
        Start  = [math]::Round($start, 3)
        Length = [math]::Round($dur - $start, 3)
        GapS   = $(if ($null -ne $gap) { [math]::Round($gap, 1) } else { '' })
    }
}

$total = 0.0
foreach ($s in $segments) { $total += $s.Length }

# ---- normalisation target (first clip) ---------------------------------------
$first = $clipsInfo[0].Info
$W = $first.Width
$H = $first.Height
if ($W -le 0 -or $H -le 0) { $W = 1920; $H = 1080 }
$fps = $first.Fps
$sar = '1'
if ($first.Sar -match '^(\d+):(\d+)$' -and [int]$Matches[1] -gt 0 -and [int]$Matches[2] -gt 0) {
    $sar = $Matches[1] + '/' + $Matches[2]
}

$allAudio = $true
foreach ($c in $clipsInfo) { if (-not $c.Info.HasAudio) { $allAudio = $false } }

# ---- bitrate for -TargetMB ---------------------------------------------------
$audioK = 160
$videoK = 0
if ($TargetMB -gt 0) {
    $audioK = 128
    if (-not $allAudio) { $audioK = 0 }
    # 1 MB = 1,000,000 bytes here, with ~8% headroom for the container.
    $totalK = ($TargetMB * 1000000 * 8 * 0.92) / 1000 / $total
    $videoK = [math]::Floor($totalK - $audioK)
    if ($videoK -lt 150) {
        Write-Output ('TARGET_TOO_SMALL: {0} MB cannot hold {1} s of video. Use a smaller -Keep, fewer clips, or a larger -TargetMB.' -f $TargetMB, [math]::Round($total, 1))
        exit 1
    }
    # Lower the resolution when the bitrate is too thin for the source size.
    $newH = $H
    if ($videoK -lt 1200) { $newH = [math]::Min($H, 480) }
    elseif ($videoK -lt 3500) { $newH = [math]::Min($H, 720) }
    elseif ($videoK -lt 7000) { $newH = [math]::Min($H, 1080) }
    if ($newH -lt $H) {
        $W = [int]([math]::Round($W * $newH / $H / 2) * 2)
        $H = [int]$newH
    }
}

# ---- output path -------------------------------------------------------------
if (-not $Game) { $Game = Get-ClipGame $clipsInfo[0].File }
if (-not $Out) {
    $folders = Get-NvidiaFolders
    $dir = Join-Path $folders.SaveFolder $Game
    $t0 = $clipsInfo[0].Time
    $name = '{0} {1} - {2}-kill reel {3}' -f $Game, $t0.ToString('yyyy.MM.dd', $script:Inv), $clipsInfo.Count, $t0.ToString('HH.mm.ss', $script:Inv)
    if ($TargetMB -gt 0) { $name += (' (' + (Format-Num $TargetMB '0.#') + 'MB)') }
    $Out = Join-Path $dir ($name + '.mp4')
    $k = 2
    while (Test-Path -LiteralPath $Out) {
        $Out = Join-Path $dir ('{0} ({1}).mp4' -f $name, $k)
        $k++
    }
}
$outDir = Split-Path -Parent $Out
if ($outDir -and -not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }

# ---- filter graph --------------------------------------------------------------
$inArgs = @()
$chains = @()
$concatIn = ''
for ($i = 0; $i -lt $clipsInfo.Count; $i++) {
    $s = $segments[$i]
    if ($s.Start -gt 0) { $inArgs += @('-ss', (Format-Num $s.Start '0.###')) }
    $inArgs += @('-t', (Format-Num $s.Length '0.###'), '-i', $clipsInfo[$i].File.FullName)

    $chains += ('[{0}:v:0]setpts=PTS-STARTPTS,scale={1}:{2}:force_original_aspect_ratio=decrease,pad={1}:{2}:(ow-iw)/2:(oh-ih)/2,setsar={3},fps={4},format=yuv420p[v{0}]' -f $i, $W, $H, $sar, $fps)
    $concatIn += ('[v{0}]' -f $i)
    if ($allAudio) {
        $chains += ('[{0}:a:0]asetpts=PTS-STARTPTS,aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo[a{0}]' -f $i)
        $concatIn += ('[a{0}]' -f $i)
    }
}
if ($allAudio) {
    $chains += ('{0}concat=n={1}:v=1:a=1[vout][aout]' -f $concatIn, $clipsInfo.Count)
} else {
    $chains += ('{0}concat=n={1}:v=1:a=0[vout]' -f $concatIn, $clipsInfo.Count)
}
$filter = $chains -join ';'

$mapArgs = @('-map', '[vout]')
if ($allAudio) {
    $mapArgs += @('-map', '[aout]', '-c:a', 'aac', '-b:a', ('{0}k' -f $audioK))
} else {
    $mapArgs += @('-an')
}

function Get-VideoArgs {
    param([string]$Encoder)
    if ($Encoder -eq 'h264_nvenc') {
        if ($videoK -gt 0) {
            return @('-c:v', 'h264_nvenc', '-preset', 'p5', '-rc', 'vbr', '-b:v', ('{0}k' -f $videoK),
                     '-maxrate', ('{0}k' -f [math]::Floor($videoK * 1.3)), '-bufsize', ('{0}k' -f ($videoK * 2)))
        }
        return @('-c:v', 'h264_nvenc', '-preset', 'p5', '-rc', 'vbr', '-cq', '19', '-b:v', '0')
    }
    if ($videoK -gt 0) {
        return @('-c:v', 'libx264', '-preset', 'veryfast', '-b:v', ('{0}k' -f $videoK),
                 '-maxrate', ('{0}k' -f [math]::Floor($videoK * 1.3)), '-bufsize', ('{0}k' -f ($videoK * 2)))
    }
    return @('-c:v', 'libx264', '-crf', '18', '-preset', 'veryfast')
}

Write-Output ($segments | Format-Table -AutoSize | Out-String -Width 400)

$used = $null
foreach ($enc in @('h264_nvenc', 'libx264')) {
    if (Test-Path -LiteralPath $Out) { Remove-Item -LiteralPath $Out -Force }
    $ffArgs = @('-hide_banner', '-loglevel', 'error', '-y') + $inArgs +
              @('-filter_complex', $filter) + $mapArgs + (Get-VideoArgs $enc) +
              @('-pix_fmt', 'yuv420p', '-movflags', '+faststart', $Out)
    $r = Invoke-Native -Exe $ffmpeg -Arguments $ffArgs
    if ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath $Out) -and (Get-Item -LiteralPath $Out).Length -gt 0) {
        $used = $enc
        break
    }
    if ($enc -eq 'h264_nvenc') { Write-Output 'h264_nvenc failed or unavailable; retrying with libx264...' }
}

if (-not $used) {
    if (Test-Path -LiteralPath $Out) { Remove-Item -LiteralPath $Out -Force }
    Write-Output 'REEL_FAILED: ffmpeg could not encode the reel (see errors above).'
    exit 1
}

$outInfo = Get-MediaInfo -FFprobe $ffprobe -Path $Out
$size = (Get-Item -LiteralPath $Out).Length
Write-Output ('REEL: ' + $Out)
Write-Output ('DURATION: ' + (Format-Num $outInfo.Duration '0.0') + ' s')
Write-Output ('SIZE_MB: ' + (Format-Num ($size / 1MB) '0.0'))
Write-Output ('ENCODER: ' + $used)
if ($TargetMB -gt 0) {
    Write-Output ('TARGET: ' + (Format-Num $TargetMB '0.#') + ' MB, video ' + $videoK + ' kbps, ' + $W + 'x' + $H)
    if (($size / 1000000) -gt $TargetMB) { Write-Output 'WARNING: over target size; rerun with a slightly lower -TargetMB.' }
}
