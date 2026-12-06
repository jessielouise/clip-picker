<#
.SYNOPSIS
  Turns one or more kill clips into a tight video: cut around each kill, with optional
  slow-mo, smooth transitions, a vertical 9:16 copy and an auto thumbnail.

.DESCRIPTION
  Clips are sorted by time. For each clip the kill moment comes from -KillAt or from the
  loudness spike of the shot / elimination sound (same detection as grab-frames.ps1), and the
  cut keeps -Lead seconds before the kill and -Tail seconds after it, so there is no dead time.
  When two kills are close together, the second cut starts exactly where the first ended in
  real time, so the footage plays on continuously with no repeats (a hard cut, no transition).

  Everything is re-encoded in one ffmpeg pass for exact cuts: h264_nvenc (-preset p5 -cq 19)
  first, then libx264 (-crf 18 -preset veryfast). Audio is AAC; if any clip lacks audio the
  result is silent. Size, frame rate and SAR follow the first clip.

  Default output: <save folder>\<Game>\<Game> <date> - <N>-kill reel <time>.mp4
  (one clip: "... - kill <time>.mp4"). The save folder is the NVIDIA app's save folder, or
  Videos\Clips when the NVIDIA app isn't set up, plus "... thumb.jpg" and, with -Vertical, "... vertical.mp4".
  Prints REEL, DURATION, SIZE_MB, ENCODER, THUMB and VERTICAL lines.

.PARAMETER Clips
  Clip paths, any order. Separate arguments; comma-joined also works.
.PARAMETER KillAt
  Kill times in seconds from each clip's start, in clip-time order, comma-separated.
  Use "auto" for any clip to keep the detected time, e.g. "16.4,auto,17.1".
.PARAMETER Lead
  Seconds kept before each kill (default 4.5).
.PARAMETER Tail
  Seconds kept after each kill (default 2.5).
.PARAMETER Keep
  Old behaviour: keep the last N seconds of each clip instead of cutting around the kill.
.PARAMETER Full
  Keep whole clips (no trimming at all).
.PARAMETER SlowMo
  Play 0.5 s before to 0.7 s after each kill in slow motion.
.PARAMETER SlowFactor
  Slow-mo speed, 0.25-0.9 (default 0.5 = half speed).
.PARAMETER Transition
  Transition between separate kills: fade (default), fadeblack, dissolve, wipeleft, slideleft,
  smoothleft, circleopen, zoomin, ... or none for hard cuts.
.PARAMETER FadeSec
  Transition length in seconds (default 0.3).
.PARAMETER Vertical
  Also make a 1080x1920 (9:16) copy for TikTok, YouTube Shorts and Reels.
.PARAMETER VerticalStyle
  crop (default): fill the screen with the centre of the frame (where the crosshair is).
  fit: whole frame in the middle over a blurred background (keeps the kill feed visible).
.PARAMETER NoThumb
  Don't make a thumbnail.
.PARAMETER ThumbClip
  Which clip (1-based, in time order) the thumbnail comes from. Default: the last kill.
.PARAMETER Out
  Output file path (optional).
.PARAMETER Game
  Game name for the default folder and filename (default: from the first clip).
.PARAMETER TargetMB
  Aim for about this many MB (e.g. 10, 50, 500 for Discord). Applies to the vertical copy too.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File make-reel.ps1 "C:\...\a.mp4" "C:\...\b.mp4" -SlowMo -Vertical
#>
param(
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
    [string[]]$Clips,
    [string]$KillAt = '',
    [double]$Lead = 4.5,
    [double]$Tail = 2.5,
    [double]$Keep = 0,
    [switch]$Full,
    [switch]$SlowMo,
    [ValidateRange(0.25, 0.9)][double]$SlowFactor = 0.5,
    [ValidateSet('none', 'fade', 'fadeblack', 'fadewhite', 'dissolve', 'wipeleft', 'wiperight', 'slideleft', 'slideright',
                 'smoothleft', 'smoothright', 'circleopen', 'circleclose', 'radial', 'pixelize', 'zoomin')]
    [string]$Transition = 'fade',
    [double]$FadeSec = 0.3,
    [switch]$Vertical,
    [ValidateSet('crop', 'fit')][string]$VerticalStyle = 'crop',
    [switch]$NoThumb,
    [int]$ThumbClip = 0,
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
    if (-not (Test-Path -LiteralPath $c -PathType Leaf) -and $c.Contains(',')) {
        foreach ($part in $c.Split(',')) {
            $p = $part.Trim().Trim('"').Trim("'")
            if ($p) { $paths += $p }
        }
    } else {
        $paths += $c
    }
}
if ($paths.Count -lt 1) {
    Write-Output 'Usage: make-reel.ps1 <clip1.mp4> [<clip2.mp4> ...] [-SlowMo] [-Vertical] [-TargetMB 10] [-KillAt "16.4,auto"]'
    exit 1
}
$items = @()
foreach ($p in $paths) {
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        Write-Output "CLIP_NOT_FOUND: $p"
        exit 1
    }
    $items += Get-Item -LiteralPath $p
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
$count = $clipsInfo.Count

