<#
.SYNOPSIS
  First-run check for clip-picker: ffmpeg, graphics card, recorder folders and player.md.

.DESCRIPTION
  Read-only. Prints:
    FFMPEG / FFPROBE   path or MISSING
    GPU                each graphics adapter (NVIDIA -> NVIDIA app Highlights and NVENC;
                       AMD -> ReLive; anything -> Xbox Game Bar or Medal)
    SOURCE             each recorder folder: exists or missing, number of clips, newest clip
    SAVE_FOLDER        where saved clips and reels will go
    PLAYER_MD          missing | template | filled, and its path
#>
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$ff = Find-FFTool -Name ffmpeg
$fp = Find-FFTool -Name ffprobe
if ($ff) { Write-Output ('FFMPEG: ' + $ff) } else { Write-Output 'FFMPEG: MISSING (install: winget install --id Gyan.FFmpeg -e)' }
if ($fp) { Write-Output ('FFPROBE: ' + $fp) } else { Write-Output 'FFPROBE: MISSING' }

$gpus = @()
try {
    $gpus = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop | ForEach-Object { $_.Name })
} catch {
    try { $gpus = @(Get-WmiObject -Class Win32_VideoController | ForEach-Object { $_.Name }) } catch { $gpus = @() }
}
if ($gpus.Count -eq 0) { Write-Output 'GPU: unknown' }
foreach ($g in $gpus) {
    $hint = ''
    if ($g -match 'NVIDIA') { $hint = ' -> NVIDIA app Highlights; fast NVENC encoding' }
    elseif ($g -match 'AMD|Radeon') { $hint = ' -> AMD ReLive (or Xbox Game Bar / Medal)' }
    elseif ($g -match 'Intel|Arc') { $hint = ' -> Xbox Game Bar or Medal' }
    Write-Output ('GPU: ' + $g + $hint)
}

foreach ($s in @(Get-ClipSources -Recorder All)) {
    $state = 'missing'
    $countText = ''
    if ($s.Exists) {
        $files = @(Get-ChildItem -LiteralPath $s.Path -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -match '^\.(mp4|mkv|mov)$' })
        $state = 'exists'
        $countText = ', {0} clip(s)' -f $files.Count
        if ($files.Count -gt 0) {
            $newest = ($files | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime
            $countText += ', newest ' + $newest.ToString('yyyy-MM-dd HH:mm', $script:Inv)
        }
    }
    Write-Output ('SOURCE: {0} {1}: {2} ({3}{4})' -f $s.Recorder, $s.Role, $s.Path, $state, $countText)
}

Write-Output ('SAVE_FOLDER: ' + (Get-OutputRoot))

$pm = Get-PlayerFile
if (-not (Test-Path -LiteralPath $pm)) {
    Write-Output ('PLAYER_MD: missing (' + $pm + ')')
} else {
    $text = Get-Content -LiteralPath $pm -Raw
    # "template" while the gamertag is still a placeholder; optional fields may stay blank.
    if ($text -match 'Gamertag:\*\*\s*`?<') { Write-Output ('PLAYER_MD: template (' + $pm + ')') }
    else { Write-Output ('PLAYER_MD: filled (' + $pm + ')') }
}
