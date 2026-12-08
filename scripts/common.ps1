# common.ps1 - shared helpers for the clip-picker skill.
# Dot-source it from the other scripts:  . (Join-Path $PSScriptRoot 'common.ps1')
# Runs on Windows PowerShell 5.1 and on PowerShell 7 (Windows and macOS):
# no &&, ??, ternaries or pipeline chain operators; build paths with Join-Path, one folder
# name per call, so they work with both \ and /.

$script:Inv = [Globalization.CultureInfo]::InvariantCulture

# Test sandbox: when CLIPPICKER_SANDBOX is set (by tests\run-tests.ps1), every folder the
# scripts use (Highlights, save folder, Videos, history) lives under it, and the registry and
# fixed paths like C:\Medal are ignored, so tests never touch the player's real clips.
$script:Sandbox = $env:CLIPPICKER_SANDBOX

# Platform. $IsWindows / $IsMacOS only exist in PowerShell 6+; 5.1 is always Windows.
$script:OnMac = [bool]$IsMacOS
$script:OnWindows = ($PSVersionTable.PSEdition -eq 'Desktop') -or [bool]$IsWindows

function Join-Parts {
    # Join-Path for several folder names at once (Windows PowerShell 5.1 takes only two).
    param([string]$Base, [string[]]$Parts)
    $p = $Base
    foreach ($x in $Parts) { $p = Join-Path $p $x }
    return $p
}

function Get-HomeDir {
    if ($env:USERPROFILE) { return $env:USERPROFILE }
    return $HOME
}

