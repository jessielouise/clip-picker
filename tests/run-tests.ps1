<#
.SYNOPSIS
  Checks that clip-picker works on this PC, in about a minute, without touching real clips.

.DESCRIPTION
  1. Parses every script with the PowerShell parser (catches syntax errors).
  2. Makes small fake game clips with ffmpeg (test pattern video, background noise, a loud
     "shot" at a known second) inside a throwaway sandbox folder, named like NVIDIA app
     Highlights: two kills 25 s apart (a streak), a death, an old saved kill, plus an
     Xbox Game Bar capture, an OBS replay and a macOS screen recording.
  3. Runs every script against the sandbox and checks the results: kill detection, frames,
     streaks, history, saving, reels (slow-mo, transitions, captions, music, vertical,
     thumbnail, size target), the bests board, auto-save and cleanup.

  The scripts are pointed at the sandbox with the CLIPPICKER_SANDBOX environment variable, so
  the NVIDIA registry, the real Videos folder, the real history and the Recycle Bin are never
  used. The scheduled task is only tested with -IncludeScheduledTask (it is added and removed
  again, Windows only). Needs ffmpeg. Works on Windows and on macOS (with PowerShell 7).

  Prints PASS / FAIL / WARN per check and a summary; exits 1 if anything failed.

.PARAMETER Shell
  Run the scripts with "powershell" (Windows PowerShell 5.1) or "pwsh" (PowerShell 7).
  Default: powershell on Windows, pwsh on macOS.
.PARAMETER Keep
  Keep the sandbox folder afterwards (its path is printed) to look at the outputs.
.PARAMETER IncludeScheduledTask
  Also add, check and remove the "clip-picker autosave" scheduled task.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.claude\skills\clip-picker\tests\run-tests.ps1"
.EXAMPLE
  pwsh -NoProfile -File ~/.claude/skills/clip-picker/tests/run-tests.ps1
#>
param(
    [ValidateSet('', 'powershell', 'pwsh')][string]$Shell = '',
    [switch]$Keep,
    [switch]$IncludeScheduledTask
)

$ErrorActionPreference = 'Continue'
$inv = [Globalization.CultureInfo]::InvariantCulture
$skill = Split-Path -Parent $PSScriptRoot
$scripts = Join-Path $skill 'scripts'
. (Join-Path $scripts 'common.ps1')   # for Find-FFTool and Get-MediaInfo only
$started = Get-Date

$script:pass = 0
$script:fail = 0
$script:warn = 0
$script:log = New-Object System.Collections.Generic.List[string]

function Write-Result([string]$Status, [string]$Name, [string]$Detail = '') {
    $line = '{0,-5} {1}' -f $Status, $Name
    if ($Detail) { $line += ' - ' + $Detail }
    $color = 'Green'
    if ($Status -eq 'FAIL') { $color = 'Red'; $script:fail++ }
    elseif ($Status -eq 'WARN') { $color = 'Yellow'; $script:warn++ }
    else { $script:pass++ }
    Write-Host $line -ForegroundColor $color
    $script:log.Add($line)
}

function Test-That([string]$Name, [bool]$Condition, [string]$Detail = '') {
    if ($Condition) { Write-Result 'PASS' $Name } else { Write-Result 'FAIL' $Name $Detail }
}

function Invoke-Script {
    # Runs a clip-picker script in a separate PowerShell, like Claude does. Returns its lines.
    param([string]$Name, [string[]]$Arguments = @())
    $path = Join-Path $scripts $Name
    $all = @('-NoProfile')
    if ($script:OnWindows) { $all += @('-ExecutionPolicy', 'Bypass') }
    $all += @('-File', $path) + $Arguments
    $out = & $script:shellExe @all 2>&1 | ForEach-Object { [string]$_ }
    $code = $LASTEXITCODE
    $script:log.Add('---- ' + $Name + ' ' + ($Arguments -join ' ') + ' (exit ' + $code + ')')
    foreach ($l in @($out)) { $script:log.Add('     ' + $l) }
    return [pscustomobject]@{ Lines = @($out); Text = (@($out) -join "`n"); ExitCode = $code }
}

