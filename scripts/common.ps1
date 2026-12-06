# common.ps1 - shared helpers for the clip-picker skill.
# Dot-source it from the other scripts:  . (Join-Path $PSScriptRoot 'common.ps1')
# Written for Windows PowerShell 5.1: no &&, ??, ternaries or pipeline chain operators.

$script:Inv = [Globalization.CultureInfo]::InvariantCulture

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
      Returns the full path of ffmpeg.exe or ffprobe.exe, or $null.
      Order: PATH (Get-Command) -> recursive search of the WinGet Packages folder
      -> common install locations (WinGet Links, scoop, chocolatey, C:\ffmpeg\bin, Program Files).
      After `winget install --id Gyan.FFmpeg -e` the tool is often NOT on PATH in the
      current shell, and the WinGet Links shim may not exist, so the package search matters.
    #>
    param([Parameter(Mandatory = $true)][ValidateSet('ffmpeg', 'ffprobe')][string]$Name)

    $cmd = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Path }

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
        Write-Host 'ffmpeg/ffprobe not found. Install with:  winget install --id Gyan.FFmpeg -e'
        Write-Host 'Then run this script again (no need to restart the shell; it searches the WinGet folder).'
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
    #>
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

    if (-not $save) {
        $videos = [Environment]::GetFolderPath('MyVideos')
        if (-not $videos -and $env:USERPROFILE) { $videos = Join-Path $env:USERPROFILE 'Videos' }
        $save = Join-Path $videos 'NVIDIA'
    }
    if (-not $temp) { $temp = $env:TEMP }

    $highlights = Join-Path $temp 'Highlights'
    if (-not (Test-Path -LiteralPath $highlights)) {
        # Fallbacks: %TEMP%\Highlights and %LOCALAPPDATA%\Temp\Highlights
        $alts = @()
        if ($env:TEMP) { $alts += (Join-Path $env:TEMP 'Highlights') }
        if ($env:LOCALAPPDATA) { $alts += (Join-Path $env:LOCALAPPDATA 'Temp\Highlights') }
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
    # Kill = ".Elimination.", Death = ".Eliminated.", Replay = manual/instant replay save,
    # otherwise the event word from the filename (e.g. a future "Victory") or "Clip".
    param([Parameter(Mandatory = $true)][string]$Name)
    if ($Name -match '\.Elimination\.') { return 'Kill' }
    if ($Name -match '\.Eliminated\.') { return 'Death' }
    $m = [regex]::Match($Name, '\.(?<ev>[A-Za-z][A-Za-z_]*)\.DVR\.mp4$')
    if ($m.Success) { return $m.Groups['ev'].Value }
    if ($Name -match '\.DVR\.mp4$') { return 'Replay' }
    return 'Clip'
}

function Get-ClipGame {
    # Game name from the filename prefix, else the parent folder name.
    param([Parameter(Mandatory = $true)]$File)
    if ($File -is [string]) { $File = Get-Item -LiteralPath $File }
    $m = [regex]::Match($File.Name, $script:ClipNameRegex)
    if ($m.Success -and $m.Groups['game'].Value.Trim()) { return $m.Groups['game'].Value.Trim() }
    return $File.Directory.Name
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