# ---- kill moments ---------------------------------------------------------------
$given = @()
if ($KillAt) { $given = @($KillAt.Split(',') | ForEach-Object { $_.Trim() }) }
$kills = @()
for ($i = 0; $i -lt $count; $i++) {
    $c = $clipsInfo[$i]
    $dur = [double]$c.Info.Duration
    $k = $null
    $conf = 'given'
    if ($i -lt $given.Count -and $given[$i] -and $given[$i] -ne 'auto') {
        $k = ConvertTo-Num $given[$i]
        if ($null -eq $k) {
            Write-Output ('BAD_KILLAT: "' + $given[$i] + '" is not a number of seconds.')
            exit 1
        }
        $k = [math]::Max(0.0, [math]::Min($k, $dur))
    }
    if ($null -eq $k) {
        $km = Get-KillMoment -FFmpeg $ffmpeg -Path $c.File.FullName -Duration $dur -HasAudio $c.Info.HasAudio
        $k = [double]$km.Time
        $conf = $km.Confidence
    }
    $kills += [pscustomobject]@{ Time = $k; Conf = $conf }
}

# ---- cut points -------------------------------------------------------------------
# Real-world timeline: a clip's filename time is roughly its END, so it starts at Time - dur.
$segs = @()
for ($i = 0; $i -lt $count; $i++) {
    $c = $clipsInfo[$i]
    $dur = [double]$c.Info.Duration
    $k = $kills[$i].Time
    $clipStart = $c.Time.AddSeconds(-1 * $dur)
    if ($Full) {
        $s = 0.0; $e = $dur
    } elseif ($Keep -gt 0) {
        $s = [math]::Max(0.0, $dur - $Keep); $e = $dur
    } else {
        $s = [math]::Max(0.0, $k - $Lead); $e = [math]::Min($dur, $k + $Tail)
    }

    $contiguous = $false
    if ($i -gt 0 -and -not $Full) {
        $p = $segs[$i - 1]
        $prevEnd = $p.ClipStart.AddSeconds($p.End)
        $thisStart = $clipStart.AddSeconds($s)
        if ($thisStart -lt $prevEnd.AddSeconds(0.15)) {
            # Overlaps (or touches) the previous cut: carry on from where it ended.
            $s = [math]::Max($s, ($prevEnd - $clipStart).TotalSeconds)
            $contiguous = $true
        }
    }
    $s = [math]::Max(0.0, [math]::Min($s, $dur - 1.0))
    if ($e -lt $s + 1.0) { $e = [math]::Min($dur, $s + 1.0) }
    $len = $e - $s

    # Slow-mo window, in seconds from the start of this cut.
    $slowA = -1.0; $slowB = -1.0
    $kl = $k - $s
    if ($SlowMo -and $kl -gt 0.3 -and $kl -lt $len - 0.2) {
        $slowA = [math]::Max(0.0, $kl - 0.5)
        $slowB = [math]::Min($len, $kl + 0.7)
    }
    $outLen = $len
    if ($slowA -ge 0) { $outLen = $len + ($slowB - $slowA) * (1.0 / $SlowFactor - 1.0) }

    $segs += [pscustomobject]@{
        N          = $i + 1
        Clip       = $c.File.Name
        Kill       = [math]::Round($k, 2)
        KillConf   = $kills[$i].Conf
        Start      = [math]::Round($s, 3)
        End        = [math]::Round($e, 3)
        Length     = [math]::Round($len, 3)
        OutLength  = [math]::Round($outLen, 3)
        HasSlow    = ($slowA -ge 0)
        SlowFrom   = $(if ($slowA -ge 0) { [math]::Round($slowA, 2) } else { '' })
        SlowTo     = $(if ($slowA -ge 0) { [math]::Round($slowB, 2) } else { '' })
        Join       = ''
        ClipStart  = $clipStart
    }
    if ($i -gt 0) {
        if ($contiguous -or $Transition -eq 'none') { $segs[$i].Join = 'cut' } else { $segs[$i].Join = $Transition }
    }
}