function Get-TempDir {
    # %TEMP% on Windows, $TMPDIR on macOS.
    return [IO.Path]::GetTempPath().TrimEnd([char[]]@('\', '/'))
}

function Get-InstallHint {
    if ($script:OnMac) { return 'brew install ffmpeg' }
    return 'winget install --id Gyan.FFmpeg -e'
}

function Format-Num {
    # Culture-proof number formatting for ffmpeg arguments (some locales use a decimal comma).
    param([double]$Value, [string]$Format = '0.###')
    return $Value.ToString($Format, $script:Inv)
}

function ConvertTo-Num {
    param([string]$Text)
    $d = 0.0
    if ($Text -and [double]::TryParse($Text.Trim(), [Globalization.NumberStyles]::Float, $script:Inv, [ref]$d)) { return $d }
    return $null
}

function Find-FFTool {
    <#
      Returns the full path of ffmpeg / ffprobe, or $null.
      macOS: PATH, then Homebrew (/opt/homebrew/bin, /usr/local/bin) and MacPorts (/opt/local/bin),
      because shells started by apps often lack the Homebrew folder on PATH.
      Windows:
      Order: PATH (Get-Command) -> recursive search of the WinGet Packages folder
      -> common install locations (WinGet Links, scoop, chocolatey, C:\ffmpeg\bin, Program Files).
      After `winget install --id Gyan.FFmpeg -e` the tool is often NOT on PATH in the
      current shell, and the WinGet Links shim may not exist, so the package search matters.
    #>
    param([Parameter(Mandatory = $true)][ValidateSet('ffmpeg', 'ffprobe')][string]$Name)

    $cmd = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Path }

    if (-not $script:OnWindows) {
        foreach ($dir in @('/opt/homebrew/bin', '/usr/local/bin', '/opt/local/bin', '/usr/bin')) {
            $c = Join-Path $dir $Name
            if (Test-Path -LiteralPath $c) { return $c }
        }
        return $null
    }

    $exe = $Name + '.exe'

    if ($env:LOCALAPPDATA) {
        $pkgRoot = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
        if (Test-Path -LiteralPath $pkgRoot) {
            $hit = Get-ChildItem -LiteralPath $pkgRoot -Filter $exe -Recurse -File -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($hit) { return $hit.FullName }
        }
    }

    $candidates = @()
    if ($env:LOCALAPPDATA) { $candidates += (Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\$exe") }
    if ($env:USERPROFILE)  { $candidates += (Join-Path $env:USERPROFILE "scoop\shims\$exe") }
    if ($env:ProgramData)  { $candidates += (Join-Path $env:ProgramData "chocolatey\bin\$exe") }
    $candidates += "C:\ffmpeg\bin\$exe"
    if ($env:ProgramFiles) { $candidates += (Join-Path $env:ProgramFiles "ffmpeg\bin\$exe") }

    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return $null
}

function Get-FFTools {
    # Returns @{ ffmpeg = ...; ffprobe = ... } or prints FFMPEG_MISSING and exits.
    $ffmpeg = Find-FFTool -Name ffmpeg
    $ffprobe = Find-FFTool -Name ffprobe
    if (-not $ffmpeg -or -not $ffprobe) {
        # Write-Host, not Write-Output: output here would be captured by the caller's assignment.
        Write-Host 'FFMPEG_MISSING'
        Write-Host ('ffmpeg/ffprobe not found. Install with:  ' + (Get-InstallHint))
        Write-Host 'Then run this script again (no need to restart the shell; it searches the usual install folders).'
        exit 2
    }
    return @{ ffmpeg = $ffmpeg; ffprobe = $ffprobe }
}

function ConvertFrom-NvRegValue {
    # NVIDIA stores these paths as REG_BINARY UTF-16LE strings with a trailing NUL.
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [byte[]]) {
        $s = [Text.Encoding]::Unicode.GetString($Value).TrimEnd([char]0)
    } else {
        $s = ([string]$Value).TrimEnd([char]0)
    }
    $s = [Environment]::ExpandEnvironmentVariables($s.Trim())
    if ($s) { return $s }
    return $null
}

function Get-NvidiaFolders {
    <#
      SaveFolder : where saved clips go (DefaultPathW), e.g. ...\Videos\NVIDIA
      TempFolder : NVIDIA's temp folder (TempFilePath)
      Highlights : <TempFilePath>\Highlights - unsaved auto clips, one subfolder per game.
                   These live in TEMP and can be wiped by temp cleanup.
      Windows only; on macOS the paths point at folders that don't exist.
    #>
    if ($script:Sandbox) {
        return [pscustomobject]@{
            SaveFolder   = (Join-Parts $script:Sandbox @('Videos', 'NVIDIA'))
            TempFolder   = (Join-Path $script:Sandbox 'Temp')
            Highlights   = (Join-Parts $script:Sandbox @('Temp', 'Highlights'))
            FromRegistry = $true
        }
    }
    if (-not $script:OnWindows) {
        return [pscustomobject]@{
            SaveFolder   = (Join-Path (Get-VideosFolder) 'NVIDIA')
            TempFolder   = (Get-TempDir)
            Highlights   = (Join-Path (Get-TempDir) 'Highlights')
            FromRegistry = $false
        }
    }
    $key = 'HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS'
    $save = $null
    $temp = $null
    $fromRegistry = $false

    if (Test-Path -Path $key -ErrorAction SilentlyContinue) {
        $p = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
        if ($p) {
            $save = ConvertFrom-NvRegValue $p.DefaultPathW
            $temp = ConvertFrom-NvRegValue $p.TempFilePath
            if ($save -or $temp) { $fromRegistry = $true }
        }
    }

    if (-not $save) { $save = Join-Path (Get-VideosFolder) 'NVIDIA' }
    if (-not $temp) { $temp = Get-TempDir }

    $highlights = Join-Path $temp 'Highlights'
    if (-not (Test-Path -LiteralPath $highlights)) {
        # Fallbacks: %TEMP%\Highlights and %LOCALAPPDATA%\Temp\Highlights
        $alts = @((Join-Path (Get-TempDir) 'Highlights'))
        if ($env:LOCALAPPDATA) { $alts += (Join-Parts $env:LOCALAPPDATA @('Temp', 'Highlights')) }
        foreach ($a in $alts) {
            if (Test-Path -LiteralPath $a) { $highlights = $a; break }
        }
    }

    return [pscustomobject]@{
        SaveFolder   = $save
        TempFolder   = $temp
        Highlights   = $highlights
        FromRegistry = $fromRegistry
    }
}

function Get-VideosFolder {
    # Windows: Videos. macOS: Movies.
    if ($script:Sandbox) { return (Join-Path $script:Sandbox 'Videos') }
    if ($script:OnMac) { return (Join-Path $HOME 'Movies') }
    $v = [Environment]::GetFolderPath('MyVideos')
    if (-not $v) { $v = Join-Path (Get-HomeDir) 'Videos' }
    return $v
}

function Get-MacScreenRecordingFolder {
    # Where Cmd+Shift+5 recordings go: the screenshot "location" setting, else the Desktop.
    if ($script:Sandbox) { return (Join-Path $script:Sandbox 'Desktop') }
    try {
        $loc = (& defaults read com.apple.screencapture location 2>$null | Select-Object -First 1)
        if ($loc) {
            $loc = ([string]$loc).Trim()
            if ($loc.StartsWith('~')) { $loc = $HOME + $loc.Substring(1) }
            if (Test-Path -LiteralPath $loc -PathType Container) { return $loc }
        }
    } catch { }
    return (Join-Path $HOME 'Desktop')
}

function Get-ClipSources {
    <#
      Every place a supported recorder might keep clips. One object per folder:
        Recorder : NVIDIA | AMD | Xbox | Medal | OBS | macOS
        Role     : Temp  (unsaved auto clips that temp cleanup can wipe; only NVIDIA Highlights)
                   Saved (the recorder's normal clip library)
        Path, Exists, Recurse (search subfolders? false for general folders like Movies/Desktop)
      Windows: NVIDIA app (paths from the registry), AMD ReLive, Xbox Game Bar, Medal, OBS.
      macOS:   OBS (Movies) and macOS screen recordings (Cmd+Shift+5; Desktop by default).
      The test sandbox has all of them. Paths are the usual defaults; players who moved
      them can list their folders in player.md and pass -Path.
    #>
    param([ValidateSet('All', 'NVIDIA', 'AMD', 'Xbox', 'Medal', 'OBS', 'macOS')][string]$Recorder = 'All')
    $videos = Get-VideosFolder
    $list = @()
    $win = $script:OnWindows -or $script:Sandbox
    $mac = $script:OnMac -or $script:Sandbox

    if ($win -and ($Recorder -eq 'All' -or $Recorder -eq 'NVIDIA')) {
        $nv = Get-NvidiaFolders
        $list += [pscustomobject]@{ Recorder = 'NVIDIA'; Role = 'Temp'; Path = $nv.Highlights; Recurse = $true }
        $list += [pscustomobject]@{ Recorder = 'NVIDIA'; Role = 'Saved'; Path = $nv.SaveFolder; Recurse = $true }
    }

    if ($win -and ($Recorder -eq 'All' -or $Recorder -eq 'AMD')) {
        # AMD Software (Adrenalin) ReLive. Any path-like value under its DVR key is tried too.
        $amd = @()
        $key = 'HKCU:\Software\AMD\DVR'
        if (-not $script:Sandbox -and (Test-Path -Path $key -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
            if ($p) {
                foreach ($prop in $p.PSObject.Properties) {
                    if ($prop.Name -like 'PS*') { continue }
                    $val = ConvertFrom-NvRegValue $prop.Value
                    if ($val -and $val -match '^[A-Za-z]:\\' -and (Test-Path -LiteralPath $val -PathType Container)) { $amd += $val }
                }
            }
        }
        if ($videos) { $amd += (Join-Path $videos 'Radeon ReLive') }
        foreach ($a in ($amd | Select-Object -Unique)) {
            $list += [pscustomobject]@{ Recorder = 'AMD'; Role = 'Saved'; Path = $a; Recurse = $true }
        }
    }

    if ($win -and ($Recorder -eq 'All' -or $Recorder -eq 'Xbox')) {
        # Xbox Game Bar saves to the "Captures" known folder.
        $cap = $null
        $usf = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
        $p = $null
        if (-not $script:Sandbox) { $p = Get-ItemProperty -Path $usf -ErrorAction SilentlyContinue }
        if ($p) {
            $v = $p.'{EDC0FE71-98D8-4F4A-B920-C8DC133CB165}'
            if ($v) { $cap = [Environment]::ExpandEnvironmentVariables([string]$v) }
        }
        if (-not $cap -and $videos) { $cap = Join-Path $videos 'Captures' }
        if ($cap) { $list += [pscustomobject]@{ Recorder = 'Xbox'; Role = 'Saved'; Path = $cap; Recurse = $true } }
    }

    if ($win -and ($Recorder -eq 'All' -or $Recorder -eq 'Medal')) {
        $med = @()
        if ($videos) { $med += (Join-Path $videos 'Medal') }
        if (-not $script:Sandbox) { $med += 'C:\Medal' }
        foreach ($m in $med) { $list += [pscustomobject]@{ Recorder = 'Medal'; Role = 'Saved'; Path = $m; Recurse = $true } }
    }

    if ($Recorder -eq 'All' -or $Recorder -eq 'OBS') {
        # OBS Studio saves recordings and replay-buffer clips straight into Videos / Movies.
        if ($videos) { $list += [pscustomobject]@{ Recorder = 'OBS'; Role = 'Saved'; Path = $videos; Recurse = $false } }
    }

    if ($mac -and ($Recorder -eq 'All' -or $Recorder -eq 'macOS')) {
        $list += [pscustomobject]@{ Recorder = 'macOS'; Role = 'Saved'; Path = (Get-MacScreenRecordingFolder); Recurse = $false }
    }

    foreach ($s in $list) {
        $exists = $false
        if ($s.Path) { $exists = [bool](Test-Path -LiteralPath $s.Path -PathType Container) }
        $s | Add-Member -NotePropertyName Exists -NotePropertyValue $exists
    }
    return $list
}

# "Fortnite 2026.12.05 - 22.57.27.15.Elimination.DVR.mp4"
$script:ClipNameRegex = '^(?<game>.*?)\s+(?<y>\d{4})\.(?<mo>\d{2})\.(?<d>\d{2})\s+-\s+(?<h>\d{2})\.(?<mi>\d{2})\.(?<s>\d{2})(?:\.(?<cs>\d{1,3}))?'

function Get-ClipTime {
    # Timestamp from the filename (roughly the clip's END time); falls back to LastWriteTime.
    param([Parameter(Mandatory = $true)]$File)
    if ($File -is [string]) { $File = Get-Item -LiteralPath $File }
    $m = [regex]::Match($File.Name, $script:ClipNameRegex)
    if ($m.Success) {
        try {
            $t = [datetime]::new([int]$m.Groups['y'].Value, [int]$m.Groups['mo'].Value, [int]$m.Groups['d'].Value,
                                 [int]$m.Groups['h'].Value, [int]$m.Groups['mi'].Value, [int]$m.Groups['s'].Value)
            if ($m.Groups['cs'].Success) {
                $frac = $m.Groups['cs'].Value
                $ms = [int]$frac * [math]::Pow(10, 3 - $frac.Length)
                $t = $t.AddMilliseconds($ms)
            }
            return $t
        } catch {
            # fall through to LastWriteTime
        }
    }
    return $File.LastWriteTime
}

function Get-ClipKind {
    # Kill / Death / Replay / Clip, from the NVIDIA event word in the filename.
    # NVIDIA: ".Elimination." = the player got a kill, ".Eliminated." = the player died.
    # Other recorders don't name events, so their clips are "Clip".
    param([Parameter(Mandatory = $true)][string]$Name)
    # Multi-kills come as e.g. ".Triple Elimination." (a space in the event word).
    if ($Name -match '\.(?:[A-Za-z]+ )?Elimination\.') { return 'Kill' }
    if ($Name -match '\.(?:[A-Za-z]+ )?Eliminated\.') { return 'Death' }
    $m = [regex]::Match($Name, '\.(?<ev>[A-Za-z][A-Za-z_]*)\.DVR\.mp4$')
    if ($m.Success) {
        $ev = $m.Groups['ev'].Value
        if ($ev -match '^(Kill|Kills|Elimination|Eliminations|Ace|Knockdown|Headshot|Multikill|DoubleKill|TripleKill|Victory|Win)$') { return 'Kill' }
        if ($ev -match '^(Death|Died|Eliminated|Killed|Knocked)$') { return 'Death' }
        return $ev
    }
    if ($Name -match '\.DVR\.mp4$') { return 'Replay' }
    return 'Clip'
}

function Get-ClipGame {
    # Game name from the filename (text before the first date), else the parent folder name.
    #   NVIDIA: "Fortnite 2026.12.05 - 22.57.27.15.Elimination.DVR.mp4"
    #   Xbox Game Bar: "Fortnite 2026-12-05 22-57-27.mp4"
    #   AMD / others: "Fortnite_replay_2026.12.05-22.57.mp4" and similar
    #   OBS "Replay 2026-12-05 22-57-27.mkv" and macOS "Screen Recording 2026-12-05 at 22.57.27.mov"
    #   carry no game name: they become "Clips" unless a folder name says otherwise.
    param([Parameter(Mandatory = $true)]$File)
    if ($File -is [string]) { $File = Get-Item -LiteralPath $File }
    $m = [regex]::Match($File.Name, $script:ClipNameRegex)
    if ($m.Success -and $m.Groups['game'].Value.Trim()) { return $m.Groups['game'].Value.Trim() }
    $m = [regex]::Match($File.BaseName, '^(?<game>.+?)[\s_\-]+(?:replay[\s_\-]+|clip[\s_\-]+)?\d{4}[.\-_]?\d{2}[.\-_]?\d{2}')
    $generic = '^(Captures|Clips|Highlights|Radeon ReLive|Medal|NVIDIA|Videos|Movies|Desktop|Replays?|Replay Buffer|Recordings?|Screen Recording|Screen Shot|Screenshot|Clip|Video|OBS)$'
    if ($m.Success) {
        $g = $m.Groups['game'].Value.Trim([char[]]@(' ', '_', '-'))
        if ($g -and $g -notmatch $generic) { return $g }
    }
    $parent = $File.Directory.Name
    if ($parent -match $generic) { return 'Clips' }
    return $parent
}

function Invoke-Native {
    # Runs a native exe without PowerShell turning its stderr into terminating errors.
    param([Parameter(Mandatory = $true)][string]$Exe, [string[]]$Arguments)
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $Exe @Arguments
        return [pscustomobject]@{ Output = $out; ExitCode = $LASTEXITCODE }
    } finally {
        $ErrorActionPreference = $old
    }
}

function Get-RateValue {
    # "60/1" -> 60, "30000/1001" -> 29.97
    param([string]$Rate)
    if (-not $Rate) { return 0 }
    $parts = $Rate.Split('/')
    $n = ConvertTo-Num $parts[0]
    if ($null -eq $n) { return 0 }
    if ($parts.Count -gt 1) {
        $d = ConvertTo-Num $parts[1]
        if (-not $d) { return 0 }
        return $n / $d
    }
    return $n
}

function Get-MediaInfo {
    # Duration (s), width, height, frame rate (as ffmpeg-friendly "num/den"), SAR, HasAudio.
    param([Parameter(Mandatory = $true)][string]$FFprobe, [Parameter(Mandatory = $true)][string]$Path)

    $r = Invoke-Native -Exe $FFprobe -Arguments @('-v', 'error', '-show_entries', 'format=duration',
        '-of', 'default=noprint_wrappers=1:nokey=1', $Path)
    $dur = $null
    foreach ($line in @($r.Output)) {
        $v = ConvertTo-Num ([string]$line)
        if ($null -ne $v) { $dur = $v; break }
    }

    $r = Invoke-Native -Exe $FFprobe -Arguments @('-v', 'error', '-select_streams', 'v:0',
        '-show_entries', 'stream=width,height,r_frame_rate,avg_frame_rate,sample_aspect_ratio',
        '-of', 'default=noprint_wrappers=1', $Path)
    $kv = @{}
    foreach ($line in @($r.Output)) {
        $s = [string]$line
        $i = $s.IndexOf('=')
        if ($i -gt 0) { $kv[$s.Substring(0, $i)] = $s.Substring($i + 1).Trim() }
    }

    $r = Invoke-Native -Exe $FFprobe -Arguments @('-v', 'error', '-select_streams', 'a',
        '-show_entries', 'stream=index', '-of', 'csv=p=0', $Path)
    $hasAudio = $false
    foreach ($line in @($r.Output)) { if (([string]$line).Trim()) { $hasAudio = $true } }

    $fps = $kv['r_frame_rate']
    if (-not $fps -or $fps -eq '0/0' -or (Get-RateValue $fps) -gt 240) { $fps = $kv['avg_frame_rate'] }
    if (-not $fps -or $fps -eq '0/0') { $fps = '60' }

    return [pscustomobject]@{
        Duration = $dur
        Width    = [int](ConvertTo-Num $kv['width'])
        Height   = [int](ConvertTo-Num $kv['height'])
        Fps      = $fps
        Sar      = $kv['sample_aspect_ratio']
        HasAudio = $hasAudio
    }
}

function Get-KillMoment {
    <#
      Estimates when the kill happens in a clip, in seconds from the clip's start, by looking
      for the sharpest jump in game loudness (the shot and elimination sound) compared with
      the 1.5 s before it. Moments 68-97% of the way through are favoured, because auto
      clips put the kill there.

      Returns Time, Confidence (high / medium / low / guess) and Alternatives (other spikes).
      "guess" means no clear spike (or no audio): Time is then 85% of the clip.
      This is a heuristic: confirm it on the KillStrip image before trusting it.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$FFmpeg,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][double]$Duration,
        [bool]$HasAudio = $true
    )
    $fallback = [pscustomobject]@{ Time = [math]::Round($Duration * 0.85, 2); Confidence = 'guess'; Rise = 0.0; Alternatives = '' }
    if (-not $HasAudio) { return $fallback }

    # 50 ms windows of RMS loudness, printed to stdout.
    $af = 'aresample=16000,asetnsamples=n=800:p=0,astats=metadata=1:reset=1,ametadata=mode=print:key=lavfi.astats.Overall.RMS_level:file=-'
    $r = Invoke-Native -Exe $FFmpeg -Arguments @('-hide_banner', '-nostats', '-loglevel', 'error', '-i', $Path,
        '-vn', '-map', '0:a:0', '-af', $af, '-f', 'null', '-')

    $times = New-Object System.Collections.Generic.List[double]
    $dbs = New-Object System.Collections.Generic.List[double]
    foreach ($line in @($r.Output)) {
        $s = [string]$line
        $i = $s.IndexOf('pts_time:')
        if ($i -ge 0) {
            $v = ConvertTo-Num ($s.Substring($i + 9).Trim())
            if ($null -ne $v) { $times.Add($v) }
            continue
        }
        $i = $s.IndexOf('RMS_level=')
        if ($i -ge 0) {
            $v = ConvertTo-Num ($s.Substring($i + 10).Trim())
            if ($null -eq $v -or [double]::IsInfinity($v) -or [double]::IsNaN($v) -or $v -lt -100) { $v = -100.0 }
            $dbs.Add($v)
        }
    }
    $n = [math]::Min($times.Count, $dbs.Count)
    if ($n -lt 40) { return $fallback }

    $scores = New-Object 'double[]' $n
    $valid = New-Object 'bool[]' $n
    for ($i = 0; $i -lt $n; $i++) {
        $t = $times[$i]
        if ($t -lt 0.5 * $Duration -or $t -gt $Duration - 0.3) { continue }
        $lo = [math]::Max(0, $i - 30)
        $hi = $i - 5
        if ($hi -le $lo) { continue }
        $peak = -100.0
        for ($j = $i; $j -le [math]::Min($n - 1, $i + 3); $j++) { if ($dbs[$j] -gt $peak) { $peak = $dbs[$j] } }
        $pow = 0.0
        for ($j = $lo; $j -lt $hi; $j++) { $pow += [math]::Pow(10, $dbs[$j] / 10) }
        $prior = 10 * [math]::Log10([math]::Max($pow / ($hi - $lo), 1e-10))
        $f = $t / $Duration
        $w = 0.75
        if ($f -ge 0.68 -and $f -le 0.97) { $w = 1.0 }
        $scores[$i] = ($peak - $prior) * $w
        $valid[$i] = $true
    }

    # Up to 3 best spikes at least 1 s apart (ties go to the later one).
    $order = @(0..($n - 1) | Where-Object { $valid[$_] } | Sort-Object @{ Expression = { $scores[$_] }; Descending = $true }, @{ Expression = { $times[$_] }; Descending = $true })
    $picked = @()
    foreach ($i in $order) {
        $ok = $true
        foreach ($j in $picked) { if ([math]::Abs($times[$i] - $times[$j]) -lt 1.0) { $ok = $false; break } }
        if ($ok) { $picked += $i }
        if ($picked.Count -ge 3) { break }
    }
    if ($picked.Count -eq 0) { return $fallback }

    $onsets = @()
    foreach ($i in $picked) {
        # Several windows of one burst can tie; step back to where the burst starts.
        $peak = -100.0
        $first = [math]::Max(0, $i - 6)
        $last = [math]::Min($n - 1, $i + 3)
        for ($j = $first; $j -le $last; $j++) { if ($dbs[$j] -gt $peak) { $peak = $dbs[$j] } }
        $on = $i
        for ($j = $first; $j -le $last; $j++) { if ($dbs[$j] -ge $peak - 3) { $on = $j; break } }
        $onsets += [math]::Round($times[$on], 2)
    }

    $best = $scores[$picked[0]]
    $conf = 'guess'
    if ($best -ge 12) { $conf = 'high' } elseif ($best -ge 7) { $conf = 'medium' } elseif ($best -ge 4) { $conf = 'low' }
    if ($conf -eq 'guess') { return $fallback }

    $alts = @()
    for ($k = 1; $k -lt $onsets.Count; $k++) { $alts += (Format-Num $onsets[$k] '0.0#') }
    return [pscustomobject]@{
        Time         = $onsets[0]
        Confidence   = $conf
        Rise         = [math]::Round($best, 1)
        Alternatives = ($alts -join ', ')
    }
}

function Save-Frame {
    # One still at -At seconds, scaled to -Width px wide. Returns $true if the file was written.
    param([string]$FFmpeg, [string]$Path, [double]$At, [string]$Out, [int]$Width = 1280)
    if ($At -lt 0) { $At = 0 }
    $null = Invoke-Native -Exe $FFmpeg -Arguments @('-hide_banner', '-loglevel', 'error', '-y',
        '-ss', (Format-Num $At '0.###'), '-i', $Path, '-frames:v', '1', '-vf', ('scale={0}:-2' -f $Width), '-q:v', '2', $Out)
    return [bool](Test-Path -LiteralPath $Out)
}

function Save-KillStrip {
    # 6 frames from 1 s before to 1.5 s after -At, 640 px each, tiled 3x2 (1920 px wide).
    param([string]$FFmpeg, [string]$Path, [double]$At, [double]$Duration, [string]$Out)
    $start = [math]::Max(0.0, [math]::Min($At - 1.0, $Duration - 3.0))
    $vf = 'fps=2,scale=640:-2,tile=3x2'
    $null = Invoke-Native -Exe $FFmpeg -Arguments @('-hide_banner', '-loglevel', 'error', '-y',
        '-ss', (Format-Num $start '0.###'), '-t', '3', '-i', $Path, '-vf', $vf, '-frames:v', '1', '-q:v', '3', $Out)
    return [bool](Test-Path -LiteralPath $Out)
}

function Invoke-Encode {
    <#
      Runs ffmpeg with -Pre (inputs, filters, maps) + video encoder args + -Post, trying the
      hardware encoder first (h264_nvenc on Windows, h264_videotoolbox on macOS) and libx264
      second. -VideoK > 0 means a bitrate target (for -TargetMB).
      Returns the encoder name that worked, or $null.
    #>
    param([string]$FFmpeg, [string[]]$Pre, [string[]]$Post, [string]$Out, [double]$VideoK = 0)
    $hw = 'h264_nvenc'
    if ($script:OnMac) { $hw = 'h264_videotoolbox' }
    foreach ($enc in @($hw, 'libx264')) {
        if (Test-Path -LiteralPath $Out) { Remove-Item -LiteralPath $Out -Force }
        if ($enc -eq 'h264_videotoolbox') {
            # Apple VideoToolbox. Quality mode (-q:v) needs Apple silicon; Intel Macs fall back to libx264.
            if ($VideoK -gt 0) {
                $v = @('-c:v', 'h264_videotoolbox', '-b:v', ('{0}k' -f [math]::Floor($VideoK)),
                       '-maxrate', ('{0}k' -f [math]::Floor($VideoK * 1.3)), '-bufsize', ('{0}k' -f [math]::Floor($VideoK * 2)))
            } else {
                $v = @('-c:v', 'h264_videotoolbox', '-q:v', '65')
            }
        } elseif ($enc -eq 'h264_nvenc') {
            if ($VideoK -gt 0) {
                $v = @('-c:v', 'h264_nvenc', '-preset', 'p5', '-rc', 'vbr', '-b:v', ('{0}k' -f [math]::Floor($VideoK)),
                       '-maxrate', ('{0}k' -f [math]::Floor($VideoK * 1.3)), '-bufsize', ('{0}k' -f [math]::Floor($VideoK * 2)))
            } else {
                $v = @('-c:v', 'h264_nvenc', '-preset', 'p5', '-rc', 'vbr', '-cq', '19', '-b:v', '0')
            }
        } else {
            if ($VideoK -gt 0) {
                $v = @('-c:v', 'libx264', '-preset', 'veryfast', '-b:v', ('{0}k' -f [math]::Floor($VideoK)),
                       '-maxrate', ('{0}k' -f [math]::Floor($VideoK * 1.3)), '-bufsize', ('{0}k' -f [math]::Floor($VideoK * 2)))
            } else {
                $v = @('-c:v', 'libx264', '-crf', '18', '-preset', 'veryfast')
            }
        }
        $ffArgs = @('-hide_banner', '-loglevel', 'error', '-y') + $Pre + $v + $Post + @($Out)
        $r = Invoke-Native -Exe $FFmpeg -Arguments $ffArgs
        if ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath $Out) -and (Get-Item -LiteralPath $Out).Length -gt 0) { return $enc }
        if ($enc -eq 'h264_nvenc') { Write-Host 'h264_nvenc failed or unavailable (normal on AMD/Intel GPUs); retrying with libx264...' }
        if ($enc -eq 'h264_videotoolbox') { Write-Host 'h264_videotoolbox failed or unavailable (normal on Intel Macs); retrying with libx264...' }
    }
    if (Test-Path -LiteralPath $Out) { Remove-Item -LiteralPath $Out -Force }
    return $null
}

