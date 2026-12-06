<#
.SYNOPSIS
  Lists (and, only with -Delete, removes) clips from recorder TEMP folders: old ones,
  the last N hours, or specific clips.

.DESCRIPTION
  Only touches temporary auto-clip folders (NVIDIA app Highlights). Never touches saved
  folders. By default it is a DRY RUN: it lists the selected clips, marks which ones
  already have a verified saved copy (same name and size in a saved folder), totals the
  space, and deletes nothing.

  Claude must show the list to the player and get a clear yes before running it again
  with -Delete. With -Delete, only clips that have a saved copy are removed, unless
  -IncludeUnsaved is also given. Files go to the Recycle Bin unless -Permanent is given.

.PARAMETER Days
  Only clips last written more than this many days ago (default 3).
.PARAMETER LastHours
  Instead of old clips, pick clips written in the last N hours. Any amount: 1 = the last
  hour, 0.25 = 15 minutes, 48 = two days. Overrides -Days. Recent clips are usually unsaved,
  so they are only removed together with -IncludeUnsaved.
.PARAMETER Since
  Pick clips written at or after this local time, "yyyy-MM-dd HH:mm" (or just "yyyy-MM-dd").
.PARAMETER Until
  Pick clips written before this local time. A bare date means through the end of that day.
  Since/Until can be used alone or together and override -LastHours and -Days.
.PARAMETER Only
  Instead of a time window, pick exactly these clip files. Give them as plain arguments
  (clean-temp.ps1 "<a.mp4>" "<b.mp4>") or comma-joined after -Only.
  They must be inside a Temp folder; anything else is refused.
.PARAMETER Game
  Only clips whose path contains this text.
.PARAMETER IncludeUnsaved
  Also remove clips that were never saved (they are gone for good after the Recycle Bin).
.PARAMETER Delete
  Actually remove the listed clips. Without it nothing is deleted.
.PARAMETER Permanent
  Delete instead of sending to the Recycle Bin.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File clean-temp.ps1 -Days 7
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File clean-temp.ps1 -LastHours 1 -IncludeUnsaved
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File clean-temp.ps1 -Since "2026-12-05 21:00" -Until "2026-12-05 23:30"
#>
param(
    [double]$Days = 3,
    [double]$LastHours = 0,
    [string]$Since = '',
    [string]$Until = '',
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)][string[]]$Only = @(),
    [string]$Game = '',
    [switch]$IncludeUnsaved,
    [switch]$Delete,
    [switch]$Permanent
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$sources = @(Get-ClipSources -Recorder All)
$tempRoots = @($sources | Where-Object { $_.Role -eq 'Temp' -and $_.Exists })
if ($tempRoots.Count -eq 0) {
    Write-Output 'NO_TEMP_FOLDER: no recorder temp folder found. Only NVIDIA app Highlights (Windows) keeps clips in Temp; other recorders save straight to a normal folder, which this script never cleans.'
    exit 0
}

# Index of saved copies: name|size across every saved folder and the clip-picker save folder.
$savedIndex = Get-SavedIndex