# ---- total length ------------------------------------------------------------------
$fades = @()
$total = $segs[0].OutLength
for ($i = 1; $i -lt $count; $i++) {
    $d = 0.0
    if ($segs[$i].Join -ne 'cut') { $d = [math]::Min($FadeSec, [math]::Min($total, $segs[$i].OutLength) / 2) }
    $fades += $d
    $total += $segs[$i].OutLength - $d
}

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
        Write-Output ('TARGET_TOO_SMALL: {0} MB cannot hold {1} s of video. Use fewer clips, a smaller -Lead, or a larger -TargetMB.' -f $TargetMB, [math]::Round($total, 1))
        exit 1
    }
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
    $dir = Join-Path (Get-OutputRoot) $Game
    $t0 = $clipsInfo[0].Time
    $date = $t0.ToString('yyyy.MM.dd', $script:Inv)
    $clock = $t0.ToString('HH.mm.ss', $script:Inv)
    if ($count -eq 1) { $name = '{0} {1} - kill {2}' -f $Game, $date, $clock }
    else { $name = '{0} {1} - {2}-kill reel {3}' -f $Game, $date, $count, $clock }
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
$outBase = Join-Path $outDir ([IO.Path]::GetFileNameWithoutExtension($Out))

# ---- filter graph --------------------------------------------------------------
$F = { param($v) Format-Num $v '0.###' }
$inArgs = @()
$chains = @()
$tempo = 'atempo=' + (& $F $SlowFactor)
if ($SlowFactor -lt 0.5) { $tempo = 'atempo=0.5,atempo=' + (& $F ($SlowFactor / 0.5)) }

for ($i = 0; $i -lt $count; $i++) {
    $sg = $segs[$i]
    if ($sg.Start -gt 0) { $inArgs += @('-ss', (& $F $sg.Start)) }
    $inArgs += @('-t', (& $F ($sg.Length + 0.1)), '-i', $clipsInfo[$i].File.FullName)
    $L = & $F $sg.Length

    $vBase = ('[{0}:v:0]setpts=PTS-STARTPTS,scale={1}:{2}:force_original_aspect_ratio=decrease,pad={1}:{2}:(ow-iw)/2:(oh-ih)/2,setsar={3},fps={4},format=yuv420p,trim=duration={5},setpts=PTS-STARTPTS' -f $i, $W, $H, $sar, $fps, $L)
    $aBase = ('[{0}:a:0]asetpts=PTS-STARTPTS,aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo,apad,atrim=duration={1},asetpts=PTS-STARTPTS' -f $i, $L)

    if ($sg.HasSlow) {
        # pre / slow / post pieces (skipping any that would be empty)
        $pieces = @()
        if ($sg.SlowFrom -gt 0.04) { $pieces += , @(0.0, [double]$sg.SlowFrom, $false) }
        $pieces += , @([double]$sg.SlowFrom, [double]$sg.SlowTo, $true)
        if ($sg.Length - $sg.SlowTo -gt 0.04) { $pieces += , @([double]$sg.SlowTo, [double]$sg.Length, $false) }
        $np = $pieces.Count
        $vSplit = ''; $aSplit = ''; $vJoin = ''; $aJoin = ''
        for ($j = 0; $j -lt $np; $j++) { $vSplit += ('[p{0}_{1}]' -f $i, $j); $aSplit += ('[r{0}_{1}]' -f $i, $j) }
        $chains += ($vBase + (',split={0}{1}' -f $np, $vSplit))
        if ($allAudio) { $chains += ($aBase + (',asplit={0}{1}' -f $np, $aSplit)) }
        for ($j = 0; $j -lt $np; $j++) {
            $pc = $pieces[$j]
            $trim = 'start={0}:end={1}' -f (& $F $pc[0]), (& $F $pc[1])
            if ($pc[2]) {
                $chains += ('[p{0}_{1}]trim={2},setpts=(PTS-STARTPTS)/{3},fps={4}[q{0}_{1}]' -f $i, $j, $trim, (& $F $SlowFactor), $fps)
                if ($allAudio) { $chains += ('[r{0}_{1}]atrim={2},asetpts=PTS-STARTPTS,{3}[s{0}_{1}]' -f $i, $j, $trim, $tempo) }
            } else {
                $chains += ('[p{0}_{1}]trim={2},setpts=PTS-STARTPTS[q{0}_{1}]' -f $i, $j, $trim)
                if ($allAudio) { $chains += ('[r{0}_{1}]atrim={2},asetpts=PTS-STARTPTS[s{0}_{1}]' -f $i, $j, $trim) }
            }
            $vJoin += ('[q{0}_{1}]' -f $i, $j)
            $aJoin += ('[s{0}_{1}]' -f $i, $j)
        }
        $chains += ('{0}concat=n={1}:v=1:a=0,fps={2}[sv{3}]' -f $vJoin, $np, $fps, $i)
        if ($allAudio) { $chains += ('{0}concat=n={1}:v=0:a=1[sa{2}]' -f $aJoin, $np, $i) }
    } else {
        $chains += ($vBase + ('[sv{0}]' -f $i))
        if ($allAudio) { $chains += ($aBase + ('[sa{0}]' -f $i)) }
    }
}