function Get-PlayerFile {
    # player.md next to SKILL.md (one folder up from scripts).
    return (Join-Path (Split-Path -Parent $PSScriptRoot) 'player.md')
}

function Get-OutputRoot {
    # Where saved clips and reels go (a <Game> subfolder is added by the callers):
    # Windows: the NVIDIA save folder when the NVIDIA app is set up, otherwise Videos\Clips.
    # macOS: Movies/Clips.
    if ($script:OnWindows -or $script:Sandbox) {
        $nv = Get-NvidiaFolders
        if ($nv.FromRegistry -or (Test-Path -LiteralPath $nv.SaveFolder)) { return $nv.SaveFolder }
    }
    return (Join-Path (Get-VideosFolder) 'Clips')
}

function ConvertTo-ClipDate {
    # Parses a -Since / -Until value. Preferred: "yyyy-MM-dd HH:mm" (local time).
    # Also accepts "yyyy-MM-dd", "yyyy-MM-ddTHH:mm:ss" and, as a last resort, this PC's date format.
    param([string]$Text, [string]$Name = 'time')
    if (-not $Text) { return $null }
    $t = $Text.Trim()
    $formats = [string[]]@('yyyy-MM-dd HH:mm', 'yyyy-MM-dd HH:mm:ss', 'yyyy-MM-dd H:mm', 'yyyy-MM-ddTHH:mm',
                          'yyyy-MM-ddTHH:mm:ss', 'yyyy-MM-dd', 'yyyy.MM.dd HH:mm', 'yyyy.MM.dd')
    $d = [datetime]::MinValue
    if ([datetime]::TryParseExact($t, $formats, $script:Inv, [Globalization.DateTimeStyles]::AssumeLocal, [ref]$d)) { return $d }
    if ([datetime]::TryParse($t, [ref]$d)) { return $d }
    Write-Host ('BAD_DATE: ' + $Name + ' "' + $Text + '" - use yyyy-MM-dd HH:mm, e.g. 2026-12-05 21:30')
    exit 1
}

