# Fixture for rendering the control window with simulated data (documentation screenshots and UI tests).
# Dot-sourced by TradeSecretsControl.ps1 -Fixture. It replaces every bot-facing function, so no real Trade Secrets
# process, status endpoint or scheduled task is read. Scenario values come from $env:TSC_FIXTURE (a JSON file).
$fx = Get-Content $env:TSC_FIXTURE -Raw | ConvertFrom-Json
$script:FxNow = [datetime]$fx.now
$script:FxUpdate = $fx.update   # optional simulated Settings > Updates state (phase, received/total, error, folder)
function Get-TsNowET { $script:FxNow }
function ConvertTo-TsLocal([datetime]$et) { $et }   # render as if the PC were on Eastern Time (no local time zone in screenshots)
function Get-TsBotProcesses { @(if ($fx.running) { [pscustomobject]@{ Id = 4242; Path = 'C:\Apps\Trade Secrets.exe'; HasWindow = $true; Handle = [IntPtr]1 } }) }
function Get-TsStatus {
  if (-not $fx.running) { return $null }
  if ($fx.status -eq 'unavailable') { return [pscustomobject]@{ Valid = $false; Reason = 'unavailable'; Started = $null; Action = $null; Idle = $false } }
  [pscustomobject]@{ Valid = $true; Reason = $null; Started = [bool]$fx.started; Action = "$($fx.action)"; Idle = ($fx.action -eq $TsIdleAction) }
}
function Get-TsRenderer { if ($fx.running -and $fx.rendererMB) { [pscustomobject]@{ Id = 4300; PrivateMB = [int]$fx.rendererMB; WorkingSetMB = [int]$fx.rendererMB - 40; Count = 1 } } }
function Get-TsTaskInfo($c) { [pscustomobject]@{ Installed = $true; State = 'Ready'; LastRun = $FxNow.AddMinutes(-2); LastResult = 0; NextRun = $FxNow.AddMinutes(3); Trigger = 'every 5 min from 00:00' } }
