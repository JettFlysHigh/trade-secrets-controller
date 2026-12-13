# Trade Secrets Controller - shared library (dot-sourced by ts-scheduler.ps1, TradeSecretsControl.ps1 and the tests).
#
# How it talks to Trade Secrets (nothing else):
#   - the app's own window: UI Automation presses the buttons named "Start", "Stop" and "Close window";
#   - its local status endpoint http://127.0.0.1:5671/api/status, fields `started` and `current_action` only.
#     Other fields (the app's log messages) can contain account details and are never read, stored or logged;
#   - the timestamps (never the contents) of files in its crash-log folder;
#   - standard Windows process information (process tree, private memory).
# It never changes the app's files, settings or strategies.
#
# Safety rules enforced here:
#   - Nothing is stopped, closed or restarted automatically unless a valid status from the bot's own process
#     positively confirms it is safe (started=false, or the idle action read twice in a row).
#   - Every real side effect goes through a small set of functions that refuse to run when TSC_TEST_MODE=1,
#     so tests can only ever touch mocks.
#   - One operation lock (per data folder) serialises scheduler ticks and manual actions; config and state
#     files are written atomically under a file lock.
$ErrorActionPreference = 'Stop'
# The one version source is the VERSION file next to these scripts (semantic versioning; see docs/RELEASING.md).
$script:TsVersion = try { ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'VERSION'))).Trim() } catch { 'unknown' }

# ---------- data folder ----------
# 1. TSC_DATA_DIR (tests, custom setups)  2. "portable" mode: a config.json next to these scripts
# 3. %LOCALAPPDATA%\TradeSecretsController
$script:TsRoot = if ($env:TSC_DATA_DIR) { $env:TSC_DATA_DIR }
  elseif (Test-Path (Join-Path $PSScriptRoot 'config.json')) { $PSScriptRoot }
  else { Join-Path $env:LOCALAPPDATA 'TradeSecretsController' }