function Get-TimeWindow {
    <#
      Builds the [From, To) window used to select clips by when they were written.
        -LastHours N      : the last N hours (decimals fine: 0.25 = 15 min, 72 = 3 days)
        -Since / -Until   : any exact range ("yyyy-MM-dd HH:mm"); either end may be left open
      Returns $null when none are given. Since/Until win over LastHours.
    #>
    param([double]$LastHours = 0, [string]$Since = '', [string]$Until = '')
    $now = Get-Date
    $from = $null
    $to = $null
    if ($Since -or $Until) {
        if ($Since) { $from = ConvertTo-ClipDate $Since 'Since' } else { $from = [datetime]::MinValue }
        if ($Until) { $to = ConvertTo-ClipDate $Until 'Until' } else { $to = $now.AddMinutes(1) }
        # A bare date for -Until means "through the end of that day".
        if ($Until -and $Until.Trim() -match '^\d{4}[-.]\d{2}[-.]\d{2}$') { $to = $to.AddDays(1) }
        if ($to -le $from) {
            Write-Host ('BAD_RANGE: Until (' + $to.ToString('yyyy-MM-dd HH:mm', $script:Inv) + ') must be after Since (' + $from.ToString('yyyy-MM-dd HH:mm', $script:Inv) + ')')
            exit 1
        }
    } elseif ($LastHours -gt 0) {
        $from = $now.AddHours(-1 * $LastHours)
        $to = $now.AddMinutes(1)
    } else {
        return $null
    }
    $label = ''
    if ($from -eq [datetime]::MinValue) { $label = 'up to ' + $to.ToString('yyyy-MM-dd HH:mm', $script:Inv) }
    else { $label = $from.ToString('yyyy-MM-dd HH:mm', $script:Inv) + ' to ' + $to.ToString('yyyy-MM-dd HH:mm', $script:Inv) }
    return [pscustomobject]@{ From = $from; To = $to; Label = $label }
}

