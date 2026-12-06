<#
.SYNOPSIS
  Grabs stills from a clip at chosen times, to check a kill moment or pick a thumbnail.

.PARAMETER Clip
  The clip file.
.PARAMETER At
  Seconds from the clip's start, comma-separated, e.g. "15.9,16.4,17".
.PARAMETER Width
  Frame width in pixels (default 1280).
.PARAMETER Strip
  Also save a 6-frame strip (1 s before to 1.5 s after) around each time.
.PARAMETER OutDir
  Folder for the images (default: a new folder under %TEMP%\clip-picker).

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File frame-at.ps1 "C:\...\clip.mp4" -At "15.9,16.4" -Strip
#>
param(
    [Parameter(Mandatory = $true, Position = 0)][string]$Clip,
    [Parameter(Mandatory = $true)][string]$At,
    [int]$Width = 1280,
    [switch]$Strip,
    [string]$OutDir = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

if (-not (Test-Path -LiteralPath $Clip -PathType Leaf)) {
    Write-Output "CLIP_NOT_FOUND: $Clip"
    exit 1
}
$tools = Get-FFTools
$info = Get-MediaInfo -FFprobe $tools.ffprobe -Path $Clip
$dur = [double]$info.Duration

if (-not $OutDir) { $OutDir = Join-Path (Join-Path (Get-TempDir) 'clip-picker') ('frames-' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }

foreach ($tok in $At.Split(',')) {
    $t = ConvertTo-Num $tok
    if ($null -eq $t) { Write-Output ('BAD_TIME: ' + $tok); continue }
    $t = [math]::Max(0.0, [math]::Min($t, $dur - 0.05))
    $label = (Format-Num $t '0.00').Replace('.', '_')
    $jpg = Join-Path $OutDir ('at-' + $label + '.jpg')
    if (Save-Frame -FFmpeg $tools.ffmpeg -Path $Clip -At $t -Out $jpg -Width $Width) {
        Write-Output ('FRAME ' + (Format-Num $t '0.00') + ': ' + $jpg)
    } else {
        Write-Output ('FRAME_FAILED ' + (Format-Num $t '0.00'))
    }
    if ($Strip) {
        $sj = Join-Path $OutDir ('strip-' + $label + '.jpg')
        if (Save-KillStrip -FFmpeg $tools.ffmpeg -Path $Clip -At $t -Duration $dur -Out $sj) {
            Write-Output ('STRIP ' + (Format-Num $t '0.00') + ': ' + $sj)
        }
    }
}
Write-Output ('FRAMES_DIR: ' + $OutDir)
