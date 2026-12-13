# Removes this copy's scheduled task and its Start menu and desktop shortcuts. Trade Secrets itself is not touched.
# Your settings, state and technical log stay in the data folder (%LOCALAPPDATA%\TradeSecretsController by default, or
# next to these scripts in portable mode) so a reinstall picks them up, unless you add -RemoveData.
# If the task now runs another copy (you updated to a newer folder), it is left alone: run Uninstall.cmd in that folder.
#
# Usage (Windows PowerShell 5.1; Uninstall.cmd passes its arguments through):
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\uninstall.ps1 [-RemoveData]
param([switch]$RemoveData)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ts-common.ps1"
$c = try { Get-TsConfig } catch { ConvertTo-TsConfig $null }
if (-not (Test-TsTaskLocation $c.taskPath $c.taskName)) {   # an edited config.json must never point the uninstaller at another task
  "settings name an unexpected task location ($($c.taskPath)$($c.taskName)); using the default"; $c = ConvertTo-TsConfig $null
}
$name = "$($c.taskPath)$($c.taskName)"

# The task, unless it belongs to another copy that still exists.
$keptFor = $null
$t = Get-ScheduledTask -TaskPath $c.taskPath -TaskName $c.taskName -ErrorAction SilentlyContinue
if ($t) {
  $dir = $null
  foreach ($a in @($t.Actions)) { $dir = Get-TsScriptFolder "`"$($a.Execute)`" $($a.Arguments)" 'ts-scheduler.ps1'; if ($dir) { break } }
  if ($dir -and -not (Test-TsSameFolder $dir $PSScriptRoot) -and (Test-Path -LiteralPath (Join-Path $dir 'ts-scheduler.ps1'))) { $keptFor = $dir }
}
if ($keptFor) { "task left in place: $name runs the copy in $keptFor (run Uninstall.cmd there to remove it)" }
elseif ($t -and -not $dir) { "task left in place: $name doesn't run ts-scheduler.ps1, so it isn't this controller's task" }
elseif ($t) {
  Unregister-ScheduledTask -TaskPath $c.taskPath -TaskName $c.taskName -Confirm:$false
  try {   # remove the task folder if it is now empty (ignored when other tasks live there)
    $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
    $folder = $c.taskPath.Trim('\'); if ($folder) { $svc.GetFolder('\').DeleteFolder($folder, 0) }
  } catch { }
  if (Get-ScheduledTask -TaskPath $c.taskPath -TaskName $c.taskName -ErrorAction SilentlyContinue) { "WARNING: the task $name could not be removed" } else { "task removed: $name" }
} else { "no task to remove ($name isn't registered)" }

# Shortcuts that open this copy (whatever their name); shortcuts to other copies are left alone.
foreach ($l in @(Find-TsShortcuts)) {
  if (Test-TsSameFolder $l.Folder $PSScriptRoot) { Remove-Item -LiteralPath $l.Path; "shortcut removed: $($l.Path)" }
  else { "shortcut left in place (it opens the copy in $($l.Folder)): $($l.Path)" }
}

# The notification link, if it opens this copy.
$lk = Get-TsLinkKey
if ($lk -and (Test-Path -LiteralPath "$lk\shell\open\command")) {
  $cmd = "$((Get-Item -LiteralPath "$lk\shell\open\command").GetValue(''))"
  $dir = Get-TsScriptFolder $cmd 'TradeSecretsControl.ps1'
  if ($dir -and (Test-TsSameFolder $dir $PSScriptRoot)) { Remove-Item -LiteralPath $lk -Recurse -Force; 'notification link removed' }
}

if (-not $RemoveData) { "Settings, Activity history and technical log kept in $TsRoot"; return }
if ($keptFor -and -not (Test-TsSameFolder $TsRoot $PSScriptRoot)) {
  "Data NOT removed: the copy in $keptFor still uses $TsRoot. Uninstall that copy with -RemoveData instead."; return
}
# Only the controller's own files; the folder itself goes only if nothing else is left in it (and never the scripts).
$log = Get-TsLogFile
foreach ($f in @('config.json', 'state.json', 'controller.log', 'controller.log.old', 'last-error.txt', 'last-action.txt', 'update.json', 'open-settings.txt' | ForEach-Object { Join-Path $TsRoot $_ })) {
  if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force; "removed $f" }
}
# A custom log (settings: logFile) is removed only when it is inside the data folder; elsewhere it is left for you.
if ($log -and (Test-Path -LiteralPath $log)) {
  if ((Test-TsSameFolder (Split-Path $log) $TsRoot)) { Remove-Item -LiteralPath $log -Force; "removed $log" } else { "custom technical log kept: $log" }
}
$ud = Join-Path $TsRoot 'updates'; if (Test-Path -LiteralPath $ud) { Remove-Item -LiteralPath $ud -Recurse -Force; "removed $ud" }
Get-ChildItem -LiteralPath $TsRoot -Filter '*.json.*.tmp' -File -ErrorAction SilentlyContinue | Remove-Item -Force
if (-not (Test-TsSameFolder $TsRoot $PSScriptRoot) -and -not (Get-ChildItem -LiteralPath $TsRoot -Force -ErrorAction SilentlyContinue)) {
  Remove-Item -LiteralPath $TsRoot -Force; "removed the empty data folder $TsRoot"
}