# ---- history (what was seen, rated, saved, reeled, deleted) -----------------------
# Kept in %LOCALAPPDATA%\clip-picker\history.csv so it survives skill updates.

function Get-DataDir {
    # %LOCALAPPDATA%\clip-picker on Windows, ~/Library/Application Support/clip-picker on macOS.
    $base = $env:LOCALAPPDATA
    if ($script:OnMac) { $base = Join-Parts $HOME @('Library', 'Application Support') }
    if ($script:Sandbox) { $base = $script:Sandbox }
    if (-not $base) { $base = Get-TempDir }
    $d = Join-Path $base 'clip-picker'
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    return $d
}

function Get-HistoryFile { return (Join-Path (Get-DataDir) 'history.csv') }

function Get-ClipKey {
    param([string]$Name, $Size)
    return ($Name + '|' + [string]$Size)
}

function Get-ClipSnapshot {
    # Everything the history needs about a clip, read while the file still exists.
    param([Parameter(Mandatory = $true)]$File)
    if ($File -is [string]) { $File = Get-Item -LiteralPath $File -ErrorAction Stop }
    return [pscustomobject]@{
        Name     = $File.Name
        Size     = $File.Length
        Game     = Get-ClipGame $File
        ClipTime = (Get-ClipTime $File).ToString('yyyy-MM-dd HH:mm:ss', $script:Inv)
        Path     = $File.FullName
    }
}