# Which clips: -Only list, -LastHours window, or older than -Days.
$onlyFull = @()
foreach ($o in @($Only)) {
    if (-not $o) { continue }
    foreach ($part in $o.Split(',')) {
        $q = $part.Trim().Trim('"').Trim("'")
        if (-not $q) { continue }
        if (-not (Test-Path -LiteralPath $q -PathType Leaf)) { Write-Output ('NOT_FOUND: ' + $q); continue }
        $full = [IO.Path]::GetFullPath($q)
        $inTemp = $false
        foreach ($root in $tempRoots) {
            $rp = [IO.Path]::GetFullPath($root.Path).TrimEnd([char[]]@('\', '/')) + [string][IO.Path]::DirectorySeparatorChar
            if ($full.StartsWith($rp, [StringComparison]::OrdinalIgnoreCase)) { $inTemp = $true }
        }
        if ($inTemp) { $onlyFull += $full } else { Write-Output ('REFUSED (not in a Temp folder): ' + $q) }
    }
}
$useOnly = (@($Only | Where-Object { $_ }).Count -gt 0)
if ($useOnly -and $onlyFull.Count -eq 0) {
    Write-Output 'NOTHING_TO_CLEAN: none of the given clips are in a Temp folder.'
    exit 0
}
$cutoff = (Get-Date).AddDays(-1 * $Days)
$tw = Get-TimeWindow -LastHours $LastHours -Since $Since -Until $Until
if ($useOnly) { $window = 'the listed clips' }
elseif ($tw) { $window = 'clips written ' + $tw.Label }
else { $window = ('clips older than {0} day(s)' -f $Days) }

$rows = @()
foreach ($root in $tempRoots) {
    $files = @(Get-ChildItem -LiteralPath $root.Path -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -match '^\.(mp4|mkv|mov)$' })
    if ($useOnly) {
        $files = @($files | Where-Object { $onlyFull -contains $_.FullName })
    } elseif ($tw) {
        $files = @($files | Where-Object { $_.LastWriteTime -ge $tw.From -and $_.LastWriteTime -lt $tw.To })
    } else {
        $files = @($files | Where-Object { $_.LastWriteTime -lt $cutoff })
    }
    foreach ($f in $files) {
        if ($Game -and $f.FullName -notlike "*$Game*") { continue }
        $key = $f.Name + '|' + $f.Length
        $saved = $savedIndex.ContainsKey($key)
        $rows += [pscustomobject]@{
            Root    = $root.Path
            File    = $f.FullName
            Date    = $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm', $script:Inv)
            MB      = [math]::Round($f.Length / 1MB, 1)
            Saved   = $saved
            Remove  = ($saved -or $IncludeUnsaved)
        }
    }
}

if ($rows.Count -eq 0) {
    Write-Output ('NOTHING_TO_CLEAN: no Temp clips match ({0}).' -f $window)
    exit 0
}

$toRemove = @($rows | Where-Object { $_.Remove })
$kept = @($rows | Where-Object { -not $_.Remove })
$mbRemove = 0.0; foreach ($x in $toRemove) { $mbRemove += $x.MB }
$mbKept = 0.0; foreach ($x in $kept) { $mbKept += $x.MB }

Write-Output ($rows | Select-Object Date, MB, Saved, Remove, File | Format-Table -AutoSize | Out-String -Width 400)
Write-Output ('SELECTION: ' + $window)
Write-Output ('WOULD_REMOVE: {0} clip(s), {1} MB ({2})' -f $toRemove.Count, (Format-Num $mbRemove '0'), $(if ($IncludeUnsaved) { 'saved and unsaved' } else { 'only clips with a verified saved copy' }))
Write-Output ('KEEPING: {0} unsaved clip(s), {1} MB (add -IncludeUnsaved to remove them too)' -f $kept.Count, (Format-Num $mbKept '0'))

if (-not $Delete) {
    Write-Output 'DRY_RUN: nothing was deleted. Ask the player first; rerun with -Delete only after they say yes.'
    exit 0
}

if (-not $Permanent -and $script:OnWindows) { Add-Type -AssemblyName Microsoft.VisualBasic }
$done = 0
$freed = 0.0
foreach ($x in $toRemove) {
    # Safety: only files inside a temp root.
    $sep = [string][IO.Path]::DirectorySeparatorChar
    $rootFull = [IO.Path]::GetFullPath($x.Root).TrimEnd([char[]]@('\', '/')) + $sep
    $fileFull = [IO.Path]::GetFullPath($x.File)
    if (-not $fileFull.StartsWith($rootFull, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Output ('SKIPPED (outside temp folder): ' + $x.File)
        continue
    }
    $snap = $null
    try { $snap = Get-ClipSnapshot $fileFull } catch { }
    try {
        if ($Permanent) {
            Remove-Item -LiteralPath $fileFull -Force
        } else {
            if ($script:OnWindows) {
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($fileFull,
                    [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                    [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
            } else {
                # macOS: move to the Trash, keeping both if the name is taken.
                $trash = Join-Path $HOME '.Trash'
                $dest = Join-Path $trash ([IO.Path]::GetFileName($fileFull))
                $k = 2
                while (Test-Path -LiteralPath $dest) {
                    $dest = Join-Path $trash ('{0} {1}{2}' -f [IO.Path]::GetFileNameWithoutExtension($fileFull), $k, [IO.Path]::GetExtension($fileFull))
                    $k++
                }
                Move-Item -LiteralPath $fileFull -Destination $dest
            }
        }
        $done++
        $freed += $x.MB
        if ($snap) { Add-HistoryRecord -Snap $snap -Action 'deleted' -Note $(if ($Permanent) { 'permanent' } else { 'recycle bin' }) }
    } catch {
        Write-Output ('FAILED: ' + $x.File + ': ' + $_.Exception.Message)
    }
}
$where = 'to the Recycle Bin'
if ($Permanent) { $where = 'permanently' }
Write-Output ('DELETED: {0} clip(s), {1} MB, {2}' -f $done, (Format-Num $freed '0'), $where)
