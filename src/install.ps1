# Installs, updates or repairs the Trade Secrets Controller for the current Windows user. No administrator rights needed.
#   - scheduled task "\TradeSecretsController\Trade Secrets scheduler": every 5 minutes on the :00/:05 grid, only while
#     you are signed in (the bot is a desktop app), one instance at a time
#   - "Trade Secrets Control" shortcuts in the Start menu (All apps) and on the desktop
# Running it again is safe: the task and the shortcuts are updated in place (never duplicated) and your settings and
# technical log are kept. Running it from a newer copy in another folder is an update: the task and the shortcuts move
# to the new copy, and settings kept next to the old copy's scripts are copied over (the old copy is not changed).
# A fresh install starts with automatic scheduling OFF; turn it on in the control window.
#
# Usage (Windows PowerShell 5.1; Setup.cmd passes its arguments through):
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 [-ExePath "C:\...\Trade Secrets.exe"] [-NoShortcut]
#   -PlanOnly          show what would be done, without changing anything
#   -Status            show what is installed (versions, folders, task state and last result, shortcuts) and exit
#   -ReplaceExisting   remove other Trade Secrets scheduler tasks (another copy, another task name) after registering
param([string]$ExePath, [switch]$NoShortcut, [switch]$PlanOnly, [switch]$Status, [switch]$ReplaceExisting)
$ErrorActionPreference = 'Stop'

# ---- 1. is this copy complete? (checked before anything is read or registered) ----
$manifest = Join-Path $PSScriptRoot 'MANIFEST.txt'
$missing = if (Test-Path -LiteralPath $manifest) {
  @(Get-Content -LiteralPath $manifest | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') } |
    Where-Object { -not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $_)) })
} else { @('MANIFEST.txt') }
if ($missing) { throw "This folder is incomplete (missing: $($missing -join ', ')). Extract the whole release ZIP again and run Setup.cmd from the extracted folder." }
$version = ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'VERSION'))).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "The VERSION file in $PSScriptRoot is damaged ('$version'). Extract the whole release ZIP again." }
. "$PSScriptRoot\ts-common.ps1"

$tasks = @(Find-TsSchedulerTasks)
$links = @(Find-TsShortcuts)
$here = { param($dir) Test-TsSameFolder $dir $PSScriptRoot }

# ---- -Status: what is installed ----
if ($Status) {
  $c = $null; $cfgErr = $null; try { $c = Get-TsConfig } catch { $cfgErr = $_.Exception.Message }
  $when = { param($t) if (-not $t -or ([datetime]$t).Year -lt 2000) { 'never' } else { ([datetime]$t).ToString('yyyy-MM-dd HH:mm') } }
  'Trade Secrets Controller - status'
  "This copy          $PSScriptRoot (version $version)"
  "Data folder        $TsRoot$(if (& $here $TsRoot) { ' (portable: next to the scripts)' })"
  foreach ($f in 'config.json', 'state.json') { '  {0,-16} {1}' -f $f, $(if (Test-Path -LiteralPath (Join-Path $TsRoot $f)) { 'present' } else { 'not created yet' }) }
  $log = Get-TsLogFile; '  {0,-16} {1}' -f 'technical log', $(if (Test-Path -LiteralPath $log) { $log } else { "not created yet ($log)" })
  if ($cfgErr) { "Settings           ERROR: $cfgErr" }
  elseif (Test-Path -LiteralPath $TsConfigFile) {
    $sched = if (-not $c.enabled) { 'off' } elseif ($c.pausedUntil -and (Get-TsNowET) -lt [datetime]$c.pausedUntil) { "paused until $($c.pausedUntil) ET" } else { 'on' }
    "Automatic schedule $sched"
    "Task in settings   $($c.taskPath)$($c.taskName)"
  }
  if (-not $tasks) { 'Scheduler task     none found (run Setup.cmd to install)' }
  foreach ($t in $tasks) {
    $i = Get-ScheduledTaskInfo -TaskPath $t.TaskPath -TaskName $t.TaskName -ErrorAction SilentlyContinue
    "Scheduler task     $($t.TaskPath)$($t.TaskName): $($t.State); last run $(& $when $i.LastRunTime) (result 0x$('{0:X}' -f [int64]$i.LastTaskResult)); next run $(& $when $i.NextRunTime)"
    "                   runs the copy in $($t.Folder)$(if (& $here $t.Folder) { ' (this copy)' }), version $(Get-TsFolderVersion $t.Folder)"
  }
  if ($tasks.Count -gt 1) { 'WARNING: more than one scheduler task. Keep one: run Setup.cmd -ReplaceExisting from the copy you want to keep.' }
  if (-not $links) { 'Shortcuts          none' }
  foreach ($l in $links) { "Shortcut           $($l.Path) -> $($l.Folder)$(if (& $here $l.Folder) { ' (this copy)' })" }
  return
}