function Add-HistoryRecord {
    <#
      Appends one row. Action: seen | rated | saved | autosaved | reel | deleted.
      Never throws: a history problem must not break the real work.
    #>
    param($File, $Snap, [Parameter(Mandatory = $true)][string]$Action,
          [string]$Tier = '', [string]$Note = '', [string]$Kill = '', [string]$Thumb = '')
    try {
        if (-not $Snap) { $Snap = Get-ClipSnapshot $File }
        $row = [pscustomobject]@{
            When     = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', $script:Inv)
            Action   = $Action
            Name     = $Snap.Name
            Size     = $Snap.Size
            Game     = $Snap.Game
            ClipTime = $Snap.ClipTime
            Tier     = $Tier
            Note     = $Note
            Kill     = $Kill
            Path     = $Snap.Path
            Thumb    = $Thumb
        }
        $row | Export-Csv -LiteralPath (Get-HistoryFile) -Append -NoTypeInformation -Encoding UTF8
    } catch {
        Write-Host ('(clip-picker history not updated: ' + $_.Exception.Message + ')')
    }
}

function Get-History {
    $f = Get-HistoryFile
    if (-not (Test-Path -LiteralPath $f)) { return @() }
    try { return @(Import-Csv -LiteralPath $f) } catch { return @() }
}

