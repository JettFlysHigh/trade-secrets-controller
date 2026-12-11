# Removes the scheduled task and the Start menu and desktop shortcuts. Your settings, state and log stay in the data folder
# (%LOCALAPPDATA%\TradeSecretsController by default) until you delete it. Trade Secrets itself is not touched.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ts-common.ps1"
$c = try { Get-TsConfig } catch { ConvertTo-TsConfig $null }
Unregister-ScheduledTask -TaskPath $c.taskPath -TaskName $c.taskName -Confirm:$false -ErrorAction SilentlyContinue
try {   # remove the task folder if it is now empty (ignored when other tasks live there)
  $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
  $folder = $c.taskPath.TrimEnd('\'); if ($folder) { $svc.GetFolder('\').DeleteFolder($folder.TrimStart('\'), 0) }
} catch { }
foreach ($dir in [Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop')) {
  $lnk = Join-Path $dir 'Trade Secrets Control.lnk'
  if (Test-Path $lnk) {
    $w = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
    if ($w.Arguments -like "*$PSScriptRoot\TradeSecretsControl.ps1*") { Remove-Item $lnk } else { "shortcut left in place (it points elsewhere): $lnk" }
  }
}
if (Get-ScheduledTask -TaskPath $c.taskPath -TaskName $c.taskName -ErrorAction SilentlyContinue) { "WARNING: the task $($c.taskPath)$($c.taskName) could not be removed" } else { "removed. Data kept in $TsRoot" }
