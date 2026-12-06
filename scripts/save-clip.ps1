<#
.SYNOPSIS
  Copies clips (e.g. out of the NVIDIA Highlights TEMP folder) into the save folder.

.DESCRIPTION
  Copies (never moves or deletes) each clip to <save folder>\<Game>\ and checks
  that the copy has the same size as the original. A clip that is already saved with the
  same size is left alone. The save folder is the NVIDIA app's save folder, or Videos\Clips
  when the NVIDIA app isn't set up. Prints one SAVED / ALREADY_SAVED / FAILED line per clip.

.PARAMETER Clips
  Clip paths. Pass them as separate arguments; comma-joined also works.
.PARAMETER Game
  Subfolder name (default: from each clip's filename, e.g. Fortnite).
.PARAMETER Dest
  Save into this folder instead of <save folder>\<Game>.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File save-clip.ps1 "C:\...\Fortnite 2026.12.05 - 22.57.27.15.Elimination.DVR.mp4"
#>
param(
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
    [string[]]$Clips,
    [string]$Game = '',
    [string]$Dest = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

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
if ($paths.Count -eq 0) {
    Write-Output 'Usage: save-clip.ps1 <clip.mp4> [<clip2.mp4> ...] [-Game Fortnite] [-Dest folder]'
    exit 1
}

$root = Get-OutputRoot
$failed = 0
foreach ($p in $paths) {
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        Write-Output "FAILED: not found: $p"
        $failed++
        continue
    }
    $src = Get-Item -LiteralPath $p
    $g = $Game
    if (-not $g) { $g = Get-ClipGame $src }
    $dir = $Dest
    if (-not $dir) { $dir = Join-Path $root $g }
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    $target = Join-Path $dir $src.Name
    if ($target -eq $src.FullName) {
        Write-Output ('ALREADY_SAVED: ' + $target)
        continue
    }
    if (Test-Path -LiteralPath $target) {
        if ((Get-Item -LiteralPath $target).Length -eq $src.Length) {
            Write-Output ('ALREADY_SAVED: ' + $target)
            continue
        }
        # Same name, different size: keep both.
        $base = [IO.Path]::GetFileNameWithoutExtension($src.Name)
        $k = 2
        do {
            $target = Join-Path $dir ('{0} ({1}){2}' -f $base, $k, $src.Extension)
            $k++
        } while (Test-Path -LiteralPath $target)
    }

    try {
        Copy-Item -LiteralPath $src.FullName -Destination $target
    } catch {
        Write-Output ('FAILED: copy error for ' + $src.FullName + ': ' + $_.Exception.Message)
        $failed++
        continue
    }

    $copy = Get-Item -LiteralPath $target
    if ($copy.Length -eq $src.Length) {
        Write-Output ('SAVED: {0} ({1} MB)' -f $target, (Format-Num ($copy.Length / 1MB) '0.0'))
    } else {
        Write-Output ('FAILED: size mismatch for {0} ({1} vs {2} bytes). The original was left in place.' -f $target, $copy.Length, $src.Length)
        $failed++
    }
}

if ($failed -gt 0) { exit 1 }
