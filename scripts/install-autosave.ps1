<#
.SYNOPSIS
  Adds, checks or removes a Windows scheduled task that runs autosave.ps1, so new
  Highlights are copied out of Temp even when Claude Code isn't open.

.DESCRIPTION
  Only run this when the player has asked for it. It creates a task named
  "clip-picker autosave" for the current user only (no admin needed), running at log-on and
  then every -Every minutes while logged on. The task runs PowerShell with a hidden window,
  but a console can flash briefly on some PCs.

  install-autosave.ps1            add or update the task (every 30 minutes)
  install-autosave.ps1 -Every 15  add or update, every 15 minutes
  install-autosave.ps1 -Status    show whether it is installed and when it last ran
  install-autosave.ps1 -Remove    delete the task
#>
param(
    [ValidateRange(5, 1440)][int]$Every = 30,
    [switch]$Status,
    [switch]$Remove
)

$ErrorActionPreference = 'Stop'
if (-not (($PSVersionTable.PSEdition -eq 'Desktop') -or $IsWindows)) {
    Write-Output 'AUTOSAVE_TASK: Windows only. Auto-save copies NVIDIA app Highlights out of Temp, which only exists on Windows.'
    exit 0
}
$taskName = 'clip-picker autosave'
$existing = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue

if ($Status) {
    if (-not $existing) { Write-Output 'AUTOSAVE_TASK: not installed'; exit 0 }
    $info = Get-ScheduledTaskInfo -TaskName $taskName
    Write-Output ('AUTOSAVE_TASK: installed, state ' + $existing.State)
    Write-Output ('LAST_RUN: ' + $info.LastRunTime + ' (result ' + $info.LastTaskResult + ')')
    Write-Output ('NEXT_RUN: ' + $info.NextRunTime)
    exit 0
}

if ($Remove) {
    if ($existing) {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
        Write-Output 'AUTOSAVE_TASK: removed'
    } else {
        Write-Output 'AUTOSAVE_TASK: was not installed'
    }
    exit 0
}

$script = Join-Path $PSScriptRoot 'autosave.ps1'
if (-not (Test-Path -LiteralPath $script)) {
    Write-Output ('MISSING: ' + $script)
    exit 1
}

$user = $env:USERNAME
if ($env:USERDOMAIN) { $user = $env:USERDOMAIN + '\' + $env:USERNAME }

$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument ('-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $script + '" -Quiet')
$atLogOn = New-ScheduledTaskTrigger -AtLogOn -User $user
$repeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(2) -RepetitionInterval (New-TimeSpan -Minutes $Every)
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
    -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 30)

Register-ScheduledTask -TaskName $taskName -Action $action -Trigger @($atLogOn, $repeat) -Principal $principal `
    -Settings $settings -Description 'Copies new NVIDIA Highlights clips out of Temp (clip-picker). Never deletes.' -Force | Out-Null

Write-Output ('AUTOSAVE_TASK: installed, runs at log-on and every {0} minutes. Remove with install-autosave.ps1 -Remove' -f $Every)
Write-Output ('LOG: ' + (Join-Path (Join-Path $env:LOCALAPPDATA 'clip-picker') 'autosave.log'))
