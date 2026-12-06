<#
.SYNOPSIS
  Quietly copies new NVIDIA Highlights clips out of Temp before cleanup can wipe them.

.DESCRIPTION
  Made to run unattended: from a Claude Code SessionStart hook, or from a Windows scheduled
  task (install-autosave.ps1). It only COPIES, never moves or deletes. For each clip in the
  NVIDIA Highlights Temp folder written in the last -Hours that has no saved copy yet (same
  name and size anywhere in the saved folders), it copies it to <save folder>\<Game>\ and
  verifies the size. Death clips (.Eliminated.) are skipped unless -All is given.

  Prints one short summary line (nothing with -Quiet when there was nothing to do), logs to
  %LOCALAPPDATA%\clip-picker\autosave.log, and always exits 0 so it can never block a session.

.PARAMETER Hours
  Look back this many hours (default 72).
.PARAMETER Game
  Only clips whose path contains this text.
.PARAMETER All
  Also copy death clips.
.PARAMETER MinFreeGB
  Stop copying if the save drive would drop below this much free space (default 5).
.PARAMETER Quiet
  Print nothing when no clip needed copying.
#>
param(
    [double]$Hours = 72,
    [string]$Game = '',
    [switch]$All,
    [double]$MinFreeGB = 5,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
try {
    . (Join-Path $PSScriptRoot 'common.ps1')

    $logFile = Join-Path (Get-DataDir) 'autosave.log'
    function Write-Log([string]$m) {
        try { Add-Content -LiteralPath $logFile -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss', $script:Inv) + '  ' + $m) -Encoding UTF8 } catch { }
    }

    $temps = @(Get-ClipSources -Recorder NVIDIA | Where-Object { $_.Role -eq 'Temp' -and $_.Exists })
    if ($temps.Count -eq 0) {
        if (-not $Quiet) { Write-Output 'clip-picker autosave: no NVIDIA Highlights folder found.' }
        exit 0
    }

    $cutoff = (Get-Date).AddHours(-1 * $Hours)
    $settle = (Get-Date).AddSeconds(-20)   # skip clips that may still be being written
    $candidates = @()
    foreach ($t in $temps) {
        $candidates += @(Get-ChildItem -LiteralPath $t.Path -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -eq '.mp4' -and $_.LastWriteTime -ge $cutoff -and $_.LastWriteTime -lt $settle })
    }
    if ($Game) { $candidates = @($candidates | Where-Object { $_.FullName -like "*$Game*" }) }
    if (-not $All) { $candidates = @($candidates | Where-Object { (Get-ClipKind $_.Name) -ne 'Death' }) }
    if ($candidates.Count -eq 0) {
        if (-not $Quiet) { Write-Output 'clip-picker autosave: nothing new in Highlights.' }
        exit 0
    }

    $index = Get-SavedIndex
    $root = Get-OutputRoot
    $todo = @($candidates | Where-Object { -not $index.ContainsKey((Get-ClipKey $_.Name $_.Length)) } | Sort-Object LastWriteTime)
    if ($todo.Count -eq 0) {
        if (-not $Quiet) { Write-Output 'clip-picker autosave: all recent clips are already saved.' }
        exit 0
    }

    $copied = 0
    $mb = 0.0
    $problems = @()
    foreach ($f in $todo) {
        try {
            $drive = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($root))
            $free = (New-Object IO.DriveInfo $drive).AvailableFreeSpace
            if (($free - $f.Length) -lt ($MinFreeGB * 1GB)) {
                $problems += ('low disk space on ' + $drive + ', stopped')
                break
            }
        } catch { }
        $dir = Join-Path $root (Get-ClipGame $f)
        $r = Copy-ClipVerified -Src $f -Dir $dir
        if ($r.Status -eq 'FAILED') {
            $problems += ($f.Name + ': ' + $r.Message)
            Write-Log ('FAILED ' + $f.FullName + ': ' + $r.Message)
            continue
        }
        if ($r.Status -eq 'SAVED') {
            $copied++
            $mb += $f.Length / 1MB
            Write-Log ('SAVED ' + $r.Target)
        }
        Add-HistoryRecord -File $f -Action 'autosaved' -Note $r.Target
    }

    $line = 'clip-picker autosave: copied {0} new clip(s), {1} MB, to {2}' -f $copied, (Format-Num $mb '0'), $root
    if ($problems.Count -gt 0) { $line += ' - problems: ' + ($problems -join '; ') }
    if ($copied -gt 0 -or $problems.Count -gt 0 -or -not $Quiet) { Write-Output $line }
} catch {
    Write-Output ('clip-picker autosave: skipped (' + $_.Exception.Message + ')')
}
exit 0