if (-not (Test-Path $TsRoot)) { New-Item -ItemType Directory -Path $TsRoot | Out-Null }
$script:TsConfigFile = Join-Path $TsRoot 'config.json'
$script:TsStateFile = Join-Path $TsRoot 'state.json'
$script:TsStatusUrl = 'http://127.0.0.1:5671/api/status'
$script:TsStatusPort = 5671
$script:TsIdleAction = 'Waiting for Monitor Alerts'
$script:TsTestMode = $env:TSC_TEST_MODE -eq '1'
$script:TsLockPrefix = 'Local\TradeSecretsController-' + ([BitConverter]::ToString(
  [Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($TsRoot.ToLowerInvariant().TrimEnd('\')))) -replace '-', '').Substring(0, 12)

function Assert-TsLive([string]$what) {
  if ($TsTestMode) { throw "blocked in test mode: $what (mock this function)" }
}

# ---------- locks and files ----------
function Enter-TsLock([string]$Name, [int]$WaitMs = 0) {
  # Named mutex, scoped to the data folder. Returns the mutex, or $null if someone else holds it.
  $m = New-Object System.Threading.Mutex($false, "$TsLockPrefix-$Name")
  try { if ($m.WaitOne($WaitMs)) { return $m } } catch [System.Threading.AbandonedMutexException] { return $m }
  $m.Dispose(); $null
}
function Exit-TsLock($m) { if ($m) { try { $m.ReleaseMutex() } catch { }; $m.Dispose() } }

function Read-TsJson([string]$Path) {
  # A file that can't be opened (antivirus, backup) is retried for a few seconds and then reported as an I/O error;
  # only a file that opens but doesn't parse is reported as "unreadable JSON" (callers may then start fresh).
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  for ($i = 1; ; $i++) {
    try { $t = [IO.File]::ReadAllText($Path); break }
    catch { if ($i -ge 15) { throw "can't open ${Path}: $($_.Exception.Message)" }; Start-Sleep -Milliseconds 200 }
  }
  if (-not $t.Trim()) { return $null }
  try { $t | ConvertFrom-Json } catch { throw "unreadable JSON in ${Path}: $($_.Exception.Message)" }
}
function Write-TsJson([string]$Path, $Object) {
  # Write to a temp file, then swap it in, so readers never see a half-written file.
  $tmp = "$Path.$PID.tmp"
  [IO.File]::WriteAllText($tmp, ($Object | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
  for ($i = 1; ; $i++) {
    try {
      if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($tmp, $Path, [NullString]::Value) } else { [IO.File]::Move($tmp, $Path) }
      return
    } catch { if ($i -ge 10) { Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue; throw }; Start-Sleep -Milliseconds 100 }
  }
}

# ---------- config ----------
$script:TsConfigDefaults = [ordered]@{
  enabled                    = $false     # automatic scheduling on/off
  pausedUntil                = $null      # ET time 'yyyy-MM-ddTHH:mm:ss'; automation does nothing until then
  overrideDate               = $null      # ET date 'yyyy-MM-dd': you stopped the bot that day; it stays off until the next day
  exePath                    = $null      # full path of Trade Secrets.exe; detected from the running app if empty
  launchAtET                 = '09:10'    # automatic launch + Start (the scheduler runs every 5 minutes on the :00/:05 grid)
  lastLaunchAtET             = '15:30'    # no automatic (re)launch after this (30 min before an early close at the latest)
  closeAfterMinutes          = 10         # stop and close this long after the session ends (16:10 / 13:10 ET), only when idle
  closeGiveUpAtET            = '17:00'    # stop waiting for idle after this and notify (earlier by the same amount on early-close days)
  maxLaunchesPerDay          = 3          # app launches per day (crash recovery included)
  maxStartAttemptsPerDay     = 3          # automatic start attempts per day (09:10, 09:15, 09:20 by default)
  memoryRestartDuringSession = $false     # restart during market hours when the renderer is too large (off: the daily close limits the buildup)
  memoryRestartLimitMB       = 4000
  updateNotifications        = $true      # check GitHub for a newer version once a day and notify (never installs anything)
  extraHolidays              = @()        # 'yyyy-MM-dd' NYSE closures the built-in rules miss
  extraEarlyCloses           = @()        # 'yyyy-MM-dd' 13:00 ET closes the built-in rules miss
  taskPath                   = '\TradeSecretsController\'
  taskName                   = 'Trade Secrets scheduler'
  logFile                    = $null      # default: controller.log in the data folder
}
function ConvertTo-TsConfig($j) {
  $d = [ordered]@{}; foreach ($k in $TsConfigDefaults.Keys) { $d[$k] = $TsConfigDefaults[$k] }
  if ($j) {
    foreach ($p in $j.psobject.Properties) { $d[$p.Name] = $p.Value }
    if ($null -ne $j.renderLimitMB -and $null -eq $j.memoryRestartLimitMB) { $d.memoryRestartLimitMB = $j.renderLimitMB }   # name used by the private scripts before 1.0.0
    $d.Remove('renderLimitMB')
  }
  $d.extraHolidays = @($d.extraHolidays | Where-Object { $_ }); $d.extraEarlyCloses = @($d.extraEarlyCloses | Where-Object { $_ })
  [pscustomobject]$d
}
function Test-TsConfig($c) {
  # Returns a list of problems (empty = valid).
  $p = @()
  # Messages name the setting as the control window shows it, with the config.json key in brackets.
  $name = @{ launchAtET = 'Automatic start time'; lastLaunchAtET = 'Latest start time'; closeGiveUpAtET = 'Shutdown deadline'
    closeAfterMinutes = 'Shutdown delay'; maxLaunchesPerDay = 'Daily launch limit'; maxStartAttemptsPerDay = 'Daily start attempt limit'
    memoryRestartLimitMB = 'Memory restart limit'; enabled = 'Automatic scheduling'; memoryRestartDuringSession = 'Automatic memory restart'; updateNotifications = 'Update notifications' }
  $n = { param($k) "$($name[$k]) [$k]" }
  foreach ($k in 'launchAtET', 'lastLaunchAtET', 'closeGiveUpAtET') { if ("$($c.$k)" -notmatch '^([01]\d|2[0-3]):[0-5]\d$') { $p += "$(& $n $k) must be a 24-hour time like 09:10" } }
  foreach ($k in 'closeAfterMinutes', 'maxLaunchesPerDay', 'maxStartAttemptsPerDay', 'memoryRestartLimitMB') {
    $v = 0; if (-not [int]::TryParse("$($c.$k)", [ref]$v) -or $v -lt 0) { $p += "$(& $n $k) must be a whole number" }
  }
  if ($p.Count -eq 0) {
    if ([int]$c.maxLaunchesPerDay -gt 10 -or [int]$c.maxStartAttemptsPerDay -gt 10) { $p += 'The daily launch and start attempt limits must be 10 or less' }
    if ([int]$c.closeAfterMinutes -gt 180) { $p += "$(& $n 'closeAfterMinutes') must be 180 minutes or less" }
    if ($c.launchAtET -ge $c.lastLaunchAtET) { $p += 'The start time must be before the latest start time' }
    $cut = ConvertTo-TsTime ([datetime]::Today) $c.closeGiveUpAtET
    if ($cut -le [datetime]::Today.AddHours(16).AddMinutes([int]$c.closeAfterMinutes + 30)) { $p += 'The shutdown deadline must be more than 30 minutes after 4:00 PM plus the shutdown delay. Choose a later deadline or a shorter delay' }
  }
  if ($c.pausedUntil) { $t = [datetime]::MinValue; if (-not [datetime]::TryParse("$($c.pausedUntil)", [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$t)) { $p += "pausedUntil '$($c.pausedUntil)' isn't a date and time" } }
  if ($c.overrideDate -and "$($c.overrideDate)" -notmatch '^\d{4}-\d{2}-\d{2}$') { $p += "overrideDate '$($c.overrideDate)' isn't a yyyy-MM-dd date" }
  foreach ($k in 'enabled', 'memoryRestartDuringSession', 'updateNotifications') { if ($c.$k -isnot [bool]) { $p += "$(& $n $k) must be true or false" } }
  foreach ($d in @($c.extraHolidays) + @($c.extraEarlyCloses)) { if ("$d" -notmatch '^\d{4}-\d{2}-\d{2}$') { $p += "'$d' isn't a yyyy-MM-dd date" } }
  # The task location must be the controller's own one-level folder (never \ or a Windows folder such as \Microsoft\...).
  if (-not (Test-TsTaskLocation $c.taskPath $c.taskName)) { $p += "taskPath/taskName must be a single folder like \TradeSecretsController\ and a plain name (letters, digits, spaces, . _ - ( ))" }
  if ($c.logFile -and -not (Test-TsLogPath $c.logFile)) { $p += "logFile must be a full local path ending in .log" }
  $p
}
function Test-TsTaskLocation($Path, $Name) {
  "$Path" -match '^\\[A-Za-z0-9 _.()-]{1,64}\\$' -and "$Path" -notmatch '^\\Microsoft\\$' -and "$Path" -notmatch '\.\.' -and
  "$Name" -match '^[A-Za-z0-9 _.()-]{1,100}$' -and "$Name" -notmatch '^\.+$'
}
function Test-TsLogPath($Path) {
  # A full local path (drive letter, no UNC, no device or alternate-stream syntax) ending in .log.
  "$Path" -match '^[A-Za-z]:\\' -and "$Path" -notmatch '[*?"<>|]|:.*:' -and "$Path" -match '\.log$' -and "$Path" -notmatch '\\\.\.?\\'
}
function Get-TsConfig { ConvertTo-TsConfig (Read-TsJson $TsConfigFile) }   # throws if the file is corrupt
function Update-TsConfig([scriptblock]$Change) {
  # Read-modify-write under the file lock, so the scheduler and the control window never lose each other's changes.
  $l = Enter-TsLock 'files' 5000; if (-not $l) { throw 'settings are busy; try again' }
  try {
    $c = Get-TsConfig; & $Change $c
    $problems = @(Test-TsConfig $c); if ($problems) { throw "invalid settings: $($problems -join '; ')" }
    Write-TsJson $TsConfigFile $c; $c
  } finally { Exit-TsLock $l }
}
function Get-TsLogFile { try { $c = Get-TsConfig; if ($c.logFile -and (Test-TsLogPath $c.logFile)) { return $c.logFile } } catch { }; Join-Path $TsRoot 'controller.log' }

# ---------- state ----------
function New-TsState {
  [ordered]@{ day = $null; launches = 0; startAttempts = 0; launchedAt = $null; ownedPid = $null; startedByScheduler = $false; seenStartedPid = $null; sessionBegun = $false
    closedToday = $false; sessionEndPids = $null; seenPids = @(); seenSince = $null; notified = @(); busy = $null; lastRun = $null; lastResult = 'never run'
    last = $null; history = @() }
}
function Get-TsState([switch]$ReadOnly) {
  $d = New-TsState
  try { $j = Read-TsJson $TsStateFile } catch {
    if ($_.Exception.Message -notlike 'unreadable JSON*') { throw }   # temporarily locked: don't wipe the day's counters
    if (-not $ReadOnly) {
      Copy-Item -LiteralPath $TsStateFile "$TsStateFile.bad" -Force -ErrorAction SilentlyContinue
      Write-TsLog 'WARN state file unreadable; starting fresh (copy kept as state.json.bad)'
    }
    $j = $null
  }
  if ($j) { foreach ($p in $j.psobject.Properties) { if ($d.Contains($p.Name)) { $d[$p.Name] = $p.Value } } }
  $d.notified = @($d.notified | Where-Object { $_ }); $d.history = @($d.history | Where-Object { $_ }); $d.seenPids = @($d.seenPids | Where-Object { $_ } | ForEach-Object { [int]$_ })
  if ($null -ne $d.sessionEndPids) { $d.sessionEndPids = @($d.sessionEndPids | ForEach-Object { [int]$_ }) }
  [pscustomobject]$d
}
function Save-TsState($s) {
  $l = Enter-TsLock 'files' 5000; if (-not $l) { throw 'state is busy' }
  try { Write-TsJson $TsStateFile $s } finally { Exit-TsLock $l }
}
function Write-TsLog([string]$m) {
  $f = Get-TsLogFile
  try {
    if ((Test-Path $f) -and (Get-Item $f).Length -gt 2MB) { Move-Item $f "$f.old" -Force }
    ('{0} {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $m) | Out-File -Append -Encoding utf8 $f
  } catch { }
}
function Add-TsActivity($s, [ValidateSet('ok', 'warn', 'fail', 'info')][string]$Outcome, [string]$Text) {
  # User-facing history (the control window's "Last activity" and "Activity"); the log keeps the technical detail.
  $e = [pscustomobject]@{ at = (Get-TsNowET).ToString('s'); outcome = $Outcome; text = $Text }
  $s.last = $e; $s.history = @(@($e) + @($s.history) | Select-Object -First 30)
}
function Add-TsActivityOnce($s, [string]$Key, [string]$Outcome, [string]$Text) {
  if (@($s.notified) -contains "a:$Key") { return }
  $s.notified = @(@($s.notified) + "a:$Key"); Add-TsActivity $s $Outcome $Text
}
function Test-TsBusyMarker($s) {
  # True while a start/stop operation by a live process is in progress.
  $b = $s.busy; if (-not $b -or -not $b.pid) { return $false }
  [bool](Get-Process -Id ([int]$b.pid) -ErrorAction SilentlyContinue)
}

# ---------- Eastern Time and the NYSE calendar ----------
$script:TsEt = [TimeZoneInfo]::FindSystemTimeZoneById('Eastern Standard Time')   # handles EST/EDT automatically
function Get-TsNowET { [TimeZoneInfo]::ConvertTime([DateTimeOffset]::Now, $TsEt).DateTime }
function ConvertTo-TsLocal([datetime]$et) { [TimeZoneInfo]::ConvertTime([DateTime]::SpecifyKind($et, 'Unspecified'), $TsEt, [TimeZoneInfo]::Local) }
function ConvertTo-TsET([datetime]$local) { [TimeZoneInfo]::ConvertTime([DateTime]::SpecifyKind($local, 'Local'), $TsEt) }
function Get-TsNthWeekday([int]$y, [int]$m, [DayOfWeek]$dow, [int]$n) {
  if ($n -gt 0) { $d = Get-Date -Year $y -Month $m -Day 1; while ($d.DayOfWeek -ne $dow) { $d = $d.AddDays(1) }; return $d.Date.AddDays(7 * ($n - 1)) }
  $d = (Get-Date -Year $y -Month $m -Day 1).AddMonths(1).AddDays(-1); while ($d.DayOfWeek -ne $dow) { $d = $d.AddDays(-1) }; $d.Date
}
function Get-TsObserved([datetime]$d, [switch]$NoSaturdayShift) {
  if ($d.DayOfWeek -eq 'Sunday') { return $d.AddDays(1) }
  if ($d.DayOfWeek -eq 'Saturday') { if ($NoSaturdayShift) { return $null }; return $d.AddDays(-1) }
  $d
}
function Get-TsEaster([int]$y) {   # anonymous Gregorian algorithm
  $a = $y % 19; $b = [math]::Floor($y / 100); $c = $y % 100; $d = [math]::Floor($b / 4); $e = $b % 4
  $f = [math]::Floor(($b + 8) / 25); $g = [math]::Floor(($b - $f + 1) / 3); $h = (19 * $a + $b - $d - $g + 15) % 30
  $i = [math]::Floor($c / 4); $k = $c % 4; $l = (32 + 2 * $e + 2 * $i - $h - $k) % 7; $m = [math]::Floor(($a + 11 * $h + 22 * $l) / 451)
  $month = [math]::Floor(($h + $l - 7 * $m + 114) / 31); $day = (($h + $l - 7 * $m + 114) % 31) + 1
  (Get-Date -Year $y -Month $month -Day $day).Date
}
function Get-TsHolidayTable([int]$y) {
  # NYSE full-day closures: ordered dictionary 'yyyy-MM-dd' -> name.
  $t = [ordered]@{}
  $add = { param($d, $n) if ($d) { $t[$d.ToString('yyyy-MM-dd')] = $n } }
  & $add (Get-TsObserved (Get-Date -Year $y -Month 1 -Day 1).Date -NoSaturdayShift) "New Year's Day"   # NYSE does not move a Saturday New Year into December
  & $add (Get-TsNthWeekday $y 1 Monday 3) 'Martin Luther King Jr. Day'
  & $add (Get-TsNthWeekday $y 2 Monday 3) "Washington's Birthday"
  & $add ((Get-TsEaster $y).AddDays(-2)) 'Good Friday'
  & $add (Get-TsNthWeekday $y 5 Monday -1) 'Memorial Day'
  & $add (Get-TsObserved (Get-Date -Year $y -Month 6 -Day 19).Date) 'Juneteenth'
  & $add (Get-TsObserved (Get-Date -Year $y -Month 7 -Day 4).Date) 'Independence Day'
  & $add (Get-TsNthWeekday $y 9 Monday 1) 'Labor Day'
  & $add (Get-TsNthWeekday $y 11 Thursday 4) 'Thanksgiving Day'
  & $add (Get-TsObserved (Get-Date -Year $y -Month 12 -Day 25).Date) 'Christmas Day'
  $t
}
function Get-TsHolidays([int]$y) { @((Get-TsHolidayTable $y).Keys) }
function Get-TsSession([datetime]$dayET, $Config) {
  # $null on a non-trading day, else @{ Open; Close; Early } in ET.
  $d = $dayET.Date; $c = if ($Config) { $Config } else { Get-TsConfig }
  if ($d.DayOfWeek -in 'Saturday', 'Sunday') { return $null }
  $key = $d.ToString('yyyy-MM-dd')
  if ((Get-TsHolidayTable $d.Year).Contains($key) -or @($c.extraHolidays) -contains $key) { return $null }
  $early = @($c.extraEarlyCloses) -contains $key
  $jul3 = (Get-Date -Year $d.Year -Month 7 -Day 3).Date
  if ($d -eq $jul3 -and $jul3.DayOfWeek -notin 'Saturday', 'Sunday', 'Friday') { $early = $true }   # Jul 3 (Mon-Thu) closes at 13:00
  if ($d -eq (Get-TsNthWeekday $d.Year 11 Thursday 4).AddDays(1)) { $early = $true }              # day after Thanksgiving
  if ($d.Month -eq 12 -and $d.Day -eq 24) { $early = $true }                                         # Christmas Eve (weekday)
  @{ Open = $d.AddHours(9.5); Close = $(if ($early) { $d.AddHours(13) } else { $d.AddHours(16) }); Early = $early }
}
function Get-TsClosedReason([datetime]$dayET, $Config) {
  $d = $dayET.Date
  if ($d.DayOfWeek -in 'Saturday', 'Sunday') { return 'Weekend' }
  $key = $d.ToString('yyyy-MM-dd'); $h = Get-TsHolidayTable $d.Year
  if ($h.Contains($key)) { return $h[$key] }
  if (@($Config.extraHolidays) -contains $key) { return 'Market holiday' }
  $null
}
function ConvertTo-TsTime([datetime]$day, [string]$hhmm) { $p = $hhmm.Split(':'); $day.Date.AddHours([int]$p[0]).AddMinutes([int]$p[1]) }
function Get-TsSchedule([datetime]$dayET, $c) {
  # The day's automation times (ET), or $null on a non-trading day.
  $ses = Get-TsSession $dayET $c; if (-not $ses) { return $null }
  $last = ConvertTo-TsTime $dayET $c.lastLaunchAtET
  if ($last -gt $ses.Close.AddMinutes(-30)) { $last = $ses.Close.AddMinutes(-30) }
  $closeAt = $ses.Close.AddMinutes([int]$c.closeAfterMinutes)
  # The cutoff is set for a regular 4:00 PM close; on an early-close day it moves earlier by the same amount, so the
  # time allowed for an idle shutdown after the close stays the same (never less than 30 minutes after CloseAt).
  $giveUp = (ConvertTo-TsTime $dayET $c.closeGiveUpAtET) - ($dayET.Date.AddHours(16) - $ses.Close)
  if ($giveUp -lt $closeAt.AddMinutes(30)) { $giveUp = $closeAt.AddMinutes(30) }
  @{ Session = $ses; Launch = (ConvertTo-TsTime $dayET $c.launchAtET); LastLaunch = $last; CloseAt = $closeAt; GiveUp = $giveUp }
}

# ---------- side-effect and system primitives (each one is mocked in tests) ----------
function Start-TsSleep([int]$Seconds) { Start-Sleep -Seconds $Seconds }
function Get-TsBotProcessNames {
  $names = @('Trade Secrets', 'trade-secrets-windows-x64')
  try { $e = (Get-TsConfig).exePath; if ($e) { $names += [IO.Path]::GetFileNameWithoutExtension($e) } } catch { }
  @($names | Sort-Object -Unique)
}
function Get-TsBotProcesses {
  # All bot processes: @{ Id; Path; HasWindow; Handle; StartTime (local); ParentId; Root }. Matches the official download
  # name (trade-secrets-windows-x64.exe), the common rename "Trade Secrets.exe", and whatever file exePath points to.
  # One running copy of Trade Secrets is two processes of the same file: a launcher without a window and the app it starts
  # (with the window). Root = $false marks a process started by another bot process of the same file (part of the same
  # copy); every Root = $true process is a separate copy. Count copies with Get-TsBotInstanceCount, never processes.
  $ps = @(Get-Process -Name (Get-TsBotProcessNames) -ErrorAction SilentlyContinue)
  if (-not $ps) { return @() }
  $parent = @{}
  $filter = ($ps | ForEach-Object { "ProcessId = $($_.Id)" }) -join ' OR '
  # If the parents can't be read, every process counts as its own copy: nothing is pressed (fail-safe), and the refusal
  # says why ($TsParentLookupFailed) instead of looking like a missing button.
  $script:TsParentLookupFailed = $false
  try { foreach ($w in @(Get-CimInstance Win32_Process -Filter $filter -Property ProcessId, ParentProcessId)) { $parent[[int]$w.ProcessId] = [int]$w.ParentProcessId } }
  catch { $script:TsParentLookupFailed = $true }
  Add-TsBotRoot @($ps | ForEach-Object {
    $st = try { $_.StartTime } catch { $null }
    [pscustomobject]@{ Id = $_.Id; Path = $_.Path; HasWindow = ($_.MainWindowHandle -ne [IntPtr]::Zero); Handle = $_.MainWindowHandle; StartTime = $st
                       ParentId = $parent[[int]$_.Id]; Root = $true } })
}
function Add-TsBotRoot($Procs) {
  # Sets Root = $false on each process whose parent is another of these processes with the same, known file path that
  # did not start after it (a reused process id of a newer launcher never adopts an older app).
  $by = @{}; foreach ($p in @($Procs)) { $by[[int]$p.Id] = $p }
  foreach ($p in @($Procs)) {
    $pp = $p.ParentId; $par = if ($null -ne $pp -and [int]$pp -ne [int]$p.Id) { $by[[int]$pp] } else { $null }
    $older = $par -and (-not $par.StartTime -or -not $p.StartTime -or $par.StartTime -le $p.StartTime)
    $p.Root = -not ($par -and $older -and $p.Path -and $par.Path -eq $p.Path)
  }
  @($Procs)
}
function Get-TsCopyProblem($Procs) {
  # $null when exactly one copy with exactly one window runs; otherwise why not (for the result message).
  $n = Get-TsBotInstanceCount $Procs
  if ($n -gt 1) {
    if ($script:TsParentLookupFailed) { return "Windows didn't report which Trade Secrets process started which, so it can't tell one copy from two (nothing was pressed)" }
    return 'more than one copy of Trade Secrets is running'
  }
  if (@($Procs | Where-Object HasWindow).Count -ne 1) { return 'the Trade Secrets window was not found' }
  $null
}
function Test-TsStatusFromWindow([int]$WindowPid) {
  # The status endpoint must belong to the window's own process or a process it started (measured 2026-12-12: the
  # window process itself listens), so no other process - including another copy - can vouch for this window.
  $owner = Get-TsStatusOwnerPid; if (-not $owner) { return $false }
  if ([int]$owner -eq $WindowPid) { return $true }
  $ids = New-Object System.Collections.Generic.HashSet[int]; [void]$ids.Add($WindowPid); $all = Get-TsProcessTable
  do { $added = $false; foreach ($p in $all) { if ($ids.Contains($p.ParentId) -and $ids.Add($p.Id)) { $added = $true } } } while ($added)
  $ids.Contains([int]$owner)
}
function Get-TsBotInstanceCount($Procs) {
  # Separate running copies of Trade Secrets (a launcher and the app it started are one copy). A process without the
  # Root property counts as its own copy.
  if ($null -eq $Procs) { $Procs = @(Get-TsBotProcesses) }
  @($Procs | Where-Object { $_.Root -ne $false }).Count
}
function Get-TsProcessTable {
  # Ids, parents and names of all processes (to find the bot's descendants); command lines only of WebView2 processes
  # (to tell the renderer apart), never of anything else.
  $cl = @{}
  foreach ($w in @(Get-CimInstance Win32_Process -Filter "Name = 'msedgewebview2.exe'" -Property ProcessId, CommandLine)) { $cl[[int]$w.ProcessId] = $w.CommandLine }
  @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name | ForEach-Object {
    [pscustomobject]@{ Id = [int]$_.ProcessId; ParentId = [int]$_.ParentProcessId; Name = $_.Name; CommandLine = $cl[[int]$_.ProcessId] } })
}
function Get-TsStatusRaw { Invoke-RestMethod -Uri $TsStatusUrl -TimeoutSec 5 }   # throws when unavailable
function Get-TsStatusOwnerPid {
  $l = @(Get-NetTCPConnection -LocalPort $TsStatusPort -State Listen -ErrorAction SilentlyContinue | Select-Object -ExpandProperty OwningProcess -Unique)
  if ($l.Count -ne 1) { return $null }; [int]$l[0]
}
function Get-TsCrashLogTimes { @(Get-ChildItem "$env:APPDATA\Trade Secrets\logs\crash_logs" -File -ErrorAction SilentlyContinue | ForEach-Object LastWriteTime) }
function Get-TsBootTimeET { ConvertTo-TsET (Get-CimInstance Win32_OperatingSystem -Property LastBootUpTime).LastBootUpTime }
function Invoke-TsLaunch([string]$Exe) { Assert-TsLive 'launch'; Start-Process -FilePath $Exe -WorkingDirectory (Split-Path $Exe) }
function Send-TsToast([string]$Title, [string]$Body, [string]$Launch) {
  Assert-TsLive 'toast'
  try {
    [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
    [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
    $esc = { param($s) [Security.SecurityElement]::Escape($s) }
    $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
    $act = if ($Launch) { " activationType='protocol' launch='$(& $esc $Launch)'" } else { '' }
    $xml.LoadXml("<toast$act><visual><binding template='ToastGeneric'><text>$(& $esc $Title)</text><text>$(& $esc $Body)</text></binding></visual></toast>")
    $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
    [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show([Windows.UI.Notifications.ToastNotification]::new($xml))
  } catch { }
}

$script:TsUiaLoaded = $false
function Initialize-TsUia {
  if ($TsUiaLoaded) { return }
  Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
  if (-not ('TsWin' -as [type])) {
    Add-Type @'
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class TsWin {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr p, EnumProc f, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  public static List<IntPtr> Find(IntPtr parent, string cls) {
    var r = new List<IntPtr>();
    EnumProc cb = (h, l) => { var sb = new StringBuilder(256); GetClassName(h, sb, 256); if (sb.ToString() == cls) r.Add(h); return true; };
    EnumChildWindows(parent, cb, IntPtr.Zero); GC.KeepAlive(cb);
    return r;
  }
}
'@
  }
  $script:TsUiaLoaded = $true
}
function Find-TsButton([IntPtr]$Handle, [string]$Name) {
  Initialize-TsUia
  $cond = New-Object Windows.Automation.AndCondition(
    (New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Button)),
    (New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty, $Name)))
  foreach ($h in [TsWin]::Find($Handle, 'Chrome_RenderWidgetHostHWND')) {
    $b = [Windows.Automation.AutomationElement]::FromHandle($h).FindFirst('Descendants', $cond); if ($b) { return $b }
  }
  $null
}
function Test-TsButton([string]$Name) {
  # Is the named button present in the (single) bot window? Read-only.
  $w = @(Get-TsBotProcesses | Where-Object HasWindow); if ($w.Count -ne 1) { return $false }
  Initialize-TsUia
  if ([TsWin]::IsIconic($w[0].Handle)) { return $true }   # a minimized WebView2 hides its controls; Invoke-TsButton restores it first
  [bool](Find-TsButton $w[0].Handle $Name)
}
function Invoke-TsButton([string]$Name, [scriptblock]$Guard) {
  # Order matters (find the button, then the guard, then Invoke); tests/run-tests.ps1 mocks this function in the same
  # order, so keep the two in step.
  # Presses a button in the bot window. A minimized WebView2 hides its controls, so restore it without activation
  # (no focus steal), press, then re-minimize. Returns $true when the button was found and invoked.
  # -Guard runs after the window is restored and the button is found, immediately before the press, so a final safety
  # check (Stop: the bot is still idle) is as close to the press as possible. A non-null result from it cancels the press:
  # nothing is pressed, $false is returned and the result is left in $script:TsGuardRefusal.
  Assert-TsLive "press $Name"
  $script:TsGuardRefusal = $null
  $all = @(Get-TsBotProcesses); $w = @($all | Where-Object HasWindow)
  # one copy only, and the status must come from this window's process: never press in a window another copy vouched for
  if ($null -ne (Get-TsCopyProblem $all) -or -not (Test-TsStatusFromWindow $w[0].Id)) { return $false }
  Initialize-TsUia; $h = $w[0].Handle; $wasMin = [TsWin]::IsIconic($h)
  if ($wasMin) { [void][TsWin]::ShowWindow($h, 4) }   # SW_SHOWNOACTIVATE
  try {
    $b = Wait-TsCondition { Find-TsButton $h $Name } 15
    if (-not $b) { return $false }
    $p = $b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)   # resolved before the guard: nothing slow after it
    if ($Guard) { $refusal = & $Guard; if ($null -ne $refusal) { $script:TsGuardRefusal = $refusal; return $false } }
    $p.Invoke(); Start-Sleep -Seconds 1; $true
  } finally { if ($wasMin) { [void][TsWin]::ShowWindow($h, 7) } }   # SW_SHOWMINNOACTIVE
}
function Close-TsWindow {
  # Fallback when the app has no "Close window" button: the standard window Close.
  Assert-TsLive 'close window'
  $all = @(Get-TsBotProcesses); $w = @($all | Where-Object HasWindow)
  if ($null -ne (Get-TsCopyProblem $all)) { return $false }
  Initialize-TsUia
  [Windows.Automation.AutomationElement]::FromHandle($w[0].Handle).GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close(); $true
}

# ---------- reading the bot ----------
function Wait-TsCondition([scriptblock]$Test, [int]$Seconds) {
  # Polls every 2 s. Counts slept seconds (not wall time) so tests with a mocked sleep stay deterministic.
  for ($waited = 0; $waited -lt $Seconds; $waited += 2) { $r = & $Test; if ($r) { return $r }; Start-TsSleep 2 }
  & $Test
}
function Get-TsBotTree {
  # Ids of the bot processes and all their descendants.
  $ids = New-Object System.Collections.Generic.HashSet[int]
  $bot = @(Get-TsBotProcesses | ForEach-Object Id); if (-not $bot) { return , $ids }
  $bot | ForEach-Object { [void]$ids.Add([int]$_) }
  $all = Get-TsProcessTable
  do { $added = $false; foreach ($p in $all) { if ($ids.Contains($p.ParentId) -and $ids.Add($p.Id)) { $added = $true } } } while ($added)
  , $ids
}
function Get-TsStatus {
  # Validated status. Valid only when the endpoint answers with the expected field types AND the listening process
  # belongs to the running bot (so a stale or foreign listener can never be mistaken for "idle").
  $bad = { param($why) [pscustomobject]@{ Valid = $false; Reason = $why; Started = $null; Action = $null; Idle = $false } }
  try { $raw = Get-TsStatusRaw } catch { return (& $bad 'unavailable') }
  if ($null -eq $raw -or $raw -is [string] -or $raw -is [array]) { return (& $bad 'malformed') }
  $names = @($raw.psobject.Properties | ForEach-Object Name)
  if ($names -notcontains 'started' -or $raw.started -isnot [bool]) { return (& $bad 'malformed') }
  $act = $raw.current_action
  if ($null -ne $act -and $act -isnot [string]) { return (& $bad 'malformed') }
  $owner = Get-TsStatusOwnerPid; $tree = Get-TsBotTree
  if (-not $owner -or -not $tree.Contains([int]$owner)) { return (& $bad 'not-owned') }
  $act = "$act"
  [pscustomobject]@{ Valid = $true; Reason = $null; Started = [bool]$raw.started; Action = $act; Idle = ($act -eq $TsIdleAction) }
}
function Get-TsReasonText([string]$Reason) {
  switch ($Reason) { 'malformed' { 'unexpected response' } 'not-owned' { 'answered by another program' } default { 'no response' } }
}
function Get-TsRenderer {
  # The bot's WebView2 renderer: msedgewebview2.exe descended from the bot whose command line says --type=renderer
  # (the browser, GPU and utility processes are excluded). Largest renderer @{ Id; PrivateMB; WorkingSetMB; Count } or $null.
  $tree = Get-TsBotTree; if ($tree.Count -eq 0) { return $null }
  $r = @(Get-TsProcessTable | Where-Object { $_.Name -eq 'msedgewebview2.exe' -and $tree.Contains($_.Id) -and $_.CommandLine -match '--type=renderer(\s|$)' })
  $best = $null
  foreach ($p in $r) {
    $g = Get-Process -Id $p.Id -ErrorAction SilentlyContinue
    if ($g -and (-not $best -or $g.PrivateMemorySize64 -gt $best.Bytes)) { $best = @{ Id = $p.Id; Bytes = $g.PrivateMemorySize64; Ws = $g.WorkingSet64 } }
  }
  if (-not $best) { return $null }
  [pscustomobject]@{ Id = $best.Id; PrivateMB = [int]($best.Bytes / 1MB); WorkingSetMB = [int]($best.Ws / 1MB); Count = $r.Count }
}

# ---------- operations ----------
function New-TsResult([bool]$Ok, [string]$Code, [string]$Message) {
  [pscustomobject]@{ Ok = $Ok; Code = $Code; Message = $Message; Launched = $false; Pressed = $false; Pid = $null }
}
function Start-TsBot([switch]$AllowLaunch, [switch]$AllowPress) {
  # Launches the bot if needed (when allowed), then presses Start (when allowed) and verifies started=true.
  $procs = @(Get-TsBotProcesses)
  if (@($procs | Where-Object HasWindow).Count -gt 1) { return (New-TsResult $false 'multiple-windows' 'more than one Trade Secrets window is open') }
  $r = New-TsResult $false '' ''
  if (-not $procs) {
    if (-not $AllowLaunch) { $r.Code = 'launch-limit'; $r.Message = 'the daily limit for opening Trade Secrets was reached'; return $r }
    $c = Get-TsConfig
    if (-not $c.exePath -or -not (Test-Path -LiteralPath $c.exePath)) { $r.Code = 'exe-missing'; $r.Message = "Trade Secrets.exe was not found (run install.ps1 with -ExePath)"; return $r }
    Invoke-TsLaunch $c.exePath; $r.Launched = $true
    if (-not (Wait-TsCondition { (Get-TsStatus).Valid } 120)) { $r.Code = 'no-status'; $r.Message = "Trade Secrets opened, but its status didn't respond within 2 minutes"; return $r }
    if (-not (Wait-TsCondition { (Test-TsButton 'Start') -or (Test-TsButton 'Stop') } 60)) { $r.Code = 'no-controls'; $r.Message = "Trade Secrets opened, but its Start button never appeared"; return $r }
  } else {
    # Remember where the app lives the first time it is seen running.
    $p = $procs | Where-Object Path | Select-Object -First 1
    if ($p) { try { [void](Update-TsConfig { param($x) if (-not $x.exePath) { $x.exePath = $p.Path } }) } catch { } }
  }
  $r.Pid = (@(Get-TsBotProcesses | Where-Object HasWindow) | Select-Object -First 1).Id
  $st = Get-TsStatus
  if (-not $st.Valid) { $r.Code = 'status'; $r.Message = "the bot's status couldn't be read ($(Get-TsReasonText $st.Reason))"; return $r }
  if ($st.Started) { $r.Ok = $true; $r.Code = 'already'; $r.Message = 'the bot was already running'; return $r }
  if (-not $AllowPress) { $r.Code = 'start-limit'; $r.Message = 'the daily limit of start attempts was reached'; return $r }
  $why = Get-TsCopyProblem @(Get-TsBotProcesses)
  if ($why) { $r.Code = 'multiple-instances'; $r.Message = "$why, so Start wasn't pressed"; return $r }
  $r.Pressed = $true
  if (-not (Invoke-TsButton 'Start')) { $r.Code = 'no-start-button'; $r.Message = "the Start button wasn't found"; return $r }
  if (Wait-TsCondition { $s = Get-TsStatus; $s.Valid -and $s.Started } 30) { $r.Ok = $true; $r.Code = 'started'; $r.Message = 'started (verified)'; return $r }
  $r.Code = 'not-started'; $r.Message = 'Start was pressed, but the bot never reported started'; $r
}
function Test-TsStopStillSafe {
  # Final check before Stop is pressed (runs inside Invoke-TsButton, after the button is found). $null = safe to press;
  # otherwise the refusal result. Full validation first (bot's own process, one instance), then one more raw read so the
  # last idle reading is as late as possible.
  $st = Get-TsStatus
  if (-not $st.Valid) { return (New-TsResult $false 'status-unavailable' "the bot's status couldn't be read ($(Get-TsReasonText $st.Reason)), so nothing was stopped") }
  if ((Get-TsBotInstanceCount) -gt 1) { return (New-TsResult $false 'multiple-instances' "$(Get-TsCopyProblem @(Get-TsBotProcesses)), so nothing was stopped") }
  if (-not $st.Started) { return (New-TsResult $true 'already-stopped' 'the bot had already stopped') }
  if (-not $st.Idle) { return (New-TsResult $false 'busy' "busy: $($st.Action)") }
  # This last read isn't re-checked for ownership: it can only refuse, or confirm what the owned read just above said.
  try { $raw = Get-TsStatusRaw } catch { $raw = $null }
  if ($null -eq $raw -or $raw -is [string] -or $raw -is [array] -or $raw.started -isnot [bool]) {
    return (New-TsResult $false 'status-unavailable' "the bot's status couldn't be read just before Stop, so nothing was stopped")
  }
  if (-not $raw.started -or "$($raw.current_action)" -ne $TsIdleAction) { return (New-TsResult $false 'busy' "busy: $($raw.current_action)") }
  $null
}
function Stop-TsBot([switch]$Close, [switch]$Force) {
  # Stops (and optionally closes) the bot, only on positively verified status:
  #   - status must be valid, from the bot's own process (else nothing happens);
  #   - without -Force the bot must report the idle action in a first read, and again (at least 2 s later) in a final
  #     check that runs after the window is restored and the Stop button is found, immediately before the press;
  #   - the final check re-validates the status (bot's own process, one instance) and then re-reads the endpoint once
  #     more, so the last idle reading is one local HTTP request before the press;
  #   - the window is closed only after a valid status reports started=false.
  # Limitation of external automation: an alert arriving after that last idle read and before the app handles the
  # press cannot be detected from outside the app. The remaining gap is one local status request plus the UI Automation
  # Invoke call (expected well under a second; not measured against the real app). Only the app itself can make Stop
  # atomic. Restoring a minimized window (up to ~15 s) now happens before the final check, not after it.
  $r = $null
  $st = Get-TsStatus
  if (-not $st.Valid) { return (New-TsResult $false 'status-unavailable' "the bot's status couldn't be read ($(Get-TsReasonText $st.Reason)), so nothing was stopped") }
  if (@(Get-TsBotProcesses | Where-Object HasWindow).Count -gt 1) { return (New-TsResult $false 'multiple-windows' 'more than one Trade Secrets window is open') }
  # Status is accepted from any bot process, so with two copies (one hidden) the idle one could vouch for the busy one.
  if ((Get-TsBotInstanceCount) -gt 1) { return (New-TsResult $false 'multiple-instances' "$(Get-TsCopyProblem @(Get-TsBotProcesses)), so nothing was stopped") }
  if ($st.Started) {
    if (-not $Force) {
      if (-not $st.Idle) { return (New-TsResult $false 'busy' "busy: $($st.Action)") }
      Start-TsSleep 2
    }
    $guard = if ($Force) { $null } else { ${function:Test-TsStopStillSafe} }
    $r = New-TsResult $false '' ''
    if (Invoke-TsButton 'Stop' -Guard $guard) {
      $r.Pressed = $true
      if (-not (Wait-TsCondition { $s = Get-TsStatus; $s.Valid -and -not $s.Started } 60)) { $r.Code = 'still-started'; $r.Message = 'Stop was pressed, but the bot still reports it is running'; return $r }
    } elseif ($script:TsGuardRefusal) {
      $x = $script:TsGuardRefusal; $script:TsGuardRefusal = $null
      if ($x.Code -ne 'already-stopped') { return $x }
      $r = $null   # it stopped on its own: nothing was pressed; continue to the close step
    } else { $r.Code = 'no-stop-button'; $r.Message = "the Stop button wasn't found"; return $r }   # Pressed stays false
  }
  $didStop = [bool]$r   # Stop was pressed and verified above
  $done = { param($ok, $code, $msg) $x = New-TsResult $ok $code $msg; $x.Pressed = $didStop; $x }
  if (-not $Close) { return (& $done $true 'stopped' 'stopped (verified)') }
  if (-not @(Get-TsBotProcesses)) { return (& $done $true 'not-running' 'not running') }
  $st = Get-TsStatus
  if (-not $st.Valid -or $st.Started) { return (& $done $false 'not-confirmed' "couldn't confirm the bot had stopped, so Trade Secrets was left open") }
  if (-not (Invoke-TsButton 'Close window')) { [void](Close-TsWindow) }
  if (Wait-TsCondition { -not @(Get-TsBotProcesses) } 90) { return (& $done $true 'closed' 'stopped and closed (verified)') }
  & $done $false 'still-open' "Trade Secrets didn't close within 90 seconds"
}

# ---------- updates ----------
# Checks this repository's GitHub releases for a newer stable version (automatically at most once a day, when the
# control window opens or from the scheduled task; or when you click Check for updates), and on request downloads that
# release's ZIP and SHA256SUMS.txt, verifies the checksum and extracts it into its own folder. It never installs
# anything: you run Setup.cmd. Requests carry no account, token or personal data; nothing is sent about you or your PC.
$script:TsRepo = 'JettFlysHigh/trade-secrets-controller'
$script:TsRepoUrl = "https://github.com/$TsRepo"
$script:TsUpdateFile = Join-Path $TsRoot 'update.json'
$script:TsUpdateUri = 'tradesecretscontrol:updates'   # opens Settings > Updates (registered by install.ps1; used by the toast)

function Invoke-TsHttp([string]$Url, [string]$OutFile, [long]$MaxBytes = 1MB, $Progress) {
  # One HTTPS GET to GitHub. Returns the body as text, or saves it to OutFile (reporting progress in $Progress, a
  # synchronized hashtable, which can also cancel it). Only https; the final address must still be GitHub's.
  if ($Url -notmatch '^https://(api\.)?github\.com/') { throw "not a GitHub address: $Url" }
  Assert-TsLive 'http'
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $r = [Net.HttpWebRequest]::Create($Url); $r.UserAgent = "TradeSecretsController/$TsVersion (+$TsRepoUrl)"
  $r.Timeout = 20000; $r.ReadWriteTimeout = 30000; $r.AllowAutoRedirect = $true; $r.MaximumAutomaticRedirections = 5
  $r.Accept = if ($OutFile) { 'application/octet-stream' } else { 'application/vnd.github+json' }
  try { $resp = $r.GetResponse() }
  catch [Net.WebException] {   # keep the HTTP status (403/429 = rate limit, 404 = no release) for Get-TsUpdateError
    $x = New-Object Exception("GitHub request failed: $($_.Exception.Status)", $_.Exception)
    $x.Data['HttpStatus'] = $(if ($_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { 0 }); throw $x
  }
  try {
    $u = $resp.ResponseUri
    if ($u.Scheme -ne 'https' -or -not ($u.Host -in 'github.com', 'api.github.com' -or $u.Host -like '*.githubusercontent.com')) { throw "the download was redirected outside GitHub ($($u.Host))" }
    if ($resp.ContentLength -gt $MaxBytes) { throw 'the file is larger than expected' }
    $in = $resp.GetResponseStream()
    $out = if ($OutFile) { [IO.File]::Open($OutFile, 'Create', 'Write', 'None') } else { New-Object IO.MemoryStream }
    try {
      $buf = New-Object byte[] 65536; $total = 0L
      while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
        $total += $n; if ($total -gt $MaxBytes) { throw 'the file is larger than expected' }
        $out.Write($buf, 0, $n)
        if ($Progress) { $Progress.Received = $total; if ($Progress.Cancel) { throw 'cancelled' } }
      }
      if (-not $OutFile) { [Text.Encoding]::UTF8.GetString($out.ToArray()) }
    } finally { $out.Dispose(); $in.Dispose() }
  } finally { $resp.Dispose() }
}
function Get-TsUpdateError($err) {
  # A short, plain-English reason for a failed check or download.
  $e = if ($err -is [Management.Automation.ErrorRecord]) { $err.Exception } else { $err }
  for ($x = $e; $x; $x = $x.InnerException) { if ($x.Data.Contains('HttpStatus')) { $e = $x; break } }
  if ($e.Data.Contains('HttpStatus')) {
    $code = [int]$e.Data['HttpStatus']
    if ($code -in 403, 429) { return 'GitHub is limiting requests right now. Try again in an hour.' }
    if ($code -eq 404) { return 'No published release was found on GitHub.' }
    if ($code) { return "GitHub answered with an error ($code). Try again later." }
    return "Couldn't reach GitHub. Check your internet connection and try again."
  }
  $m = "$($e.Message)"
  if ($m -eq 'cancelled') { return 'The download was cancelled.' }
  if ($m -match 'ConvertFrom-Json|Invalid JSON|primitive') { return "GitHub's answer couldn't be read. Try again later." }
  $m.Substring(0, 1).ToUpper() + $m.Substring(1).TrimEnd('.') + '.'
}
function Compare-TsVersion([string]$A, [string]$B) {
  # Semantic x.y.z comparison: -1, 0 or 1. Anything that isn't x.y.z counts as older than every real version.
  $p = { param($v) if ("$v" -match '^\d+\.\d+\.\d+$') { [version]$v } else { [version]'0.0.0' } }
  (& $p $A).CompareTo((& $p $B))
}
function ConvertFrom-TsRelease($r) {
  # Accepts GitHub's "latest release" answer only if it is a published, stable release of this repository whose ZIP and
  # SHA256SUMS.txt are this repository's own release files. Returns what the update needs, or throws.
  if (-not $r -or $r.draft -or $r.prerelease) { throw 'the latest release is not a stable release' }
  if ("$($r.tag_name)" -notmatch '^v(\d+\.\d+\.\d+)$') { throw "the latest release has an unexpected name ('$($r.tag_name)')" }
  $v = $Matches[1]
  if ("$($r.html_url)" -ne "$TsRepoUrl/releases/tag/v$v") { throw 'the release is not in the official repository' }
  $asset = { param($name, $max)
    $a = @($r.assets | Where-Object { $_.name -eq $name })
    if ($a.Count -ne 1) { throw "the release has no $name" }
    if ("$($a[0].browser_download_url)" -ne "$TsRepoUrl/releases/download/v$v/$name") { throw "$name is not a file of the official release" }
    if ([long]$a[0].size -le 0 -or [long]$a[0].size -gt $max) { throw "$name has an unexpected size" }
    $a[0] }
  $z = & $asset "TradeSecretsController-$v.zip" 20MB; $s = & $asset 'SHA256SUMS.txt' 64KB
  [pscustomobject]@{ version = $v; page = "$TsRepoUrl/releases/tag/v$v"; zipName = $z.name; zipUrl = $z.browser_download_url; zipSize = [long]$z.size
    sumsUrl = $s.browser_download_url; sumsSize = [long]$s.size }
}
function Get-TsUpdateInfo {
  $u = try { Read-TsJson $TsUpdateFile } catch { $null }
  [pscustomobject]@{ checkedAt = $u.checkedAt; nextCheckAt = $u.nextCheckAt; latest = $u.latest; error = $u.error; notified = $u.notified }
}
function Get-TsUpdateStatus {
  # What the windows show. Available = the newer release (or $null).
  $u = Get-TsUpdateInfo
  $avail = if ($u.latest -and (Compare-TsVersion $u.latest.version $TsVersion) -gt 0) { $u.latest }
  [pscustomobject]@{ Current = $TsVersion; Available = $avail; Latest = $u.latest; CheckedAt = $(if ($u.checkedAt) { [datetime]$u.checkedAt }); Error = $u.error }
}
function Invoke-TsUpdateCheck([switch]$IfDue, [switch]$Notify, [datetime]$Now = (Get-Date)) {
  # -IfDue: only when update notifications are on and the last check is 24 hours old (6 hours after a failed one).
  # -Notify: a Windows notification, once per new version, when update notifications are on.
  $c = try { Get-TsConfig } catch { ConvertTo-TsConfig $null }
  $u = Get-TsUpdateInfo
  if ($IfDue -and (-not $c.updateNotifications -or ($u.nextCheckAt -and $Now -lt [datetime]$u.nextCheckAt))) { return }
  try {
    $u.latest = ConvertFrom-TsRelease (Invoke-TsHttp "https://api.github.com/repos/$TsRepo/releases/latest" | ConvertFrom-Json)
    $u.error = $null; $u.nextCheckAt = $Now.AddHours(24).ToString('s')
  } catch { $u.error = Get-TsUpdateError $_; $u.nextCheckAt = $Now.AddHours(6).ToString('s') }
  $u.checkedAt = $Now.ToString('s')
  $new = $u.latest -and (Compare-TsVersion $u.latest.version $TsVersion) -gt 0
  if ($Notify -and $c.updateNotifications -and $new -and $u.notified -ne $u.latest.version) {
    $u.notified = $u.latest.version
    Write-TsLog "UPDATE version $($u.latest.version) is available"
    Send-TsToast 'Trade Secrets Controller update' "Version $($u.latest.version) is available. Click to open Settings and download it." -Launch $TsUpdateUri
  }
  Write-TsJson $TsUpdateFile $u
  Get-TsUpdateStatus
}
function Expand-TsUpdate([string]$Zip, [string]$Dest, [string]$Name) {
  # Extracts a verified release ZIP into Dest\Name (its own new folder; never over an existing one) and returns that
  # folder. Every entry must sit inside the ZIP's one top folder, so nothing can be written anywhere else.
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $target = Join-Path $Dest $Name
  if (Test-Path -LiteralPath $target) {
    $have = try { ([IO.File]::ReadAllText((Join-Path $target 'VERSION'))).Trim() } catch { '' }
    if ("$Name" -eq "TradeSecretsController-$have" -and (Test-Path -LiteralPath (Join-Path $target 'Setup.cmd'))) { return $target }   # already there
    throw "A folder named $Name already exists in $Dest. Rename or delete it, then try again."
  }
  New-Item -ItemType Directory -Force $Dest | Out-Null
  $tmp = Join-Path $Dest "$Name.download-$([guid]::NewGuid().ToString('N').Substring(0, 6))"
  $z = [IO.Compression.ZipFile]::OpenRead($Zip)
  try {
    foreach ($e in $z.Entries) {
      $rel = $e.FullName -replace '\\', '/'
      if (-not $rel.StartsWith("$Name/") -or $rel -match '(^|/)\.\.(/|$)|:') { throw 'The update file has an unexpected layout, so it was not extracted.' }
      $rest = $rel.Substring($Name.Length + 1); if (-not $rest) { continue }
      $out = Join-Path $tmp ($rest -replace '/', '\')
      if ($rel.EndsWith('/')) { New-Item -ItemType Directory -Force $out | Out-Null; continue }
      New-Item -ItemType Directory -Force (Split-Path $out) | Out-Null
      [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $out, $false)
    }
  } catch { $z.Dispose(); Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue; throw }
  $z.Dispose()
  if (-not (Test-Path -LiteralPath (Join-Path $tmp 'Setup.cmd'))) { Remove-Item -LiteralPath $tmp -Recurse -Force; throw 'The update file is incomplete (no Setup.cmd), so it was not used.' }
  Rename-Item -LiteralPath $tmp -NewName $Name
  $target
}
function Save-TsUpdate($Release, $Progress, [string]$Dest = $(if ($env:TSC_UPDATE_DIR) { $env:TSC_UPDATE_DIR } else { Join-Path $env:LOCALAPPDATA 'Programs' })) {
  # Downloads the release ZIP and SHA256SUMS.txt, checks the ZIP's SHA-256 against the published one and only then
  # extracts it (Expand-TsUpdate). Returns the new folder. On any problem nothing unverified is kept, and the error
  # explains it in plain English. The checksum proves the file is exactly the one published with the release; it does
  # not by itself prove that the software is safe.
  $name = "TradeSecretsController-$($Release.version)"
  $dir = Join-Path $TsRoot 'updates'; New-Item -ItemType Directory -Force $dir | Out-Null
  Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
  $zip = Join-Path $dir "$name.zip"; $part = "$zip.part"
  if ($Progress) { $Progress.Total = [long]$Release.zipSize; $Progress.Received = 0L; $Progress.Step = 'download' }
  try {
    $sums = Invoke-TsHttp $Release.sumsUrl -MaxBytes 64KB
    $want = @("$sums" -split "`r?`n" | ForEach-Object { if ($_ -match "^([0-9a-fA-F]{64}) [ *]$([regex]::Escape("$name.zip"))\s*$") { $Matches[1].ToUpperInvariant() } })
    if ($want.Count -ne 1) { throw "The release's SHA256SUMS.txt doesn't list $name.zip, so the download can't be verified." }
    Invoke-TsHttp $Release.zipUrl -OutFile $part -MaxBytes ([long]$Release.zipSize) -Progress $Progress | Out-Null
    if ((Get-Item -LiteralPath $part).Length -ne [long]$Release.zipSize) { throw 'The download was incomplete. Try again.' }
    if ($Progress) { $Progress.Step = 'verify' }
    $have = (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($have -ne $want[0]) {
      Write-TsLog "UPDATE checksum mismatch for $name.zip (expected $($want[0]), got $have)"
      throw "The download didn't pass verification: its SHA-256 checksum doesn't match the one published with the release. It was deleted and nothing was installed."
    }
    Move-Item -LiteralPath $part -Destination $zip -Force
  } catch {
    Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
    throw (Get-TsUpdateError $_)
  }
  if ($Progress) { $Progress.Step = 'extract' }
  $folder = Expand-TsUpdate $zip $Dest $name
  Write-TsLog "UPDATE downloaded and verified version $($Release.version) (SHA-256 $have) into $folder"
  $folder
}

# ---------- scheduler ----------
function Send-TsNotifyOnce($s, [string]$Key, [string]$Title, [string]$Body, [switch]$DryRun) {
  if ($DryRun -or @($s.notified) -contains $Key) { return }
  $s.notified = @(@($s.notified) + $Key); Write-TsLog "NOTIFY $Title - $Body"; Send-TsToast "Trade Secrets: $Title" $Body
}
function Set-TsBusy($s, [string]$Kind) {
  $s.busy = if ($Kind) { [pscustomobject]@{ kind = $Kind; since = (Get-TsNowET).ToString('s'); pid = $PID } } else { $null }
  Save-TsState $s
}
function Reset-TsDay($s, [string]$today) {
  $s.day = $today; $s.launches = 0; $s.startAttempts = 0; $s.ownedPid = $null; $s.startedByScheduler = $false; $s.launchedAt = $null
  $s.closedToday = $false; $s.sessionEndPids = $null; $s.seenPids = @(); $s.seenSince = $null; $s.notified = @()
  $s.seenStartedPid = $null; $s.sessionBegun = $false
}
function Invoke-TsTick([switch]$DryRun) {
  # One scheduler decision. Returns a short technical result. -DryRun only reads: it never acts, notifies, logs or saves.
  try { $c = Get-TsConfig } catch { if (-not $DryRun) { Write-TsLog "ERROR settings unreadable: $($_.Exception.Message)" }; return 'error: settings unreadable (nothing done)' }
  $problems = @(Test-TsConfig $c)
  if ($problems) { if (-not $DryRun) { Write-TsLog "ERROR invalid settings: $($problems -join '; ')" }; return "error: invalid settings: $($problems -join '; ') (nothing done)" }
  $s = Get-TsState -ReadOnly:$DryRun
  $now = Get-TsNowET; $today = $now.ToString('yyyy-MM-dd')
  if ($s.day -ne $today) { Reset-TsDay $s $today }
  $s.lastRun = $now.ToString('s')
  $prev = "$($s.lastResult)" -replace '^ok: running, .*', 'ok: running'
  $result = Get-TsTickResult $c $s $now $today -DryRun:$DryRun
  $s.lastResult = $result
  # The technical log records changes, not the same result every 5 minutes.
  if (-not $DryRun) { Save-TsState $s; if ($result -notlike 'idle:*' -and ($result -replace '^ok: running, .*', 'ok: running') -ne $prev) { Write-TsLog $result } }
  $result
}
function Get-TsTickResult($c, $s, [datetime]$now, [string]$today, [switch]$DryRun) {
  if (-not $c.enabled) { return 'idle: scheduling disabled' }
  if ($c.pausedUntil -and $now -lt [datetime]$c.pausedUntil) { return "idle: paused until $($c.pausedUntil) ET" }
  $sch = Get-TsSchedule $now $c
  if (-not $sch) { return 'idle: market closed today' }
  $inSession = $now -ge $sch.Launch.AddSeconds(-30) -and $now -lt $sch.CloseAt
  $procs = @(Get-TsBotProcesses); $windows = @($procs | Where-Object HasWindow)
  $running = $procs.Count -gt 0
  if ($inSession -and -not $s.sessionBegun) {   # also in a dry run (its state is never saved), so the preview matches
    # First check of the session. A manual Start bot before the session (then a stop or close at 8:30) is not a stop
    # "during market hours": forget it, so the scheduled start still happens.
    $s.sessionBegun = $true
    if ($s.launchedAt -and [datetime]$s.launchedAt -lt $sch.Launch.AddSeconds(-30)) {
      $s.seenStartedPid = $null; $s.seenPids = @(); $s.seenSince = $null; $s.startedByScheduler = $false
      if (-not $running) { $s.ownedPid = $null; $s.launchedAt = $null }
    }
  }
  if ($c.overrideDate -eq $today) {
    # Paused for today because you stopped or closed the bot. Starting it again yourself (in Trade Secrets) during the
    # session resumes automation, so the scheduled shutdown applies again. Only on a verified status from one copy.
    $resumed = $false
    if ($inSession -and $windows.Count -eq 1 -and (Get-TsBotInstanceCount $procs) -le 1) { $st0 = Get-TsStatus; $resumed = $st0.Valid -and $st0.Started }
    if (-not $resumed) { return 'idle: manual override for today' }
    if ($DryRun) { return 'dryrun: would resume automation (bot started by hand)' }
    [void](Update-TsConfig { param($x) if ($x.overrideDate -eq $today) { $x.overrideDate = $null } }); $c.overrideDate = $null
    $s.seenStartedPid = [int]$windows[0].Id; $s.startedByScheduler = $false
    Add-TsActivity $s 'ok' 'Bot manually started — automation resumed.'
  }
  $owned = $s.ownedPid -and (@($procs | ForEach-Object Id) -contains [int]$s.ownedPid)

  # ---- during the session (the launch window opens 30 s early to absorb task-start jitter) ----
  if ($inSession) {
    if ($running) {
      # An instance that wasn't there at the last check (reopened by you) starts a new "since" for crash and restart
      # detection, so an earlier restart or crash can't turn your later close into a "recovery".
      if (@($s.seenPids).Count -and -not @($procs | Where-Object { @($s.seenPids) -contains [int]$_.Id }).Count) {
        $s.seenPids = @(); $s.seenSince = $null; if (-not $owned) { $s.launchedAt = $null }
      }
      # Remember every instance seen during the session (also ones you opened), so closing it is recognised as your choice.
      $s.seenPids = @(@($s.seenPids) + @($procs | ForEach-Object { [int]$_.Id }) | Select-Object -Unique)
      if (-not $s.seenSince) { $s.seenSince = $now.ToString('s') }
    }
    if (-not $running) {
      $why = $null
      if ($s.ownedPid -or @($s.seenPids).Count) {
        # It was running today and it is gone: a crash or a PC restart is recovered; anything else is your manual close.
        $since = if ($s.launchedAt) { [datetime]$s.launchedAt } elseif ($s.seenSince) { [datetime]$s.seenSince } else { $now.Date }
        $crash = @(Get-TsCrashLogTimes | Where-Object { (ConvertTo-TsET $_) -gt $since }).Count -gt 0
        $reboot = (Get-TsBootTimeET) -gt $since
        if (-not $crash -and -not $reboot) {
          if ($DryRun) { return 'dryrun: would treat the closed bot as a manual stop' }
          [void](Update-TsConfig { param($x) $x.overrideDate = $today })
          $s.ownedPid = $null; $s.seenPids = @(); $s.seenStartedPid = $null
          Add-TsActivity $s 'info' 'Trade Secrets manually closed — automation paused for today.'
          Send-TsNotifyOnce $s "manual-close-$today" 'paused for today' 'Trade Secrets was closed (not a crash), so it will not be reopened today. Start bot in Trade Secrets Control resumes it.'
          return 'override: bot closed manually'
        }
        # Gone without your doing: Windows recorded a crash of the app, or the PC restarted. The app isn't running, so
        # nothing can be mid-trade; it is opened and started again (bounded by the daily limits).
        $why = if ($crash) { 'after a crash' } else { 'after a PC restart' }
        if (-not $DryRun) {
          $late = $now -ge $sch.LastLaunch
          $then = if ($late) { "It's past the latest automatic start time, so it wasn't restarted." } else { 'The controller will start it again if today''s limits allow.' }
          Add-TsActivityOnce $s "unexpected-$($since.ToString('s'))" 'warn' $(if ($crash) { "Unexpected bot closure — Trade Secrets recorded a crash. $then" } else { "PC restarted during market hours — Trade Secrets wasn't running. $then" })
          if ($crash) { Send-TsNotifyOnce $s "crash-$($since.ToString('s'))" 'closed unexpectedly' "Trade Secrets recorded a crash. $then" }
        }
        $s.seenPids = @(); $s.seenStartedPid = $null
      }
      if ($now -ge $sch.LastLaunch) { return 'idle: past the latest automatic start time' }
      if ([int]$s.launches -ge [int]$c.maxLaunchesPerDay) {
        if (-not $DryRun) { Add-TsActivityOnce $s "launch-limit-$today" 'fail' "Couldn't start: daily launch limit ($($c.maxLaunchesPerDay)) reached." }
        Send-TsNotifyOnce $s "launch-limit-$today" 'not running' 'Daily launch limit reached; the bot is not running. Open Trade Secrets Control.' -DryRun:$DryRun
        return "FAIL: launch limit ($($c.maxLaunchesPerDay)) reached today"
      }
      if ($DryRun) { return "dryrun: would launch$(if ($why) { " $why" }) and press Start" }
      return (Invoke-TsStartStep $c $s $today -Launch -Why $why)
    }
    if ($windows.Count -gt 1) {
      if (-not $DryRun) { Add-TsActivityOnce $s "multi-$today" 'warn' 'More than one Trade Secrets window is open. Close the extra one.' }
      Send-TsNotifyOnce $s "multi-$today" 'two windows open' 'More than one Trade Secrets window is open; automation leaves them alone.' -DryRun:$DryRun
      return 'WARN: more than one bot window; not touching it'
    }
    $st = Get-TsStatus
    if (-not $st.Valid) {
      if (-not $DryRun) { Add-TsActivityOnce $s "status-$today" 'warn' 'Bot status is unavailable, so automation is waiting.' }
      return "WARN: bot running but status not verifiable ($($st.Reason))"
    }
    $pidNow = @($procs | ForEach-Object { [int]$_.Id })
    if (-not $st.Started) {
      # Stopped after it was seen running this session (whoever started it): that's your manual stop. A bot that was
      # never running this session (you only opened Trade Secrets, or an earlier Start failed) is started.
      $wasRunning = ($s.seenStartedPid -and $pidNow -contains [int]$s.seenStartedPid) -or ($owned -and $s.startedByScheduler)
      if ($wasRunning) {
        if ($DryRun) { return 'dryrun: would treat the stopped bot as a manual stop' }
        [void](Update-TsConfig { param($x) $x.overrideDate = $today })
        $s.seenStartedPid = $null; $s.startedByScheduler = $false
        Add-TsActivity $s 'info' 'Bot manually stopped — automation paused for today.'
        Send-TsNotifyOnce $s "manual-stop-$today" 'paused for today' 'The bot was stopped by hand, so it will not be started again today. Start bot in Trade Secrets Control resumes it.'
        return 'override: bot stopped manually'
      }
      if ($now -ge $sch.LastLaunch) {
        if (-not $DryRun) { Add-TsActivityOnce $s "open-late-$today" 'info' "Trade Secrets is open but the bot isn't running, and it's past the latest automatic start time." }
        return 'idle: bot open but not started; past the latest automatic start time'
      }
      if ($DryRun) { return 'dryrun: would press Start' }
      return (Invoke-TsStartStep $c $s $today)
    }
    # Running: remember it, so a later stop is recognised as yours.
    $runPid = if ($windows.Count -eq 1) { [int]$windows[0].Id } else { $pidNow[0] }
    if (-not $DryRun -and -not $s.seenStartedPid -and -not ($owned -and $s.startedByScheduler)) {
      Add-TsActivityOnce $s "already-$today-$runPid" 'ok' 'Bot already running — no action needed.'
    }
    $s.seenStartedPid = $runPid
    if ($c.memoryRestartDuringSession -and $owned -and $st.Idle -and $now -lt $sch.LastLaunch) {
      $rend = Get-TsRenderer
      if ($rend -and $rend.PrivateMB -gt [int]$c.memoryRestartLimitMB -and [int]$s.launches -lt [int]$c.maxLaunchesPerDay -and [int]$s.startAttempts -lt [int]$c.maxStartAttemptsPerDay) {
        if ($DryRun) { return "dryrun: would restart (renderer $($rend.PrivateMB) MB)" }
        Set-TsBusy $s 'restart'
        try { $r1 = Stop-TsBot -Close } finally { $s.busy = $null }
        if (-not $r1.Ok) {
          if ($r1.Pressed -and $r1.Code -ne 'still-started') {
            # Stopped but not closed: not your manual stop. Let the next run start it again (bounded by the attempt limit).
            $s.startedByScheduler = $false; $s.seenStartedPid = $null
            Add-TsActivity $s 'warn' "Memory restart stopped the bot but couldn't close Trade Secrets ($($r1.Message)). It will be started again."
          }
          return "memory restart deferred: $($r1.Message)"
        }
        $s.ownedPid = $null; $s.seenPids = @(); $s.seenStartedPid = $null   # closed by us, not by you
        Add-TsActivity $s 'info' "Restarting the bot to free memory ($($rend.PrivateMB) MB)."
        return (Invoke-TsStartStep $c $s $today -Launch -Why 'to free memory')
      }
    }
    return "ok: running, $($st.Action)"
  }

  # ---- after the session: stop and close the instances that were running when the session ended ----
  if ($now -ge $sch.CloseAt -and $now -lt $sch.GiveUp) {
    if ($null -eq $s.sessionEndPids) {
      # Instances started before the close (a late first run after sleep must not catch an app opened after the close).
      $s.sessionEndPids = @($procs | Where-Object { -not $_.StartTime -or (ConvertTo-TsET $_.StartTime) -lt $sch.Session.Close } | ForEach-Object Id)
    }
    if ($s.closedToday) { return 'idle: closed for today' }
    $targets = @($procs | Where-Object { @($s.sessionEndPids) -contains $_.Id })
    if (-not $targets) { if (@($s.sessionEndPids).Count -gt 0) { $s.closedToday = $true }; return 'idle: nothing to close' }
    if ($procs.Count -gt $targets.Count) { return 'WARN: another Trade Secrets instance was opened after the close; not touching either' }
    if ($DryRun) { return 'dryrun: would stop and close when idle' }
    Set-TsBusy $s 'stop'
    try { $r = Stop-TsBot -Close } finally { $s.busy = $null }
    if ($r.Ok) { $s.closedToday = $true; $s.ownedPid = $null; Add-TsActivity $s 'ok' 'Bot stopped — scheduled shutdown.'; return "after-close: $($r.Message)" }
    switch ($r.Code) {
      'busy' { Add-TsActivityOnce $s "close-wait-$today" 'info' 'The bot is busy after the close; waiting for it to finish before shutting it down.' }
      'status-unavailable' { Add-TsActivityOnce $s "close-status-$today" 'warn' "Couldn't read the bot's status after the close, so it was left open." }
      default { Add-TsActivityOnce $s "close-fail-$today" 'fail' "Couldn't shut down the bot after the close: $($r.Message)." }
    }
    return "after-close: $($r.Message)"
  }
  if ($now -ge $sch.GiveUp -and -not $s.closedToday) {
    # Also covers a PC that slept through the whole shutdown window: anything started before the close is still running.
    $left = if ($null -ne $s.sessionEndPids) { @($procs | Where-Object { @($s.sessionEndPids) -contains $_.Id }) }
            else { @($procs | Where-Object { $_.StartTime -and (ConvertTo-TsET $_.StartTime) -lt $sch.Session.Close }) }
    if ($left) {
      if (-not $DryRun) { Add-TsActivityOnce $s "giveup-$today" 'warn' "The bot wasn't idle by the shutdown deadline, so it was left running." }
      Send-TsNotifyOnce $s "giveup-$today" 'still running' "The bot wasn't idle by the shutdown deadline, so it was left running. Stop it when it's done." -DryRun:$DryRun
      return 'WARN: could not shut down after the session'
    }
  }
  "idle: outside the operating window ($(if ($running) { 'running' } else { 'closed' }))"
}
function Invoke-TsSafeStart($before, [switch]$AllowLaunch) {
  # Start-TsBot, but an unexpected error (UI Automation, WMI) still reports whether the app was launched, so the launch
  # count, ownership and crash detection stay correct.
  try { Start-TsBot -AllowLaunch:$AllowLaunch -AllowPress }
  catch {
    $r = New-TsResult $false 'error' "unexpected error: $($_.Exception.Message)"; $r.Pressed = $true
    $new = @(Get-TsBotProcesses | Where-Object { @($before) -notcontains $_.Id })
    if ($new) { $r.Launched = $true; $r.Pid = ($new | Where-Object HasWindow | Select-Object -First 1).Id; if (-not $r.Pid) { $r.Pid = $new[0].Id } }
    $r
  }
}
function Invoke-TsStartStep($c, $s, [string]$today, [switch]$Launch, [string]$Why) {
  # One bounded launch/Start attempt by the scheduler.
  $canLaunch = $Launch -and [int]$s.launches -lt [int]$c.maxLaunchesPerDay
  if ([int]$s.startAttempts -ge [int]$c.maxStartAttemptsPerDay) {
    Add-TsActivityOnce $s "start-limit-$today" 'fail' "Couldn't start the bot after $($c.maxStartAttemptsPerDay) attempts today."
    Send-TsNotifyOnce $s "start-limit-$today" 'start failed' 'The bot could not be started after several attempts. Open Trade Secrets Control.'
    return "FAIL: Start attempt limit ($($c.maxStartAttemptsPerDay)) reached today"
  }
  $s.startAttempts = [int]$s.startAttempts + 1   # every attempt counts (also a failed launch), so retries always end
  Set-TsBusy $s 'start'
  $before = @(Get-TsBotProcesses | ForEach-Object Id)
  try {
    if ($Launch) { $s.launchedAt = (Get-TsNowET).ToString('s') }
    $r = Invoke-TsSafeStart $before -AllowLaunch:$canLaunch
  } finally { $s.busy = $null }
  if ($r.Launched) { $s.launches = [int]$s.launches + 1 }
  if ($r.Pid -and ($r.Launched -or $s.ownedPid -or $r.Pressed)) { $s.ownedPid = $r.Pid }
  if ($r.Ok) {
    $s.startedByScheduler = $true; if ($r.Pid) { $s.seenStartedPid = [int]$r.Pid }
    Add-TsActivity $s 'ok' $(if ($Why) { "Bot restarted — $Why." } elseif ($r.Code -eq 'already') { 'Bot already running — no action needed.' } else { 'Bot started — scheduled start.' })
  } else {
    $left = [int]$c.maxStartAttemptsPerDay - [int]$s.startAttempts
    Add-TsActivity $s 'fail' "Automatic start failed: $($r.Message).$(if ($left -gt 0) { ' Retrying in 5 minutes.' })"
    if ($left -le 0) { Send-TsNotifyOnce $s "start-limit-$today" 'start failed' "The bot could not be started ($($r.Message))." }
  }
  "launch/start$(if ($Why) { " $Why" }): $($r.Message) [launches $($s.launches), start attempts $($s.startAttempts)]"
}

# ---------- manual actions (control window) ----------
function Invoke-TsManual([ValidateSet('Start', 'Stop', 'StopForce')][string]$Action) {
  # Called with the operation lock held. Returns @{ Code = ok | busy (needs confirmation) | failed; Message }.
  $s = Get-TsState; $today = (Get-TsNowET).ToString('yyyy-MM-dd')
  if ($s.day -ne $today) { Reset-TsDay $s $today }
  if ($Action -eq 'Start') {
    Set-TsBusy $s 'start'
    $before = @(Get-TsBotProcesses | ForEach-Object Id)
    try { $r = Invoke-TsSafeStart $before -AllowLaunch } finally { $s.busy = $null }
    if ($r.Launched) { $s.launches = [int]$s.launches + 1; $s.launchedAt = (Get-TsNowET).ToString('s') }
    if ($r.Ok) {
      $wasPaused = $false; try { $wasPaused = (Get-TsConfig).overrideDate -eq $today } catch { }
      try { [void](Update-TsConfig { param($x) if ($x.overrideDate -eq $today) { $x.overrideDate = $null } }) } catch { Write-TsLog "WARN could not clear today's pause: $($_.Exception.Message)" }
      if ($r.Pid) { $s.ownedPid = $r.Pid; $s.seenStartedPid = [int]$r.Pid; if (-not $s.launchedAt) { $s.launchedAt = (Get-TsNowET).ToString('s') } }
      $s.startedByScheduler = $true
      Add-TsActivity $s 'ok' $(if ($r.Code -eq 'already' -and -not $wasPaused) { 'Bot already running — no action needed.' } elseif ($wasPaused) { 'Bot manually started — automation resumed.' } else { 'Bot manually started.' })
    } else { Add-TsActivity $s 'fail' "Couldn't start the bot: $($r.Message)." }
    Write-TsLog "CONTROL manual start: $($r.Message)"; Save-TsState $s
    return [pscustomobject]@{ Code = $(if ($r.Ok) { 'ok' } else { 'failed' }); Message = $r.Message }
  }
  Set-TsBusy $s 'stop'
  try { $r = Stop-TsBot -Close -Force:($Action -eq 'StopForce') } finally { $s.busy = $null }
  if ($r.Ok) {
    try { [void](Update-TsConfig { param($x) $x.overrideDate = $today }) } catch { Write-TsLog "WARN could not save today's pause: $($_.Exception.Message)" }
    $s.ownedPid = $null; $s.seenPids = @(); $s.seenStartedPid = $null
    Add-TsActivity $s 'ok' 'Bot manually stopped — automation paused for today.'
  } elseif ($r.Code -ne 'busy') {
    $msg = if ($r.Code -eq 'status-unavailable') { "Couldn't read the bot's status, so it wasn't stopped. Stop it in Trade Secrets." } else { "Couldn't stop the bot: $($r.Message)." }
    Add-TsActivity $s 'fail' $msg
  }
  Write-TsLog "CONTROL manual $($Action.ToLower()): $($r.Message)"; Save-TsState $s
  [pscustomobject]@{ Code = $(if ($r.Ok) { 'ok' } elseif ($r.Code -eq 'busy') { 'busy' } else { 'failed' }); Message = $r.Message }
}

# ---------- what the control window shows ----------
function Format-TsTime([datetime]$et, [switch]$Day) {
  $ci = [Globalization.CultureInfo]::GetCultureInfo('en-US')
  $t = $et.ToString('h:mm tt', $ci) + ' ET'
  $local = ConvertTo-TsLocal $et
  if ($local -ne $et) { $t += ' (' + $local.ToString('h:mm tt', $ci) + ' local)' }
  if ($Day) { $t = $et.ToString('ddd', $ci) + ' ' + $t }
  $t
}
function Format-TsDuration([timespan]$d) {
  if ($d.TotalSeconds -lt 60) { return 'less than a minute' }
  if ($d.TotalHours -lt 1) { return '{0} min' -f [math]::Ceiling($d.TotalMinutes) }
  if ($d.TotalHours -lt 24) { return '{0} h {1} min' -f [math]::Floor($d.TotalHours), $d.Minutes }
  '{0} d {1} h' -f [math]::Floor($d.TotalDays), $d.Hours
}
function Get-TsNextOperation($c, $s, [datetime]$now, [bool]$Running) {
  # @{ Kind = start | stop | none; AtET; Label }
  $none = { param($l) @{ Kind = 'none'; AtET = $null; Label = $l } }
  if (-not $c.enabled) { return (& $none 'Automatic scheduling is off') }
  $from = if ($c.pausedUntil -and $now -lt [datetime]$c.pausedUntil) { [datetime]$c.pausedUntil } else { $now }
  for ($i = 0; $i -lt 15; $i++) {
    $d = $now.Date.AddDays($i); $sch = Get-TsSchedule $d $c; if (-not $sch) { continue }
    if ($c.overrideDate -eq $d.ToString('yyyy-MM-dd')) { continue }
    if ($from -lt $sch.Launch) { return @{ Kind = 'start'; AtET = $sch.Launch; Label = 'Next automatic start' } }
    if ($from -lt $sch.CloseAt) {
      if ($Running) { return @{ Kind = 'stop'; AtET = $sch.CloseAt; Label = 'Next automatic stop' } }
      $limited = $s -and $i -eq 0 -and ([int]$s.startAttempts -ge [int]$c.maxStartAttemptsPerDay -or [int]$s.launches -ge [int]$c.maxLaunchesPerDay)
      if ($from -lt $sch.LastLaunch -and -not ($s -and $s.closedToday) -and -not $limited) {
        $tick = $from.Date.AddMinutes([math]::Ceiling(($from - $from.Date).TotalMinutes / 5) * 5)
        return @{ Kind = 'start'; AtET = $tick; Label = 'Next automatic start' }
      }
    }
  }
  & $none 'No trading days in the next two weeks'
}
function Get-TsMarketText($c, [datetime]$now) {
  $ses = Get-TsSession $now $c
  if (-not $ses) { $why = Get-TsClosedReason $now $c; return @{ Text = "Closed today$(if ($why) { " · $why" })"; Tone = 'neutral' } }
  $ci = [Globalization.CultureInfo]::GetCultureInfo('en-US')
  $hours = '{0} – {1} ET' -f $ses.Open.ToString('h:mm tt', $ci), $ses.Close.ToString('h:mm tt', $ci)
  $early = if ($ses.Early) { ' · early close' } else { '' }
  if ($now -lt $ses.Open) { return @{ Text = "Opens later · $hours$early"; Tone = 'neutral' } }
  if ($now -lt $ses.Close) { return @{ Text = "Open now · $hours$early"; Tone = 'ok' } }
  @{ Text = "Closed for the day · $hours$early"; Tone = 'neutral' }
}
function Get-TsMarketStatus($c, [datetime]$now) {
  # The market line at the top of the control window: open or closed, and the next close or open (ET).
  $ci = [Globalization.CultureInfo]::GetCultureInfo('en-US'); $t = { param($d) $d.ToString('h:mm tt', $ci) }
  $ses = Get-TsSession $now $c
  if ($ses -and $now -ge $ses.Open -and $now -lt $ses.Close) {
    return @{ Open = $true; State = 'Open'; Tone = 'ok'; Note = $null; Detail = "Closes $(if ($ses.Early) { 'early ' })at $(& $t $ses.Close) ET" }
  }
  if ($ses -and $now -lt $ses.Open) {
    return @{ Open = $false; State = 'Closed'; Tone = 'neutral'; Note = $(if ($ses.Early) { 'Early close today' }); Detail = "Opens at $(& $t $ses.Open) ET" }
  }
  $note = if (-not $ses) { $why = Get-TsClosedReason $now $c; if ($why -and $why -ne 'Weekend') { $why } }
  for ($i = 1; $i -le 14; $i++) {
    $d = $now.Date.AddDays($i); $n = Get-TsSession $d $c
    if ($n) { return @{ Open = $false; State = 'Closed'; Tone = 'neutral'; Note = $note; Detail = "Opens $(if ($i -eq 1) { 'tomorrow' } else { $d.ToString('ddd', $ci) }) $(& $t $n.Open) ET" } }
  }
  @{ Open = $false; State = 'Closed'; Tone = 'neutral'; Note = $note; Detail = '' }
}
function Get-TsMemoryTip {
  # Plain-English tooltip for the control window's "Memory usage" row. It describes the thresholds and the setting that
  # decide a memory restart (see the restart step in the scheduler); it doesn't change them.
  param([int]$LimitMB, [int]$HighMB, [bool]$RestartOn)
  $mb = { param($n) '{0:N0} MB' -f $n }
  $what = "Memory used by the Trade Secrets page (the web page inside the bot that shows its dashboard), not by the whole app."
  $bands = "Normal below $(& $mb $HighMB), high from $(& $mb $HighMB), over the limit above $(& $mb $LimitMB). The two marks on the bar show these values."
  $restart = if ($RestartOn) {
    "Automatic memory restarts are on: above $(& $mb $LimitMB), a bot started by the schedule is restarted to free memory, only while it's idle (never during an alert or trade), before the ""No starts after"" time and within the daily start limits."
  } else {
    "Automatic memory restarts are off: the daily shutdown clears the memory. You can turn them on in Settings."
  }
  "$what`n`n$bands`n`n$restart"
}
function Get-TsView {
  # Everything the control window shows, as plain data (tone: ok | warn | fail | accent | neutral).
  param($Config, $ConfigError, $State, $Processes, $Status, $Renderer, $Task, [datetime]$Now)
  $c = $Config; $s = $State; $today = $Now.ToString('yyyy-MM-dd')
  $windows = @($Processes | Where-Object HasWindow); $running = @($Processes).Count -gt 0
  $busy = $s -and (Test-TsBusyMarker $s)
  $v = [ordered]@{}

  if ($busy) {
    $v.StatusTitle = $(switch ($s.busy.kind) { 'start' { 'Starting…' } 'restart' { 'Restarting…' } default { 'Stopping…' } }); $v.StatusSub = 'Please wait'; $v.StatusTone = 'accent'
  } elseif (-not $running) {
    $v.StatusTitle = 'Bot offline'; $v.StatusTone = 'neutral'
    $v.StatusSub = if ($c -and $c.overrideDate -eq $today) { 'Stopped for today' } else { 'Trade Secrets is closed' }
  } elseif ($windows.Count -gt 1) {
    $v.StatusTitle = 'Two windows open'; $v.StatusSub = 'Close the extra Trade Secrets window'; $v.StatusTone = 'warn'
  } elseif (-not $Status -or -not $Status.Valid) {
    $v.StatusTitle = 'Status unavailable'; $v.StatusTone = 'warn'
    $v.StatusSub = switch ("$($Status.Reason)") { 'malformed' { 'Unexpected status response from the app' } 'not-owned' { 'Status is coming from another program' } default { "The app is open but isn't answering status checks" } }
  } elseif (-not $Status.Started) {
    $v.StatusTitle = 'Not running'; $v.StatusSub = "Trade Secrets is open, but the bot isn't started"; $v.StatusTone = 'warn'
    $sch0 = if ($c) { Get-TsSchedule $Now $c } else { $null }
    if ($sch0 -and $c.enabled -and $c.overrideDate -ne $today -and -not ($c.pausedUntil -and $Now -lt [datetime]$c.pausedUntil) -and
        $Now -ge $sch0.Launch.AddSeconds(-30) -and $Now -lt $sch0.LastLaunch -and $windows.Count -eq 1 -and
        -not ($s -and ($s.seenStartedPid -or ($s.ownedPid -and $s.startedByScheduler) -or [int]$s.startAttempts -ge [int]$c.maxStartAttemptsPerDay))) {
      $v.StatusSub = 'Trade Secrets is open; the bot will be started at the next check'
    }
  } else {
    $v.StatusTitle = 'Running'; $v.StatusTone = 'ok'
    $v.StatusSub = if ($Status.Idle) { 'Waiting for alerts' } else { $a = $Status.Action; if ($a.Length -gt 44) { $a = $a.Substring(0, 43) + '…' }; "Working · $a" }
  }

  $v.Memory = if ($running -and $Renderer) { '{0:N0} MB' -f $Renderer.PrivateMB } else { '—' }
  $v.MemoryTone = if ($Renderer -and $c -and $Renderer.PrivateMB -gt [int]$c.memoryRestartLimitMB) { 'warn' } else { 'neutral' }

  $v.Banner = $null; $v.BannerTone = 'warn'
  if ($ConfigError) { $v.Scheduling = 'Unavailable'; $v.SchedulingTone = 'fail'; $v.Banner = "Settings can't be used: $ConfigError. Fix config.json in the data folder (see Details)."; $v.BannerTone = 'fail' }
  elseif (-not $c.enabled) { $v.Scheduling = 'Off'; $v.SchedulingTone = 'neutral' }
  elseif ($c.pausedUntil -and $Now -lt [datetime]$c.pausedUntil) {
    $v.Scheduling = 'Paused'; $v.SchedulingTone = 'warn'
    $v.Banner = "Automation paused until $(Format-TsTime ([datetime]$c.pausedUntil) -Day). Resume to re-enable."
  } elseif ($c.overrideDate -eq $today) {
    $v.Scheduling = 'Paused for today'; $v.SchedulingTone = 'warn'
    $nx = Get-TsNextOperation $c $s $Now $false
    $v.Banner = "Paused for today: the bot was stopped or Trade Secrets was closed by hand.$(if ($nx.AtET) { " Automation resumes $(Format-TsTime $nx.AtET -Day)." }) Start bot or Resume schedule resumes it sooner."
  } else { $v.Scheduling = 'On'; $v.SchedulingTone = 'ok' }

  if (-not $ConfigError -and $c.enabled -and -not $v.Banner) {
    if (-not $Task -or -not $Task.Installed) { $v.Banner = "The scheduler isn't installed. Run Setup.cmd in the controller's folder to set it up."; $v.BannerTone = 'fail' }
    elseif ($Task.State -eq 'Disabled') { $v.Banner = 'The scheduler task is disabled in Task Scheduler.'; $v.BannerTone = 'warn' }
    elseif (-not $s.lastRun -or ($Now - [datetime]$s.lastRun).TotalMinutes -gt 15) { $v.Banner = "The scheduler hasn't run in the last 15 minutes."; $v.BannerTone = 'warn' }
  }

  # Trade Secrets open but the bot not started counts as not running: the next check starts it.
  $botOn = $running -and -not ($Status -and $Status.Valid -and -not $Status.Started)
  $next = if ($c -and -not $ConfigError) { Get-TsNextOperation $c $s $Now $botOn } else { @{ Kind = 'none'; AtET = $null; Label = '—' } }
  $v.NextLabel = if ($next.Kind -eq 'none') { 'Next' } else { $next.Label }
  $v.NextValue = if ($next.AtET) { Format-TsTime $next.AtET -Day:($next.AtET.Date -ne $Now.Date) } else { $next.Label }
  $v.NextAtET = $next.AtET

  $m = if ($c -and -not $ConfigError) { Get-TsMarketText $c $Now } else { @{ Text = '—'; Tone = 'neutral' } }
  $v.Market = $m.Text; $v.MarketTone = $m.Tone
  $v.MarketStatus = if ($c -and -not $ConfigError) { Get-TsMarketStatus $c $Now } else { @{ Open = $false; State = 'Unknown'; Tone = 'neutral'; Note = $null; Detail = '' } }
  # Structured market-day facts for the session strip (display only; scheduling decisions don't read these).
  $v.NowET = $Now; $v.NextKind = $next.Kind
  $ses = if ($c -and -not $ConfigError) { Get-TsSession $Now $c } else { $null }
  if ($ses) {
    $v.SessionOpen = $ses.Open; $v.SessionClose = $ses.Close; $v.SessionEarly = [bool]$ses.Early
    $v.AutoStartAt = $Now.Date.Add([timespan]::Parse($c.launchAtET)); $v.AutoStopAt = $ses.Close.AddMinutes([int]$c.closeAfterMinutes)
    $v.GiveUpAt = (Get-TsSchedule $Now $c).GiveUp
  } else { $v.SessionOpen = $null; $v.SessionClose = $null; $v.SessionEarly = $false; $v.AutoStartAt = $null; $v.AutoStopAt = $null; $v.GiveUpAt = $null
    $v.ClosedReason = if ($c -and -not $ConfigError) { Get-TsClosedReason $Now $c } else { $null } }
  $v.MemoryMB = if ($running -and $Renderer) { [int]$Renderer.PrivateMB } else { $null }
  $v.MemoryLimitMB = if ($c) { [int]$c.memoryRestartLimitMB } else { 4000 }

  $last = if ($s) { $s.last } else { $null }
  if ($last) {
    $at = [datetime]$last.at; $ci = [Globalization.CultureInfo]::GetCultureInfo('en-US')
    $when = if ($at.Date -eq $Now.Date) { $at.ToString('h:mm tt', $ci) } elseif ($at.Date -eq $Now.Date.AddDays(-1)) { 'Yesterday ' + $at.ToString('h:mm tt', $ci) } else { $at.ToString('MMM d, h:mm tt', $ci) }
    $v.Last = $last.text; $v.LastWhen = "$when ET"; $v.LastTone = $(switch ($last.outcome) { 'ok' { 'ok' } 'warn' { 'warn' } 'fail' { 'fail' } default { 'neutral' } })
  } else { $v.Last = 'No recent activity'; $v.LastWhen = ''; $v.LastTone = 'neutral' }

  $statusOk = $Status -and $Status.Valid -and $windows.Count -le 1
  $v.CanStart = -not $busy -and -not $ConfigError -and (-not $running -or ($statusOk -and -not $Status.Started))
  $v.CanStop = -not $busy -and $running -and $statusOk
  $v.PauseText = if ($ConfigError) { 'Pause' } elseif (-not $c.enabled) { 'Turn on' } elseif (($c.pausedUntil -and $Now -lt [datetime]$c.pausedUntil) -or $c.overrideDate -eq $today) { 'Resume' } else { 'Pause' }
  $v.CanPause = -not $ConfigError
  [pscustomobject]$v
}
$script:TsUiCache = @{ At = [datetime]::MinValue; Renderer = $null; Task = $null }
function Get-TsUiData([switch]$Fresh) {
  # One read-only snapshot for the control window. Process-tree and task queries refresh every 30 s; the rest every call.
  $now = Get-TsNowET; $cfgErr = $null; $c = $null
  try { $c = Get-TsConfig; $p = @(Test-TsConfig $c); if ($p) { $cfgErr = $p -join '; ' } } catch { $cfgErr = $_.Exception.Message }
  $s = Get-TsState -ReadOnly
  $procs = @(Get-TsBotProcesses)
  $st = if ($procs) { Get-TsStatus } else { $null }
  if ($Fresh -or ((Get-Date) - $TsUiCache.At).TotalSeconds -ge 30) {
    $TsUiCache.Renderer = if ($procs) { Get-TsRenderer } else { $null }
    $TsUiCache.Task = if ($c) { try { Get-TsTaskInfo $c } catch { $null } } else { $null }
    $TsUiCache.At = Get-Date
  }
  if (-not $procs) { $TsUiCache.Renderer = $null }
  $view = Get-TsView -Config $c -ConfigError $cfgErr -State $s -Processes $procs -Status $st -Renderer $TsUiCache.Renderer -Task $TsUiCache.Task -Now $now
  [pscustomobject]@{ Now = $now; Config = $c; ConfigError = $cfgErr; State = $s; Processes = $procs; Status = $st
    Renderer = $TsUiCache.Renderer; Task = $TsUiCache.Task; View = $view; Update = (Get-TsUpdateStatus) }
}
function New-TsTaskDefinition([string]$Dir) {
  # The scheduled task: every 5 minutes anchored at local midnight, so ticks land on :00/:05/:10 and the default
  # 09:10 ET launch, 09:15/09:20 retries and 16:10 ET close happen on time in any time zone whose offset from ET is a
  # whole number of 5-minute steps (all US zones). Interactive logon (the bot is a desktop app), user rights only.
  $ps = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
  $conhost = "$env:WINDIR\System32\conhost.exe"
  # conhost --headless keeps the console hidden (Windows 10 2004+ / Windows 11); older builds get a hidden-window start.
  $headless = [Environment]::OSVersion.Version.Build -ge 19041
  $tickArgs = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Dir\ts-scheduler.ps1`""
  $action = if ($headless) { New-ScheduledTaskAction -Execute $conhost -Argument "--headless `"$ps`" $tickArgs" -WorkingDirectory $Dir }
            else { New-ScheduledTaskAction -Execute $ps -Argument "-WindowStyle Hidden $tickArgs" -WorkingDirectory $Dir }
  $trigger = New-ScheduledTaskTrigger -Once -At ([datetime]::Today) -RepetitionInterval (New-TimeSpan -Minutes 5)
  $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
    -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
  $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
  $uiArgs = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$Dir\TradeSecretsControl.ps1`""
  $shortcut = if ($headless) { @{ Target = $conhost; Arguments = "--headless `"$ps`" $uiArgs" } } else { @{ Target = $ps; Arguments = $uiArgs } }
  [pscustomobject]@{ Action = $action; Trigger = $trigger; Settings = $settings; Principal = $principal; Shortcut = $shortcut }
}
function Get-TsTaskInfo($c) {
  $t = Get-ScheduledTask -TaskPath $c.taskPath -TaskName $c.taskName -ErrorAction SilentlyContinue
  if (-not $t) { return [pscustomobject]@{ Installed = $false } }
  $i = Get-ScheduledTaskInfo -InputObject $t
  [pscustomobject]@{ Installed = $true; State = "$($t.State)"; LastRun = $i.LastRunTime; LastResult = $i.LastTaskResult; NextRun = $i.NextRunTime
    Trigger = "$($t.Triggers[0].StartBoundary) every $($t.Triggers[0].Repetition.Interval)" }
}

# ---------- installations (install.ps1 -Status/-PlanOnly, uninstall.ps1) ----------
# Read-only discovery of controller copies on this PC: scheduled tasks and shortcuts that run one of its scripts.
# TSC_TASK_SCAN_PATH limits the task search to one task folder and TSC_SHORTCUT_DIR replaces the Start menu and desktop
# folders; the tests use both so they never see or change a real installation.
function Get-TsScriptFolder([string]$CommandLine, [string]$Script) {
  # The folder of $Script in a command line, quoted or not; $null if it isn't there.
  $e = [regex]::Escape($Script)
  $m = [regex]::Match($CommandLine, "`"([^`"]+?)\\$e`"|([^\s`"]+?)\\$e(?:\s|$)", 'IgnoreCase')
  if (-not $m.Success) { return $null }
  if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
}
function Get-TsFolderVersion([string]$Dir) {
  $f = Join-Path $Dir 'VERSION'
  if (Test-Path -LiteralPath $f) { ([IO.File]::ReadAllText($f)).Trim() } else { 'unknown (a copy from before 1.0.0, without a VERSION file)' }
}
function Find-TsSchedulerTasks {
  # Every scheduled task whose action runs ts-scheduler.ps1 or TradeSecretsControl.ps1, whatever its folder or launcher.
  $p = @{}; if ($env:TSC_TASK_SCAN_PATH) { $p.TaskPath = $env:TSC_TASK_SCAN_PATH }
  foreach ($t in @(Get-ScheduledTask @p -ErrorAction SilentlyContinue)) {
    foreach ($a in @($t.Actions)) {
      $line = "`"$($a.Execute)`" $($a.Arguments)"
      $dir = Get-TsScriptFolder $line 'ts-scheduler.ps1'; if (-not $dir) { $dir = Get-TsScriptFolder $line 'TradeSecretsControl.ps1' }
      if ($dir) { [pscustomobject]@{ TaskPath = $t.TaskPath; TaskName = $t.TaskName; Folder = $dir; State = "$($t.State)"; Execute = $a.Execute }; break }
    }
  }
}
function Get-TsLinkKey {
  # The per-user "tradesecretscontrol:" link that update notifications open. Installer tests (TSC_SHORTCUT_DIR) skip it.
  if ($env:TSC_LINK_KEY) { return $env:TSC_LINK_KEY }
  if ($env:TSC_SHORTCUT_DIR) { return $null }
  'HKCU:\Software\Classes\tradesecretscontrol'
}
function Get-TsShortcutDirs {
  if ($env:TSC_SHORTCUT_DIR) { return @($env:TSC_SHORTCUT_DIR) }
  @([Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop')) | Where-Object { $_ }
}
function Find-TsShortcuts {
  # Shortcuts in the Start menu (All apps) and desktop folders that open TradeSecretsControl.ps1, whatever their name.
  $sh = New-Object -ComObject WScript.Shell
  foreach ($d in Get-TsShortcutDirs) {
    foreach ($f in @(Get-ChildItem -LiteralPath $d -Filter *.lnk -File -ErrorAction SilentlyContinue)) {
      $w = $sh.CreateShortcut($f.FullName)
      $dir = Get-TsScriptFolder "`"$($w.TargetPath)`" $($w.Arguments)" 'TradeSecretsControl.ps1'
      if ($dir) { [pscustomobject]@{ Path = $f.FullName; Dir = $d; Folder = $dir } }
    }
  }
}
function Test-TsSameFolder([string]$A, [string]$B) {
  if (-not $A -or -not $B) { return $false }
  try { $A = [IO.Path]::GetFullPath($A); $B = [IO.Path]::GetFullPath($B) } catch { }
  $A.TrimEnd('\') -ieq $B.TrimEnd('\')
}