# ---- 2. settings: keep what exists, or carry them over from the copy being replaced ----
$migrateFrom = $null
if (-not (Test-Path -LiteralPath $TsConfigFile)) {
  # A copy that kept its settings next to its own scripts ("portable") and is run by a scheduler task.
  $sources = @($tasks | Where-Object { -not (& $here $_.Folder) -and (Test-Path -LiteralPath (Join-Path $_.Folder 'config.json')) } |
    ForEach-Object { $_.Folder.TrimEnd('\') } | Sort-Object -Unique)
  if ($sources.Count -eq 1) { $migrateFrom = $sources[0] }
  elseif ($sources.Count -gt 1) { "Found settings in more than one older copy ($($sources -join '; ')); not copying any. Copy config.json and state.json from the one you want into $TsRoot, then run Setup again." }
}
$c = if ($migrateFrom) { ConvertTo-TsConfig (Read-TsJson (Join-Path $migrateFrom 'config.json')) } else { Get-TsConfig }
if ($ExePath) { if (-not (Test-Path -LiteralPath $ExePath)) { throw "Not found: $ExePath" }; $c.exePath = $ExePath }

$def = New-TsTaskDefinition $PSScriptRoot
$target = @($tasks | Where-Object { $_.TaskPath -eq $c.taskPath -and $_.TaskName -eq $c.taskName })
# Never overwrite a task at that location that isn't one of ours (settings can name any folder and name).
if (-not $target -and (Get-ScheduledTask -TaskPath $c.taskPath -TaskName $c.taskName -ErrorAction SilentlyContinue)) {
  throw "A scheduled task $($c.taskPath)$($c.taskName) already exists and doesn't run this controller. Choose another taskPath/taskName in $TsConfigFile, or remove that task yourself."
}
# The task runs the scripts in this folder every 5 minutes as you: warn if other accounts could change them.
$weak = @(try { (Get-Acl -LiteralPath $PSScriptRoot).Access | Where-Object {
    $_.AccessControlType -eq 'Allow' -and ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]'Write, Modify, FullControl, CreateFiles, AppendData') -and
    "$($_.IdentityReference)" -notmatch '\\(SYSTEM|Administrators|TrustedInstaller|CREATOR OWNER)$' -and "$($_.IdentityReference)" -ne [Security.Principal.WindowsIdentity]::GetCurrent().Name } |
    ForEach-Object { "$($_.IdentityReference)" } | Sort-Object -Unique } catch { })
if ($weak) { "WARNING: other accounts can change the scripts in $PSScriptRoot ($($weak -join ', ')). Prefer a folder only you can write to, such as $env:LOCALAPPDATA\Programs\TradeSecretsController-$version." }
$others = @($tasks | Where-Object { -not ($_.TaskPath -eq $c.taskPath -and $_.TaskName -eq $c.taskName) })
$othersText = ($others | ForEach-Object { "$($_.TaskPath)$($_.TaskName) (runs $($_.Folder))" }) -join '; '

# Shortcuts: update ours (whatever folder they point to) in place; create one only where none exists.
$lnkPlan = @()
if (-not $NoShortcut) {
  foreach ($dir in Get-TsShortcutDirs) {
    $mine = @($links | Where-Object { Test-TsSameFolder $_.Dir $dir })
    if ($mine) { foreach ($l in $mine) { $lnkPlan += [pscustomobject]@{ Path = $l.Path; Do = 'update'; From = $l.Folder } } }
    else {
      $std = Join-Path $dir 'Trade Secrets Control.lnk'
      $lnkPlan += [pscustomobject]@{ Path = $std; Do = $(if (Test-Path -LiteralPath $std) { 'skip' } else { 'create' }); From = $null }
    }
  }
}

# ---- find the bot (also shown in the plan) ----
if (-not $c.exePath) {   # not given: look in the usual places for the official download or a renamed copy
  $names = 'trade-secrets-windows-x64.exe', 'Trade Secrets.exe'
  $dirs = @([Environment]::GetFolderPath('Desktop'), (Join-Path $env:USERPROFILE 'Downloads'), (Join-Path $env:LOCALAPPDATA 'Programs'),
    $env:ProgramFiles, [Environment]::GetFolderPath('MyDocuments')) | Where-Object { $_ -and (Test-Path $_) }
  $found = @(foreach ($d in $dirs) { Get-ChildItem -LiteralPath $d -Recurse -Depth 2 -File -Include $names -ErrorAction SilentlyContinue })
  if ($found.Count -eq 1) { $c.exePath = $found[0].FullName; "found the bot: $($c.exePath)" }
  elseif ($found.Count -gt 1) { "found several copies of the bot; re-run with -ExePath to choose one:"; $found.FullName }
}
if (-not $c.exePath) { $p = Get-TsBotProcesses | Where-Object Path | Select-Object -First 1; if ($p) { $c.exePath = $p.Path } }
if ($PlanOnly) {
  "Plan for the copy in $PSScriptRoot (version $version). Nothing is changed."
  if ($migrateFrom) { "- copy settings, state and technical log from $migrateFrom to $TsRoot (the old copy is not changed)" }
  "- settings: $TsConfigFile$(if (Test-Path -LiteralPath $TsConfigFile) { ' (kept)' } elseif (-not $migrateFrom) { ' (new, automatic scheduling off)' })"
  if ($target -and (& $here $target[0].Folder)) { "- re-register task $($c.taskPath)$($c.taskName) (already runs this copy)" }
  elseif ($target) { "- update task $($c.taskPath)$($c.taskName) (now runs $($target[0].Folder)) to run this copy" } else { "- register task $($c.taskPath)$($c.taskName) to run this copy" }
  if ($others) {
    if ($ReplaceExisting) { "- remove other scheduler task(s): $othersText" }
    else { "- STOP: another scheduler task exists: $othersText. Setup would refuse; uninstall that copy first, or use -ReplaceExisting." }
  }
  foreach ($l in $lnkPlan) {
    switch ($l.Do) { 'update' { "- update shortcut $($l.Path) (now opens $($l.From))" } 'create' { "- create shortcut $($l.Path)" } default { "- leave $($l.Path) alone (it points to something else)" } }
  }
  "- bot: $(if ($c.exePath) { $c.exePath } else { 'NOT FOUND: re-run with -ExePath <path to the bot .exe>' })"
  ''; 'Task definition:'
  "  runs:     $($def.Action.Execute) $($def.Action.Arguments)"
  "  schedule: every $(([Xml.XmlConvert]::ToTimeSpan($def.Trigger.Repetition.Interval)).TotalMinutes) min while you're signed in"
  "  account:  $($def.Principal.UserId), $($def.Principal.LogonType), $($def.Principal.RunLevel)"
  return
}

if ($others -and -not $ReplaceExisting) {
  throw "Another Trade Secrets scheduler task exists: $othersText. Two schedulers would both control the bot. Run Uninstall.cmd in that copy's folder first, or run Setup.cmd -ReplaceExisting to replace it with this copy."
}

# ---- 3. write settings (and copy state and log when carrying over) ----
$problems = @(Test-TsConfig $c); if ($problems) { throw "Settings in $(if ($migrateFrom) { Join-Path $migrateFrom 'config.json' } else { $TsConfigFile }) are invalid: $($problems -join '; ')" }
$l = Enter-TsLock 'files' 5000
try {
  if ($migrateFrom) {
    foreach ($f in 'state.json', 'controller.log') {
      $src = Join-Path $migrateFrom $f; $dst = Join-Path $TsRoot $f
      if ((Test-Path -LiteralPath $src) -and -not (Test-Path -LiteralPath $dst)) { Copy-Item -LiteralPath $src -Destination $dst }
    }
  }
  Write-TsJson $TsConfigFile $c
} finally { Exit-TsLock $l }
if ($migrateFrom) { "settings, state and technical log copied from $migrateFrom" }
"settings: $TsConfigFile (exePath $(if ($c.exePath) { 'set' } else { 'NOT SET - start Trade Secrets once, or re-run with -ExePath' }))"

# ---- 4. scheduled task (one, updated in place) ----
Register-ScheduledTask -TaskPath $c.taskPath -TaskName $c.taskName -Action $def.Action -Trigger $def.Trigger -Settings $def.Settings -Principal $def.Principal -Force | Out-Null
"task: $($c.taskPath)$($c.taskName) (every 5 min from $($def.Trigger.StartBoundary))$(if ($target -and -not (& $here $target[0].Folder)) { "; moved from $($target[0].Folder)" })"
foreach ($o in $others) {
  Unregister-ScheduledTask -TaskPath $o.TaskPath -TaskName $o.TaskName -Confirm:$false
  try { $svc = New-Object -ComObject Schedule.Service; $svc.Connect(); $fld = $o.TaskPath.Trim('\'); if ($fld) { $svc.GetFolder('\').DeleteFolder($fld, 0) } } catch { }   # only when empty
  "removed the other scheduler task $($o.TaskPath)$($o.TaskName)"
}

# ---- 5. shortcuts ----
foreach ($s in $lnkPlan) {
  if ($s.Do -eq 'skip') { "shortcut left unchanged (an existing one points elsewhere): $($s.Path)"; continue }
  $w = (New-Object -ComObject WScript.Shell).CreateShortcut($s.Path)
  $w.TargetPath = $def.Shortcut.Target; $w.Arguments = $def.Shortcut.Arguments; $w.WorkingDirectory = $PSScriptRoot
  $ico = Join-Path $PSScriptRoot 'app.ico'; if (Test-Path $ico) { $w.IconLocation = "$ico,0" }
  $w.Description = 'Trade Secrets Controller'; $w.Save()
  try { . (Join-Path $PSScriptRoot 'app-id.ps1'); Set-ShortcutAppId $s.Path 'TradeSecretsController.Control' } catch { "  (couldn't set the taskbar ID: $($_.Exception.Message))" }
  "shortcut: $($s.Path)"
}

# ---- 6. the "tradesecretscontrol:" link: clicking an update notification opens Settings > Updates ----
# Per-user (HKCU\Software\Classes), no administrator rights. It only opens the control window; it takes no input.
$lk = Get-TsLinkKey
if ($lk) {
  try {
    New-Item -Path "$lk\shell\open\command" -Force | Out-Null
    Set-Item -LiteralPath $lk -Value 'URL:Trade Secrets Control'; New-ItemProperty -LiteralPath $lk -Name 'URL Protocol' -Value '' -Force | Out-Null
    Set-Item -LiteralPath "$lk\shell\open\command" -Value "`"$($def.Shortcut.Target)`" $($def.Shortcut.Arguments) -Open Updates"
    "notification link: tradesecretscontrol: (opens Settings > Updates)"
  } catch { "  (couldn't register the notification link: $($_.Exception.Message))" }
}
if ($c.enabled) { "Done (version $version). Automatic scheduling is on." }
else { "Done (version $version). Open `"Trade Secrets Control`" and turn on automatic scheduling." }
