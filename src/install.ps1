# Installs (or updates) the Trade Secrets Controller for the current Windows user. No administrator rights needed.
#   - scheduled task "\TradeSecretsController\Trade Secrets scheduler": every 5 minutes on the :00/:05 grid, only while
#     you are logged on (the bot is a desktop app), one instance at a time
#   - desktop shortcut "Trade Secrets Control"
# Re-running it updates the task in place (never a duplicate) and keeps your existing settings.
# A fresh install starts with automatic scheduling OFF; turn it on in the control window.
#
# Usage (Windows PowerShell 5.1):
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 [-ExePath "C:\...\Trade Secrets.exe"] [-NoShortcut] [-PlanOnly]
#   -PlanOnly prints what would be registered without changing anything.
param([string]$ExePath, [switch]$NoShortcut, [switch]$PlanOnly)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ts-common.ps1"

$def = New-TsTaskDefinition $PSScriptRoot
if ($PlanOnly) { $def; return }

# Settings: keep what exists, fill in defaults, validate.
$c = Get-TsConfig
if ($ExePath) { if (-not (Test-Path -LiteralPath $ExePath)) { throw "Not found: $ExePath" }; $c.exePath = $ExePath }
if (-not $c.exePath) {   # not given: look in the usual places for the official download or a renamed copy
  $names = 'trade-secrets-windows-x64.exe', 'Trade Secrets.exe'
  $dirs = @([Environment]::GetFolderPath('Desktop'), (Join-Path $env:USERPROFILE 'Downloads'), (Join-Path $env:LOCALAPPDATA 'Programs'),
    $env:ProgramFiles, [Environment]::GetFolderPath('MyDocuments')) | Where-Object { $_ -and (Test-Path $_) }
  $found = @(foreach ($d in $dirs) { Get-ChildItem -LiteralPath $d -Recurse -Depth 2 -File -Include $names -ErrorAction SilentlyContinue })
  if ($found.Count -eq 1) { $c.exePath = $found[0].FullName; "found the bot: $($c.exePath)" }
  elseif ($found.Count -gt 1) { "found several copies of the bot; re-run with -ExePath to choose one:"; $found.FullName }
}
if (-not $c.exePath) { $p = Get-TsBotProcesses | Where-Object Path | Select-Object -First 1; if ($p) { $c.exePath = $p.Path } }
$problems = @(Test-TsConfig $c); if ($problems) { throw "Settings in $TsConfigFile are invalid: $($problems -join '; ')" }
$l = Enter-TsLock 'files' 5000; try { Write-TsJson $TsConfigFile $c } finally { Exit-TsLock $l }
"settings: $TsConfigFile (exePath $(if ($c.exePath) { 'set' } else { 'NOT SET - start Trade Secrets once, or re-run with -ExePath' }))"

$others = @(Get-ScheduledTask -TaskName $c.taskName -ErrorAction SilentlyContinue | Where-Object TaskPath -ne $c.taskPath)
if ($others) { "WARNING: another task with the same name exists at $($others.TaskPath -join ', '); remove it so only one scheduler runs." }
Register-ScheduledTask -TaskPath $c.taskPath -TaskName $c.taskName -Action $def.Action -Trigger $def.Trigger -Settings $def.Settings -Principal $def.Principal -Force | Out-Null
"task: $($c.taskPath)$($c.taskName) (every 5 min from $($def.Trigger.StartBoundary))"

if (-not $NoShortcut) {   # Start menu (All apps) and desktop
  foreach ($dir in [Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop')) {
    $lnk = Join-Path $dir 'Trade Secrets Control.lnk'
    $w = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
    if ((Test-Path $lnk) -and $w.Arguments -notlike "*$PSScriptRoot\TradeSecretsControl.ps1*") { "shortcut left unchanged (an existing one points elsewhere): $lnk"; continue }
    $w.TargetPath = $def.Shortcut.Target; $w.Arguments = $def.Shortcut.Arguments; $w.WorkingDirectory = $PSScriptRoot
    $ico = Join-Path $PSScriptRoot 'app.ico'; if (Test-Path $ico) { $w.IconLocation = "$ico,0" }
    $w.Description = 'Trade Secrets Controller'; $w.Save()
    try { . (Join-Path $PSScriptRoot 'app-id.ps1'); Set-ShortcutAppId $lnk 'TradeSecretsController.Control' } catch { "  (couldn't set the taskbar ID: $($_.Exception.Message))" }
    "shortcut: $lnk"
  }
}
'Done. Open "Trade Secrets Control" and turn on automatic scheduling.'