# Join the cuts: continuous footage gets a hard cut, separate kills get the transition.
$accV = 'sv0'; $accA = 'sa0'
$accLen = $segs[0].OutLength
for ($i = 1; $i -lt $count; $i++) {
    $d = $fades[$i - 1]
    if ($d -gt 0) {
        $chains += ('[{0}][sv{1}]xfade=transition={2}:duration={3}:offset={4}[jv{1}]' -f $accV, $i, $Transition, (& $F $d), (& $F ($accLen - $d)))
        if ($allAudio) { $chains += ('[{0}][sa{1}]acrossfade=d={2}[ja{1}]' -f $accA, $i, (& $F $d)) }
        $accLen += $segs[$i].OutLength - $d
    } else {
        if ($allAudio) {
            $chains += ('[{0}][{1}][sv{2}][sa{2}]concat=n=2:v=1:a=1[jt{2}][ja{2}]' -f $accV, $accA, $i)
        } else {
            $chains += ('[{0}][sv{1}]concat=n=2:v=1:a=0[jt{1}]' -f $accV, $i)
        }
        $chains += ('[jt{0}]fps={1}[jv{0}]' -f $i, $fps)
        $accLen += $segs[$i].OutLength
    }
    $accV = 'jv' + $i
    $accA = 'ja' + $i
}
$filter = $chains -join ';'

$pre = $inArgs + @('-filter_complex', $filter, '-map', ('[{0}]' -f $accV))
if ($allAudio) { $post = @('-map', ('[{0}]' -f $accA), '-c:a', 'aac', '-b:a', ('{0}k' -f $audioK)) } else { $post = @('-an') }
$post += @('-pix_fmt', 'yuv420p', '-movflags', '+faststart')

Write-Output ($segs | Select-Object N, Clip, Kill, KillConf, Start, End, SlowFrom, SlowTo, Join | Format-Table -AutoSize | Out-String -Width 400)

$used = Invoke-Encode -FFmpeg $ffmpeg -Pre $pre -Post $post -Out $Out -VideoK $videoK
if (-not $used) {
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

# ---- thumbnail ------------------------------------------------------------------
if (-not $NoThumb) {
    $ti = $count - 1
    if ($ThumbClip -ge 1 -and $ThumbClip -le $count) { $ti = $ThumbClip - 1 }
    $thumb = $outBase + ' thumb.jpg'
    $tc = $clipsInfo[$ti]
    $at = [math]::Min($kills[$ti].Time + 0.15, [double]$tc.Info.Duration - 0.05)
    if (Save-Frame -FFmpeg $ffmpeg -Path $tc.File.FullName -At $at -Out $thumb -Width 1280) {
        Write-Output ('THUMB: ' + $thumb)
    } else {
        Write-Output 'THUMB_FAILED'
    }
}

# ---- vertical 9:16 copy -----------------------------------------------------------
if ($Vertical) {
    $VW = 1080; $VH = 1920
    if ($videoK -gt 0 -and $videoK -lt 3500) { $VW = 720; $VH = 1280 }
    if ($VerticalStyle -eq 'fit') {
        $vfil = ('[0:v]split=2[bg0][fg0];[bg0]scale={0}:{1}:force_original_aspect_ratio=increase,crop={0}:{1},boxblur=20:2[bg];[fg0]scale={0}:-2[fg];[bg][fg]overlay=(W-w)/2:(H-h)/2,setsar=1,format=yuv420p[v]' -f $VW, $VH)
    } else {
        $vfil = ('[0:v]crop=trunc(ih*9/16/2)*2:ih,scale={0}:{1},setsar=1,format=yuv420p[v]' -f $VW, $VH)
    }
    $vOut = $outBase + ' vertical.mp4'
    $vPre = @('-i', $Out, '-filter_complex', $vfil, '-map', '[v]')
    if ($allAudio) { $vPost = @('-map', '0:a:0', '-c:a', 'copy') } else { $vPost = @('-an') }
    $vPost += @('-movflags', '+faststart')
    $vUsed = Invoke-Encode -FFmpeg $ffmpeg -Pre $vPre -Post $vPost -Out $vOut -VideoK $videoK
    if ($vUsed) {
        Write-Output ('VERTICAL: ' + $vOut + ' (' + (Format-Num ((Get-Item -LiteralPath $vOut).Length / 1MB) '0.0') + ' MB, ' + $VW + 'x' + $VH + ', ' + $VerticalStyle + ')')
    } else {
        Write-Output 'VERTICAL_FAILED'
    }
}
