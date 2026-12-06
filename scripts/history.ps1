<#
.SYNOPSIS
  The clip-picker history: rate clips, see what was reviewed, build the personal-bests board.

.DESCRIPTION
  History lives in %LOCALAPPDATA%\clip-picker\history.csv. grab-frames.ps1 records every clip
  it shows as "seen", save-clip.ps1 "saved", autosave.ps1 "autosaved", make-reel.ps1 "reel",
  clean-temp.ps1 "deleted". Claude records its verdicts with "rate".

  history.ps1 rate "<clip>" -Tier S -Note "1v3 clutch, +10,000 XP" -Kill 16.4
      Records a tier (S/A/B/C) and a short note, and makes a thumbnail at the kill.
  history.ps1 show [-Days 14]
      Recent activity, newest first.
  history.ps1 board [-Weeks 12]
      Writes "clip-picker personal bests.html" (and .md) in the save folder: all-time top 10,
      best per week, best per game, with thumbnails. Prints BOARD: <path>.
#>
param(
    [Parameter(Position = 0)][ValidateSet('show', 'rate', 'board')][string]$Command = 'show',
    [Parameter(Position = 1)][string]$Clip = '',
    [ValidateSet('', 'S', 'A', 'B', 'C')][string]$Tier = '',
    [string]$Note = '',
    [string]$Kill = '',
    [double]$Days = 14,
    [int]$Weeks = 12
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

function Get-HtmlText([string]$t) { return [System.Net.WebUtility]::HtmlEncode($t) }
function ConvertTo-FileUri([string]$p) {
    if (-not $p) { return '' }
    try { return ([Uri]$p).AbsoluteUri } catch { return '' }
}

# ---- rate ----------------------------------------------------------------------------
if ($Command -eq 'rate') {
    if (-not $Clip -or -not $Tier) {
        Write-Output 'Usage: history.ps1 rate "<clip>" -Tier S|A|B|C [-Note "..."] [-Kill 16.4]'
        exit 1
    }
    if (-not (Test-Path -LiteralPath $Clip -PathType Leaf)) {
        Write-Output "CLIP_NOT_FOUND: $Clip"
        exit 1
    }
    $file = Get-Item -LiteralPath $Clip
    $thumb = ''
    $ff = Find-FFTool -Name ffmpeg
    $fp = Find-FFTool -Name ffprobe
    if ($ff -and $fp) {
        $info = Get-MediaInfo -FFprobe $fp -Path $file.FullName
        $at = ConvertTo-Num $Kill
        if ($null -eq $at -and $info.Duration) { $at = [double]$info.Duration * 0.85 }
        if ($null -ne $at) {
            $thumbDir = Join-Path (Get-DataDir) 'thumbs'
            if (-not (Test-Path -LiteralPath $thumbDir)) { New-Item -ItemType Directory -Path $thumbDir -Force | Out-Null }
            $thumbPath = Join-Path $thumbDir ([IO.Path]::GetFileNameWithoutExtension($file.Name) + '.jpg')
            $limit = $at + 0.15
            if ($info.Duration) { $limit = [math]::Min($limit, [double]$info.Duration - 0.05) }
            if (Save-Frame -FFmpeg $ff -Path $file.FullName -At $limit -Out $thumbPath -Width 640) { $thumb = $thumbPath }
        }
    }
    Add-HistoryRecord -File $file -Action 'rated' -Tier $Tier -Note $Note -Kill $Kill -Thumb $thumb
    Write-Output ('RATED: {0} = {1}{2}' -f $file.Name, $Tier, $(if ($Note) { ' (' + $Note + ')' } else { '' }))
    exit 0
}

$history = @(Get-History)
if ($history.Count -eq 0) {
    Write-Output 'NO_HISTORY: nothing recorded yet. It fills up as clips are reviewed, rated and saved.'
    exit 0
}

# ---- show ----------------------------------------------------------------------------
if ($Command -eq 'show') {
    $since = (Get-Date).AddDays(-1 * $Days).ToString('yyyy-MM-dd HH:mm:ss', $script:Inv)
    $recent = @($history | Where-Object { $_.When -ge $since } | Sort-Object When -Descending)
    $lastSeen = @($history | Where-Object { $_.Action -eq 'seen' } | Sort-Object When -Descending | Select-Object -First 1)
    if ($lastSeen.Count -gt 0) { Write-Output ('LAST_REVIEW: ' + $lastSeen[0].When) }
    Write-Output ('ACTIVITY (last {0} days): {1} record(s)' -f $Days, $recent.Count)
    Write-Output ($recent | Select-Object When, Action, Tier, Game, ClipTime, Note, Name | Format-Table -AutoSize | Out-String -Width 400)
    exit 0
}

# ---- board ---------------------------------------------------------------------------
# Latest rating per clip, plus where a saved copy lives (if any).
$latest = @{}
$savedAt = @{}
foreach ($h in ($history | Sort-Object When)) {
    $key = Get-ClipKey $h.Name $h.Size
    if ($h.Action -eq 'rated' -and $h.Tier) { $latest[$key] = $h }
    if (($h.Action -eq 'saved' -or $h.Action -eq 'autosaved') -and $h.Note) { $savedAt[$key] = $h.Note }
}
if ($latest.Count -eq 0) {
    Write-Output 'NO_RATINGS: no clips rated yet. Rate clips with: history.ps1 rate "<clip>" -Tier A -Note "..."'
    exit 0
}

$entries = @()
foreach ($key in $latest.Keys) {
    $h = $latest[$key]
    $link = ''
    if ($savedAt.ContainsKey($key) -and (Test-Path -LiteralPath $savedAt[$key])) { $link = $savedAt[$key] }
    elseif ($h.Path -and (Test-Path -LiteralPath $h.Path)) { $link = $h.Path }
    $ct = [datetime]::MinValue
    [void][datetime]::TryParseExact($h.ClipTime, 'yyyy-MM-dd HH:mm:ss', $script:Inv, [Globalization.DateTimeStyles]::None, [ref]$ct)
    $entries += [pscustomobject]@{
        Tier     = $h.Tier
        Rank     = Get-TierRank $h.Tier
        Game     = $h.Game
        ClipTime = $ct
        Note     = $h.Note
        Name     = $h.Name
        Thumb    = $(if ($h.Thumb -and (Test-Path -LiteralPath $h.Thumb)) { $h.Thumb } else { '' })
        Link     = $link
    }
}
$sorted = @($entries | Sort-Object @{ Expression = 'Rank'; Descending = $true }, @{ Expression = 'ClipTime'; Descending = $true })

function Get-WeekStart([datetime]$d) {
    $offset = (([int]$d.DayOfWeek) + 6) % 7   # Monday = 0
    return $d.Date.AddDays(-1 * $offset)
}

$html = New-Object System.Text.StringBuilder
$md = New-Object System.Text.StringBuilder
[void]$html.AppendLine('<!DOCTYPE html><html><head><meta charset="utf-8"><title>Personal bests</title><style>')
[void]$html.AppendLine('body{font-family:Segoe UI,Arial,sans-serif;background:#111;color:#eee;margin:24px;max-width:1100px}')
[void]$html.AppendLine('h1{margin:0 0 4px}h2{margin:28px 0 8px;border-bottom:1px solid #333;padding-bottom:4px}.sub{color:#999}')
[void]$html.AppendLine('.grid{display:flex;flex-wrap:wrap;gap:12px}.card{background:#1c1c1c;border-radius:8px;width:256px;overflow:hidden}')
[void]$html.AppendLine('.card img{width:256px;height:144px;object-fit:cover;display:block;background:#000}.card div{padding:8px}')
[void]$html.AppendLine('.tier{font-weight:700;padding:1px 7px;border-radius:4px;margin-right:6px}.S{background:#f5c518;color:#000}.A{background:#c0c0c0;color:#000}.B{background:#cd7f32;color:#000}.C{background:#444}')
[void]$html.AppendLine('a{color:#8ab4f8}.when{color:#999;font-size:12px}</style></head><body>')
[void]$html.AppendLine('<h1>Personal bests</h1><div class="sub">clip-picker &middot; updated ' + (Get-Date).ToString('yyyy-MM-dd HH:mm', $script:Inv) + ' &middot; ' + $sorted.Count + ' rated clip(s)</div>')
[void]$md.AppendLine('# Personal bests')
[void]$md.AppendLine('')
[void]$md.AppendLine('Updated ' + (Get-Date).ToString('yyyy-MM-dd HH:mm', $script:Inv) + ', ' + $sorted.Count + ' rated clip(s).')

function Add-Section([string]$Title, $Items) {
    [void]$html.AppendLine('<h2>' + (Get-HtmlText $Title) + '</h2><div class="grid">')
    [void]$md.AppendLine('')
    [void]$md.AppendLine('## ' + $Title)
    [void]$md.AppendLine('')
    foreach ($e in @($Items)) {
        $when = ''
        if ($e.ClipTime -ne [datetime]::MinValue) { $when = $e.ClipTime.ToString('yyyy-MM-dd HH:mm', $script:Inv) }
        $img = '<img alt="">'
        if ($e.Thumb) { $img = '<img src="' + (ConvertTo-FileUri $e.Thumb) + '" alt="">' }
        if ($e.Link) { $img = '<a href="' + (ConvertTo-FileUri $e.Link) + '">' + $img + '</a>' }
        [void]$html.AppendLine('<div class="card">' + $img + '<div><span class="tier ' + $e.Tier + '">' + $e.Tier + '</span>' +
            (Get-HtmlText $e.Game) + '<br>' + (Get-HtmlText $e.Note) + '<br><span class="when">' + $when + '</span></div></div>')
        $line = '- **' + $e.Tier + '** ' + $e.Game + ' ' + $when
        if ($e.Note) { $line += ': ' + $e.Note }
        if ($e.Link) { $line += ' (`' + $e.Link + '`)' }
        [void]$md.AppendLine($line)
    }
    [void]$html.AppendLine('</div>')
}

Add-Section 'All-time top 10' ($sorted | Select-Object -First 10)

$cutoff = (Get-WeekStart (Get-Date)).AddDays(-7 * ($Weeks - 1))
$byWeek = $sorted | Where-Object { $_.ClipTime -ge $cutoff } | Group-Object { (Get-WeekStart $_.ClipTime).ToString('yyyy-MM-dd', $script:Inv) } | Sort-Object Name -Descending
foreach ($w in $byWeek) {
    Add-Section ('Week of ' + $w.Name) ($w.Group | Select-Object -First 3)
}

foreach ($g in ($sorted | Group-Object Game | Sort-Object Name)) {
    Add-Section ('Best in ' + $g.Name) ($g.Group | Select-Object -First 5)
}

[void]$html.AppendLine('</body></html>')

$root = Get-OutputRoot
if (-not (Test-Path -LiteralPath $root)) { New-Item -ItemType Directory -Path $root -Force | Out-Null }
$htmlPath = Join-Path $root 'clip-picker personal bests.html'
$mdPath = Join-Path $root 'clip-picker personal bests.md'
$utf8 = New-Object Text.UTF8Encoding $false
[IO.File]::WriteAllText($htmlPath, $html.ToString(), $utf8)
[IO.File]::WriteAllText($mdPath, $md.ToString(), $utf8)
Write-Output ('BOARD: ' + $htmlPath)
Write-Output ('BOARD_MD: ' + $mdPath)
Write-Output ('TOP: ' + (($sorted | Select-Object -First 3 | ForEach-Object { $_.Tier + ' ' + $_.Game + ' ' + $_.Note }) -join ' | '))