function Get-Value($Result, [string]$Prefix) {
    foreach ($l in $Result.Lines) { if ($l.StartsWith($Prefix)) { return $l.Substring($Prefix.Length).Trim() } }
    return $null
}

function Get-Blocks($Result) {
    # Parses Format-List output into one hashtable per clip (a block starts at "N : <n>").
    $blocks = @()
    $cur = $null
    foreach ($l in $Result.Lines) {
        if ($l -match '^N\s+:\s*(\d+)\s*$') {
            if ($cur) { $blocks += $cur }
            $cur = @{ N = $Matches[1] }
            continue
        }
        if ($cur -and $l -match '^(\w+)\s+:\s?(.*)$') { $cur[$Matches[1]] = $Matches[2].Trim() }
    }
    if ($cur) { $blocks += $cur }
    return $blocks
}

function Test-ErrorFree([string]$Name, $Result) {
    # PowerShell errors look like "At C:\...ps1:12 char:5" or "... : The term ... is not recognized".
    $bad = @($Result.Lines | Where-Object { $_ -match '^At .+\.ps1:\d+ char:\d+' -or $_ -match 'ParserError|is not recognized as the name|Cannot bind parameter|Exception calling' })
    if ($bad.Count -eq 0) { Write-Result 'PASS' ($Name + ': no PowerShell errors') }
    else { Write-Result 'FAIL' ($Name + ': PowerShell errors') ($bad[0]) }
}

# ---- 0. shell and ffmpeg --------------------------------------------------------
if (-not $Shell) { if ($script:OnWindows) { $Shell = 'powershell' } else { $Shell = 'pwsh' } }
$cmd = Get-Command $Shell -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $cmd) {
    Write-Host ($Shell + ' not found.') -ForegroundColor Red
    exit 1
}
$script:shellExe = $cmd.Path
Write-Host ('clip-picker tests, scripts run with ' + $script:shellExe) -ForegroundColor Cyan

$ffmpeg = Find-FFTool -Name ffmpeg
$ffprobe = Find-FFTool -Name ffprobe
Test-That 'ffmpeg found' ([bool]$ffmpeg) ('install with: ' + (Get-InstallHint))
Test-That 'ffprobe found' ([bool]$ffprobe)

# ---- 1. parse every script ----------------------------------------------------------
foreach ($f in @(Get-ChildItem -LiteralPath $scripts -Filter '*.ps1') + @(Get-Item -LiteralPath $PSCommandPath)) {
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
    if ($errors -and $errors.Count -gt 0) {
        Write-Result 'FAIL' ('parse ' + $f.Name) ('line ' + $errors[0].Extent.StartLineNumber + ': ' + $errors[0].Message)
    } else {
        Write-Result 'PASS' ('parse ' + $f.Name)
    }
}
if (-not $ffmpeg -or -not $ffprobe) {
    Write-Host 'Stopping: the remaining tests need ffmpeg.' -ForegroundColor Red
    exit 1
}

