# Trade Secrets Controller - scheduler entry point.
#
#   ts-scheduler.ps1                 one scheduler decision (run every 5 minutes by the scheduled task)
#   ts-scheduler.ps1 -DryRun         print what the next decision would be; reads only, never acts or writes anything
#   ts-scheduler.ps1 -Action Start   manual Start from the control window
#   ts-scheduler.ps1 -Action Stop    manual Stop (only when the bot reports idle); exit code 2 = busy, needs confirmation
#   ts-scheduler.ps1 -Action StopForce   manual Stop while busy, after the user confirmed it
#
# Scheduler ticks and manual actions share one operation lock, so they can never act on the bot at the same time.
# Exit codes: 0 done, 1 failed, 2 busy (confirm to force), 3 another operation is in progress.
param([switch]$DryRun, [ValidateSet('Tick', 'Start', 'Stop', 'StopForce')][string]$Action = 'Tick')
. "$PSScriptRoot\ts-common.ps1"

if ($DryRun) {
  if ($Action -ne 'Tick') { 'DryRun only applies to scheduler ticks'; exit 1 }
  Invoke-TsTick -DryRun
  exit 0
}

if ($Action -eq 'Tick') {
  $lock = Enter-TsLock 'operation'
  if (-not $lock) { exit 0 }   # a manual action or a previous tick is still running; the next tick will catch up
  try { [void](Invoke-TsTick) }
  catch {
    Write-TsLog "ERROR $($_.Exception.Message)"
    try { Send-TsToast 'Trade Secrets scheduler error' $_.Exception.Message } catch { }
    exit 1
  } finally { Exit-TsLock $lock }
  exit 0
}

$lock = Enter-TsLock 'operation' 90000   # wait for a running tick (up to 90 s)
if (-not $lock) { 'Another operation is in progress. Try again in a minute.'; exit 3 }
try {
  $r = Invoke-TsManual $Action
  $r.Message
  exit $(switch ($r.Code) { 'ok' { 0 } 'busy' { 2 } default { 1 } })
} catch {
  Write-TsLog "ERROR manual $Action`: $($_.Exception.Message)"; $_.Exception.Message; exit 1
} finally { Exit-TsLock $lock }