function Get-SavedIndex {
    # name|size -> full path, for every clip in the recorders' saved folders and the save folder.
    $roots = @(Get-ClipSources -Recorder All | Where-Object { $_.Role -eq 'Saved' -and $_.Exists })
    $outRoot = Get-OutputRoot
    if ((Test-Path -LiteralPath $outRoot) -and (@($roots | Where-Object { $_.Path -eq $outRoot }).Count -eq 0)) {
        $roots += [pscustomobject]@{ Path = $outRoot; Recurse = $true }
    }
    $index = @{}
    foreach ($r in $roots) {
        foreach ($f in @(Get-ChildItem -LiteralPath $r.Path -Recurse:([bool]$r.Recurse) -File -ErrorAction SilentlyContinue)) {
            $index[(Get-ClipKey $f.Name $f.Length)] = $f.FullName
        }
    }
    return $index
}

function Copy-ClipVerified {
    <#
      Copies a clip into $Dir (never moves or deletes). Returns an object with
      Status = SAVED | ALREADY_SAVED | FAILED, Target and Message.
    #>
    param([Parameter(Mandatory = $true)]$Src, [Parameter(Mandatory = $true)][string]$Dir)
    if ($Src -is [string]) { $Src = Get-Item -LiteralPath $Src }
    if (-not (Test-Path -LiteralPath $Dir)) { New-Item -ItemType Directory -Path $Dir -Force | Out-Null }
    $target = Join-Path $Dir $Src.Name
    if ($target -eq $Src.FullName) { return [pscustomobject]@{ Status = 'ALREADY_SAVED'; Target = $target; Message = '' } }
    if (Test-Path -LiteralPath $target) {
        if ((Get-Item -LiteralPath $target).Length -eq $Src.Length) {
            return [pscustomobject]@{ Status = 'ALREADY_SAVED'; Target = $target; Message = '' }
        }
        $base = [IO.Path]::GetFileNameWithoutExtension($Src.Name)
        $k = 2
        do {
            $target = Join-Path $Dir ('{0} ({1}){2}' -f $base, $k, $Src.Extension)
            $k++
        } while (Test-Path -LiteralPath $target)
    }
    try {
        Copy-Item -LiteralPath $Src.FullName -Destination $target
    } catch {
        return [pscustomobject]@{ Status = 'FAILED'; Target = $target; Message = $_.Exception.Message }
    }
    $copy = Get-Item -LiteralPath $target
    if ($copy.Length -ne $Src.Length) {
        return [pscustomobject]@{ Status = 'FAILED'; Target = $target; Message = ('size mismatch ({0} vs {1} bytes); the original was left in place' -f $copy.Length, $Src.Length) }
    }
    return [pscustomobject]@{ Status = 'SAVED'; Target = $target; Message = '' }
}

function Get-TierRank {
    param([string]$Tier)
    switch ($Tier) { 'S' { return 4 } 'A' { return 3 } 'B' { return 2 } 'C' { return 1 } }
    return 0
}