# ---- 2. sandbox and fake clips ------------------------------------------------------
$sandbox = Join-Path ([IO.Path]::GetTempPath()) ('clip-picker-test-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$hl = Join-Parts $sandbox @('Temp', 'Highlights', 'Fortnite')
$saveDir = Join-Parts $sandbox @('Videos', 'NVIDIA', 'Fortnite')
$captures = Join-Parts $sandbox @('Videos', 'Captures')
$videosDir = Join-Path $sandbox 'Videos'
$desktop = Join-Path $sandbox 'Desktop'
$tmp = Join-Path $sandbox 'tmp'
foreach ($d in @($hl, $saveDir, $captures, $desktop, $tmp)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }

$oldEnv = @{ S = $env:CLIPPICKER_SANDBOX; T = $env:TEMP; M = $env:TMP; D = $env:TMPDIR }
$env:CLIPPICKER_SANDBOX = $sandbox
$env:TEMP = $tmp
$env:TMP = $tmp
$env:TMPDIR = $tmp
Write-Host ('sandbox: ' + $sandbox) -ForegroundColor Cyan

function New-FakeClip {
    # 20 s, 640x360, quiet pink noise, a medium "gunshot" at $Shot (or none) and a loud
    # "elimination" burst at $Kill. Sets the file time to $End (clips are named by end time).
    param([string]$Path, [double]$Kill, [double]$Shot = -1, [datetime]$End)
    $k = $Kill.ToString('0.##', $inv)
    $vol = "if(between(t,$k,$k+0.4),0.9,0)"
    if ($Shot -ge 0) {
        $s = $Shot.ToString('0.##', $inv)
        $vol = "if(between(t,$k,$k+0.4),0.9,if(between(t,$s,$s+0.15),0.45,0))"
    }
    $fc = "[2:a]volume='" + $vol + "':eval=frame[s];[1:a][s]amix=inputs=2:normalize=0[a]"
    $null = & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=640x360:rate=30:duration=20' `
        -f lavfi -i 'anoisesrc=d=20:a=0.02:c=pink' -f lavfi -i 'sine=f=900:d=20' -filter_complex $fc `
        -map 0:v -map '[a]' -c:v libx264 -preset ultrafast -c:a aac -shortest $Path 2>&1
    if (Test-Path -LiteralPath $Path) { (Get-Item -LiteralPath $Path).LastWriteTime = $End }
}

function Get-NvName([datetime]$End, [string]$Event) {
    return 'Fortnite ' + $End.ToString('yyyy.MM.dd - HH.mm.ss', $inv) + '.' + $End.ToString('ff', $inv) + '.' + $Event + '.DVR.mp4'
}

$t0 = (Get-Date).AddMinutes(-10)
$tA = $t0
$tB = $t0.AddSeconds(25)
$tC = $t0.AddSeconds(31)
$tD = (Get-Date).AddDays(-5)
$clipA = Join-Path $hl (Get-NvName $tA 'Elimination')
$clipB = Join-Path $hl (Get-NvName $tB 'Elimination')
$clipC = Join-Path $hl (Get-NvName $tC 'Eliminated')
$clipD = Join-Path $hl (Get-NvName $tD 'Elimination')
$clipX = Join-Path $captures ('Fortnite ' + $t0.AddHours(-2).ToString('yyyy-MM-dd HH-mm-ss', $inv) + '.mp4')
$clipO = Join-Path $videosDir ('Replay ' + $t0.AddHours(-3).ToString('yyyy-MM-dd HH-mm-ss', $inv) + '.mp4')
$clipM = Join-Path $desktop ('Screen Recording ' + $t0.AddHours(-4).ToString('yyyy-MM-dd', $inv) + ' at ' + $t0.AddHours(-4).ToString('HH.mm.ss', $inv) + '.mov')

Write-Host 'making fake clips...' -ForegroundColor Cyan
New-FakeClip -Path $clipA -Kill 17.0 -Shot 9.0 -End $tA
New-FakeClip -Path $clipB -Kill 16.0 -End $tB
New-FakeClip -Path $clipC -Kill 15.0 -End $tC
New-FakeClip -Path $clipD -Kill 16.5 -End $tD
New-FakeClip -Path $clipX -Kill 14.0 -End $t0.AddHours(-2)
New-FakeClip -Path $clipO -Kill 15.0 -End $t0.AddHours(-3)
New-FakeClip -Path $clipM -Kill 13.0 -End $t0.AddHours(-4)
Copy-Item -LiteralPath $clipD -Destination $saveDir   # D already has a saved copy
$musicFile = Join-Path $sandbox 'music.m4a'
$null = & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'sine=f=330:d=6' $musicFile 2>&1
$made = @($clipA, $clipB, $clipC, $clipD, $clipX, $clipO, $clipM, $musicFile | Where-Object { Test-Path -LiteralPath $_ })
Test-That 'fake clips created' ($made.Count -eq 8) ('made ' + $made.Count + ' of 8')

try {
    # ---- 3. check-setup ------------------------------------------------------------
    $r = Invoke-Script 'check-setup.ps1'
    Test-ErrorFree 'check-setup' $r
    Test-That 'check-setup finds ffmpeg' ($r.Text -match 'FFMPEG: .+ffmpeg')
    Test-That 'check-setup sees the Highlights folder' ($r.Text -match 'SOURCE: NVIDIA Temp: .+\(exists, 4 clip')
    Test-That 'check-setup sees the Xbox Captures folder' ($r.Text -match 'SOURCE: Xbox Saved: .+\(exists, 1 clip')
    Test-That 'check-setup sees the OBS folder (top level only)' ($r.Text -match 'SOURCE: OBS Saved: .+\(exists, 1 clip')
    Test-That 'check-setup sees macOS screen recordings' ($r.Text -match 'SOURCE: macOS Saved: .+\(exists, 1 clip')
    Test-That 'check-setup reports player.md' ($r.Text -match 'PLAYER_MD: ')

    # ---- 4. grab-frames ------------------------------------------------------------
    $r = Invoke-Script 'grab-frames.ps1' @('-Hours', '1', '-Recorder', 'NVIDIA')
    Test-ErrorFree 'grab-frames' $r
    $blocks = @(Get-Blocks $r)
    Test-That 'grab-frames lists the 3 recent clips' ($blocks.Count -eq 3) ('got ' + $blocks.Count)
    if ($blocks.Count -eq 3) {
        Test-That 'kinds are Kill, Kill, Death' (($blocks[0].Kind -eq 'Kill') -and ($blocks[1].Kind -eq 'Kill') -and ($blocks[2].Kind -eq 'Death')) (($blocks | ForEach-Object { $_.Kind }) -join ',')
        $k1 = ConvertTo-Num $blocks[0].Kill
        Test-That 'kill detected at ~17.0 s in clip 1 (not the 9 s shot)' ($null -ne $k1 -and [math]::Abs($k1 - 17.0) -le 0.3) ('Kill=' + $blocks[0].Kill + ' ' + $blocks[0].KillConf)
        $k2 = ConvertTo-Num $blocks[1].Kill
        Test-That 'kill detected at ~16.0 s in clip 2' ($null -ne $k2 -and [math]::Abs($k2 - 16.0) -le 0.3) ('Kill=' + $blocks[1].Kill)
        Test-That 'kill confidence is high' ($blocks[0].KillConf -eq 'high') $blocks[0].KillConf
        Test-That 'clips 1-3 share a streak' (($blocks[0].Streak -eq $blocks[1].Streak) -and ($blocks[1].Streak -eq $blocks[2].Streak))
        Test-That 'first review marks clips new' ($blocks[0].Rated -eq 'new') $blocks[0].Rated
        $imgs = 0
        foreach ($b in $blocks) { foreach ($k in @('Sheet', 'KillFrame', 'KillStrip', 'End97')) { if ($b[$k] -and (Test-Path -LiteralPath $b[$k])) { $imgs++ } } }
        Test-That 'all 12 review images exist' ($imgs -eq 12) ('found ' + $imgs)
        $sheetInfo = Get-MediaInfo -FFprobe $ffprobe -Path $blocks[0].Sheet
        Test-That 'contact sheet is a 4x2 grid (1920 px wide)' ($sheetInfo.Width -eq 1920) ('width ' + $sheetInfo.Width)
    }
    Test-That 'STREAK line for 2 kills with the death' ($r.Text -match 'STREAK \d+: 2 kills, clips 1, 2 .*died in clip 3')
    $framesDir = Get-Value $r 'FRAMES_DIR: '
    Test-That 'FRAMES_DIR inside the sandbox' ($framesDir -and $framesDir.StartsWith($tmp, [StringComparison]::OrdinalIgnoreCase)) $framesDir

    $r = Invoke-Script 'grab-frames.ps1' @('-Hours', '1', '-Recorder', 'NVIDIA', '-NewOnly')
    Test-That 'grab-frames -NewOnly finds nothing new' ($r.Text -match 'NO_NEW_CLIPS')

    $since = $tA.AddSeconds(-30).ToString('yyyy-MM-dd HH:mm:ss', $inv)
    $until = $tA.AddSeconds(5).ToString('yyyy-MM-dd HH:mm:ss', $inv)
    $r = Invoke-Script 'grab-frames.ps1' @('-Since', $since, '-Until', $until, '-Recorder', 'NVIDIA', '-NoKillDetect')
    $blocksW = @(Get-Blocks $r)
    Test-That 'grab-frames -Since/-Until picks only clip 1' ($blocksW.Count -eq 1) ('got ' + $blocksW.Count)
    Test-That 'second review shows "seen before"' ($blocksW.Count -ge 1 -and $blocksW[0].Rated -eq 'seen before') $(if ($blocksW.Count) { $blocksW[0].Rated })

    $r = Invoke-Script 'grab-frames.ps1' @('-Hours', '6', '-Recorder', 'Xbox')
    $blocksX = @(Get-Blocks $r)
    Test-That 'grab-frames finds the Xbox Game Bar clip' ($blocksX.Count -eq 1 -and $blocksX[0].Game -eq 'Fortnite') ('got ' + $blocksX.Count)

    $r = Invoke-Script 'grab-frames.ps1' @('-Hours', '6', '-Recorder', 'OBS', '-NoKillDetect')
    $blocksO = @(Get-Blocks $r)
    Test-That 'grab-frames finds the OBS replay (named "Clips")' ($blocksO.Count -eq 1 -and $blocksO[0].Game -eq 'Clips') ('got ' + $blocksO.Count + ' ' + $(if ($blocksO.Count) { $blocksO[0].Game }))

    $r = Invoke-Script 'grab-frames.ps1' @('-Hours', '6', '-Recorder', 'macOS')
    $blocksM = @(Get-Blocks $r)
    Test-That 'grab-frames finds the macOS screen recording (.mov)' ($blocksM.Count -eq 1 -and $blocksM[0].Game -eq 'Clips') ('got ' + $blocksM.Count)
    if ($blocksM.Count -eq 1) {
        $km = ConvertTo-Num $blocksM[0].Kill
        Test-That 'kill detected at ~13.0 s in the .mov' ($null -ne $km -and [math]::Abs($km - 13.0) -le 0.3) ('Kill=' + $blocksM[0].Kill)
    }

    $r = Invoke-Script 'grab-frames.ps1' @('-Hours', '0.01', '-Recorder', 'NVIDIA')
    Test-That 'grab-frames prints NO_CLIPS for an empty window' ($r.Text -match 'NO_CLIPS')

    $r = Invoke-Script 'grab-frames.ps1' @('-Since', 'not a date')
    Test-That 'grab-frames rejects a bad date' ($r.Text -match 'BAD_DATE')

    # ---- 5. frame-at -----------------------------------------------------------------
    $r = Invoke-Script 'frame-at.ps1' @($clipA, '-At', '16.5,17.2', '-Strip')
    Test-ErrorFree 'frame-at' $r
    $frames = @($r.Lines | Where-Object { $_ -match '^(FRAME|STRIP) [\d.]+: (.+)$' -and (Test-Path -LiteralPath $Matches[2]) })
    Test-That 'frame-at writes 2 frames and 2 strips' ($frames.Count -eq 4) ('got ' + $frames.Count)

    # ---- 6. save-clip --------------------------------------------------------------
    $r = Invoke-Script 'save-clip.ps1' @($clipA)
    Test-ErrorFree 'save-clip' $r
    $savedA = Join-Path $saveDir (Split-Path -Leaf $clipA)
    Test-That 'save-clip copies clip 1' (($r.Text -match 'SAVED: ') -and (Test-Path -LiteralPath $savedA))
    Test-That 'saved copy has the same size' ((Test-Path -LiteralPath $savedA) -and (Get-Item -LiteralPath $savedA).Length -eq (Get-Item -LiteralPath $clipA).Length)
    Test-That 'original is still in Highlights' (Test-Path -LiteralPath $clipA)
    $r = Invoke-Script 'save-clip.ps1' @($clipA)
    Test-That 'saving again says ALREADY_SAVED' ($r.Text -match 'ALREADY_SAVED')

    # ---- 7. make-reel ----------------------------------------------------------------
    $r = Invoke-Script 'make-reel.ps1' @($clipB, $clipA, '-SlowMo', '-Transition', 'fade', '-Vertical', '-Captions', '|DOUBLE KILL')
    Test-ErrorFree 'make-reel' $r
    $reel = Get-Value $r 'REEL: '
    Test-That 'reel written to the save folder' ($reel -and (Test-Path -LiteralPath $reel) -and $reel.StartsWith($saveDir, [StringComparison]::OrdinalIgnoreCase)) $reel
    Test-That 'reel named as a 2-kill reel' ($reel -and $reel -match '2-kill reel') $reel
    if ($reel -and (Test-Path -LiteralPath $reel)) {
        $ri = Get-MediaInfo -FFprobe $ffprobe -Path $reel
        # clip 1: 12.5-19.5 s + 1.2 s slow-mo stretched = 8.2; clip 2 the same; minus a 0.3 s fade
        Test-That 'reel length ~16.1 s (cuts + slow-mo + fade)' ([math]::Abs($ri.Duration - 16.1) -le 0.4) ('got ' + $ri.Duration)
        Test-That 'reel has audio' $ri.HasAudio
        Test-That 'reel keeps the clip size (640x360)' ($ri.Width -eq 640 -and $ri.Height -eq 360) ('' + $ri.Width + 'x' + $ri.Height)
    }
    $enc = Get-Value $r 'ENCODER: '
    if ($enc -eq 'h264_nvenc') { Write-Result 'PASS' 'NVENC (NVIDIA hardware) encoder used' }
    elseif ($enc -eq 'h264_videotoolbox') { Write-Result 'PASS' 'VideoToolbox (Apple hardware) encoder used' }
    elseif ($enc) { Write-Result 'WARN' 'encoded with libx264, not a hardware encoder' 'normal without an NVIDIA GPU or on an Intel Mac; on NVIDIA, update the driver' }
    $thumb = Get-Value $r 'THUMB: '
    Test-That 'thumbnail written' ($thumb -and (Test-Path -LiteralPath $thumb))
    $vert = Get-Value $r 'VERTICAL: '
    if ($vert) { $vert = ($vert -replace ' \(.*$', '') }
    Test-That 'vertical copy written' ($vert -and (Test-Path -LiteralPath $vert)) $vert
    if ($vert -and (Test-Path -LiteralPath $vert)) {
        $vi = Get-MediaInfo -FFprobe $ffprobe -Path $vert
        Test-That 'vertical copy is 1080x1920' ($vi.Width -eq 1080 -and $vi.Height -eq 1920) ('' + $vi.Width + 'x' + $vi.Height)
    }
    if ($r.Text -match 'CAPTIONS_SKIPPED') { Write-Result 'WARN' 'captions skipped' 'no Impact / Arial Bold system font found' }
    else { Write-Result 'PASS' 'captions drawn (no font problem reported)' }
    Test-That 'reel cut table shows the fade' ($r.Text -match '\bfade\b')

    $r = Invoke-Script 'make-reel.ps1' @($clipA, $clipB, '-TargetMB', '2', '-NoThumb', '-Transition', 'none')
    Test-ErrorFree 'make-reel -TargetMB' $r
    $small = Get-Value $r 'REEL: '
    if ($small -and (Test-Path -LiteralPath $small)) {
        $mb = (Get-Item -LiteralPath $small).Length / 1000000
        if ($mb -le 2.0) { Write-Result 'PASS' ('-TargetMB 2 gives ' + $mb.ToString('0.00', $inv) + ' MB') }
        elseif ($mb -le 2.3) { Write-Result 'WARN' ('-TargetMB 2 gives ' + $mb.ToString('0.00', $inv) + ' MB') 'slightly over; the script warns and suggests a lower target' }
        else { Write-Result 'FAIL' ('-TargetMB 2 gives ' + $mb.ToString('0.00', $inv) + ' MB') }
    } else {
        Write-Result 'FAIL' '-TargetMB reel written'
    }

    $r = Invoke-Script 'make-reel.ps1' @($clipB, $clipA, '-KeepOrder', '-Name', 'recap', '-SlowClips', '2', '-Music', $musicFile, '-KillAt', 'auto,17.0', '-NoThumb')
    Test-ErrorFree 'make-reel recap' $r
    $recap = Get-Value $r 'REEL: '
    Test-That 'recap named "recap"' ($recap -and $recap -match ' - recap ' -and (Test-Path -LiteralPath $recap)) $recap
    if ($recap -and (Test-Path -LiteralPath $recap)) {
        $ci = Get-MediaInfo -FFprobe $ffprobe -Path $recap
        # 7 s + (7 s + 1.2 s slow-mo) - 0.3 s fade = 14.9 s; order kept, so no continuous join
        Test-That 'recap length ~14.9 s (slow-mo only on clip 2)' ([math]::Abs($ci.Duration - 14.9) -le 0.4) ('got ' + $ci.Duration)
        Test-That 'recap has audio (game + music)' $ci.HasAudio
    }
    $single = Invoke-Script 'make-reel.ps1' @($clipA, '-NoThumb')
    $one = Get-Value $single 'REEL: '
    Test-That 'single clip named "kill"' ($one -and $one -match ' - kill ' -and (Test-Path -LiteralPath $one)) $one

    # ---- 8. history and board -----------------------------------------------------------
    $r = Invoke-Script 'history.ps1' @('rate', $clipA, '-Tier', 'S', '-Note', 'test double kill', '-Kill', '17.0')
    Test-ErrorFree 'history rate' $r
    Test-That 'history rate records the tier' ($r.Text -match 'RATED: .+ = S')
    $null = Invoke-Script 'history.ps1' @('rate', $clipB, '-Tier', 'B', '-Note', 'test')
    $r = Invoke-Script 'history.ps1' @('show', '-Days', '1')
    Test-That 'history show lists seen, saved, reel and rated' (($r.Text -match '\bseen\b') -and ($r.Text -match '\bsaved\b') -and ($r.Text -match '\breel\b') -and ($r.Text -match '\brated\b'))
    $r = Invoke-Script 'history.ps1' @('board')
    Test-ErrorFree 'history board' $r
    $board = Get-Value $r 'BOARD: '
    Test-That 'board page written' ($board -and (Test-Path -LiteralPath $board)) $board
    if ($board -and (Test-Path -LiteralPath $board)) {
        $html = Get-Content -LiteralPath $board -Raw
        Test-That 'board shows the S-tier clip first' ($html.IndexOf('test double kill') -ge 0 -and $html.IndexOf('class="tier S"') -ge 0 -and $html.IndexOf('class="tier S"') -lt $html.IndexOf('class="tier B"'))
        Test-That 'board has a thumbnail' ($html -match '<img src="file:')
    }
    $r = Invoke-Script 'grab-frames.ps1' @('-Hours', '1', '-Recorder', 'NVIDIA', '-NoKillDetect')
    $blocksR = @(Get-Blocks $r)
    Test-That 'grab-frames shows the earlier S rating' ($blocksR.Count -ge 1 -and $blocksR[0].Rated -match '^S \(') $(if ($blocksR.Count) { $blocksR[0].Rated })

    # ---- 9. autosave -------------------------------------------------------------------
    $r = Invoke-Script 'autosave.ps1'
    Test-ErrorFree 'autosave' $r
    $savedB = Join-Path $saveDir (Split-Path -Leaf $clipB)
    $savedC = Join-Path $saveDir (Split-Path -Leaf $clipC)
    Test-That 'autosave copies the unsaved kill (clip 2)' (($r.Text -match 'copied 1 new clip') -and (Test-Path -LiteralPath $savedB)) $r.Text
    Test-That 'autosave skips the death clip' (-not (Test-Path -LiteralPath $savedC))
    Test-That 'autosave leaves Highlights untouched' ((Test-Path -LiteralPath $clipB) -and (Test-Path -LiteralPath $clipC))
    $r = Invoke-Script 'autosave.ps1' @('-Quiet')
    Test-That 'autosave -Quiet prints nothing when all saved' (-not ($r.Text.Trim())) $r.Text

    # ---- 10. clean-temp ----------------------------------------------------------------
    $r = Invoke-Script 'clean-temp.ps1' @('-LastHours', '1')
    Test-ErrorFree 'clean-temp' $r
    Test-That 'clean-temp -LastHours 1 is a dry run' (($r.Text -match 'DRY_RUN') -and (Test-Path -LiteralPath $clipA) -and (Test-Path -LiteralPath $clipB) -and (Test-Path -LiteralPath $clipC))
    Test-That 'clean-temp lists 2 saved + keeps 1 unsaved (the death)' (($r.Text -match 'WOULD_REMOVE: 2 clip') -and ($r.Text -match 'KEEPING: 1 unsaved'))
    $r = Invoke-Script 'clean-temp.ps1' @('-Days', '3')
    Test-That 'clean-temp -Days 3 finds the old saved clip' ($r.Text -match 'WOULD_REMOVE: 1 clip')
    $r = Invoke-Script 'clean-temp.ps1' @('-Days', '3', '-Delete', '-Permanent')
    Test-That 'clean-temp -Delete removes only the old clip' (($r.Text -match 'DELETED: 1 clip') -and -not (Test-Path -LiteralPath $clipD) -and (Test-Path -LiteralPath $clipA))
    Test-That 'saved copy of the deleted clip is kept' (Test-Path -LiteralPath (Join-Path $saveDir (Split-Path -Leaf $clipD)))
    $r = Invoke-Script 'clean-temp.ps1' @($savedA)
    Test-That 'clean-temp refuses files outside Temp' ($r.Text -match 'REFUSED' -and (Test-Path -LiteralPath $savedA))
    $r = Invoke-Script 'clean-temp.ps1' @('-Since', '2030-01-02', '-Until', '2030-01-01')
    Test-That 'clean-temp rejects a backwards range' ($r.Text -match 'BAD_RANGE')

    # ---- 11. scheduled task (optional) ----------------------------------------------------
    if ($IncludeScheduledTask -and $script:OnWindows) {
        $r = Invoke-Script 'install-autosave.ps1' @('-Every', '60')
        Test-That 'scheduled task installed' ($r.Text -match 'AUTOSAVE_TASK: installed') $r.Text
        $r = Invoke-Script 'install-autosave.ps1' @('-Status')
        Test-That 'scheduled task status' ($r.Text -match 'AUTOSAVE_TASK: installed') $r.Text
        $r = Invoke-Script 'install-autosave.ps1' @('-Remove')
        Test-That 'scheduled task removed' ($r.Text -match 'AUTOSAVE_TASK: removed') $r.Text
    } else {
        Write-Host 'skip  scheduled task (Windows only; add -IncludeScheduledTask to test it)' -ForegroundColor DarkGray
    }
} finally {
    $env:CLIPPICKER_SANDBOX = $oldEnv.S
    $env:TEMP = $oldEnv.T
    $env:TMP = $oldEnv.M
    $env:TMPDIR = $oldEnv.D
}

# ---- summary -------------------------------------------------------------------------
$secs = [int]((Get-Date) - $started).TotalSeconds
$summary = 'RESULT: {0} passed, {1} failed, {2} warnings in {3} s' -f $script:pass, $script:fail, $script:warn, $secs
$script:log.Add($summary)
$report = Join-Path ([IO.Path]::GetTempPath()) 'clip-picker-test-report.txt'
[IO.File]::WriteAllLines($report, $script:log.ToArray())
Write-Host ''
if ($script:fail -gt 0) { Write-Host $summary -ForegroundColor Red } else { Write-Host $summary -ForegroundColor Green }
Write-Host ('REPORT: ' + $report + ' (every script''s full output)')
if ($Keep) {
    Write-Host ('SANDBOX: ' + $sandbox + ' (kept)')
} else {
    Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}
if ($script:fail -gt 0) { exit 1 }
exit 0
