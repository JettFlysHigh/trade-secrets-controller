# Trade Secrets Controller - automated tests (Windows PowerShell 5.1, no modules or downloads needed).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\run-tests.ps1 [-Filter text] [-SkipUi]
#
# Everything the controller does to the outside world is replaced by mocks below: the bot process list, the status
# endpoint, the window buttons, launching, notifications, crash logs, boot time and the clock. TSC_TEST_MODE=1 also
# makes the real side-effect functions throw, so a missed mock fails the test instead of touching a real app.
# No Trade Secrets installation, brokerage connection or network access is used. Each test gets a fresh temp data folder.
# The real install/uninstall test registers a scheduled task, so it only runs when $env:CI is 'true' (GitHub Actions).
param([string]$Filter, [switch]$SkipUi)
$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot
$Src = Join-Path $Root 'src'
$PsExe = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
$TestRoot = Join-Path ([IO.Path]::GetTempPath()) ('tsc-tests-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory $TestRoot | Out-Null
$env:TSC_TEST_MODE = '1'
$env:TSC_DATA_DIR = Join-Path $TestRoot 'data'
. (Join-Path $Src 'ts-common.ps1')

# Real implementations kept for the tests that check them.
$script:Real = @{
  Launch = ${function:Invoke-TsLaunch}; Press = ${function:Invoke-TsButton}; CloseWin = ${function:Close-TsWindow}; Toast = ${function:Send-TsToast}
  ToEt = ${function:ConvertTo-TsET}; ToLocal = ${function:ConvertTo-TsLocal}
}
$FakeExe = Join-Path $TestRoot 'Trade Secrets.exe'; Set-Content $FakeExe 'not a real program'

# ---------------- mocks ----------------
function Reset-Mock {
  $script:M = @{
    Now = [datetime]'2026-12-07T09:10:05'; Procs = @(); Status = $null; Owner = $null; Table = @(); Crash = @()
    Boot = [datetime]'2026-12-01T08:00:00'; Calls = (New-Object Collections.ArrayList)
    Buttons = @{ 'Start' = $true; 'Stop' = $true; 'Close window' = $true }
    StartWorks = $true; StopWorks = $true; OnSleep = $null; OnLaunch = $null
  }
  Remove-Item (Join-Path $env:TSC_DATA_DIR '*') -Force -ErrorAction SilentlyContinue
}
function Get-TsNowET { $M.Now }
function ConvertTo-TsET([datetime]$local) { $local }     # tests run as if the PC were on Eastern Time
function ConvertTo-TsLocal([datetime]$et) { $et }
function Start-TsSleep([int]$Seconds) {
  $M.Now = $M.Now.AddSeconds($Seconds); [void]$M.Calls.Add("sleep $Seconds")
  if ($M.OnSleep) { $f = $M.OnSleep; $M.OnSleep = $null; & $f }
}
function Get-TsBotProcesses { @($M.Procs) }
function Get-TsProcessTable { @($M.Table) }
function Get-TsStatusRaw { $v = $M.Status; if ($null -eq $v) { throw 'connection refused' }; $v }
function Get-TsStatusOwnerPid { $M.Owner }
function Get-TsCrashLogTimes { @($M.Crash) }
function Get-TsBootTimeET { $M.Boot }
function Invoke-TsLaunch([string]$Exe) {
  [void]$M.Calls.Add('launch')
  if ($M.OnLaunch) { & $M.OnLaunch } else { Set-Bot -Started $false }
}
function Send-TsToast([string]$Title, [string]$Body) { [void]$M.Calls.Add("toast $Title") }
function Test-TsButton([string]$Name) { @($M.Procs | Where-Object HasWindow).Count -eq 1 -and $M.Buttons[$Name] }
function Invoke-TsButton([string]$Name) {
  [void]$M.Calls.Add("press $Name")
  if (@($M.Procs | Where-Object HasWindow).Count -ne 1 -or -not $M.Buttons[$Name]) { return $false }
  switch ($Name) {
    'Start' { if ($M.StartWorks) { $M.Status.started = $true; $M.Status.current_action = $TsIdleAction } }
    'Stop' { if ($M.StopWorks) { $M.Status.started = $false; $M.Status.current_action = 'Stopped' } }
    'Close window' { $M.Procs = @(); $M.Status = $null; $M.Owner = $null }
  }
  $true
}
function Close-TsWindow { [void]$M.Calls.Add('close-window'); $M.Procs = @(); $M.Status = $null; $true }

function Set-Bot([switch]$Off, [bool]$Started = $true, [string]$Action = $TsIdleAction, [int]$Id = 100) {
  if ($Off) { $M.Procs = @(); $M.Status = $null; $M.Owner = $null; return }
  $M.Procs = @([pscustomobject]@{ Id = $Id; Path = $FakeExe; HasWindow = $true; Handle = [IntPtr]1 })
  $M.Owner = $Id
  $M.Status = [pscustomobject]@{ started = $Started; current_action = $Action; log_messages = @('never read') }
}
function New-Env([hashtable]$Cfg = @{}, [hashtable]$State) {
  $c = [ordered]@{ enabled = $true; exePath = $FakeExe }; foreach ($k in $Cfg.Keys) { $c[$k] = $Cfg[$k] }
  Write-TsJson $TsConfigFile ([pscustomobject]$c)
  if ($State) { $s = [ordered]@{ day = $M.Now.ToString('yyyy-MM-dd') }; foreach ($k in $State.Keys) { $s[$k] = $State[$k] }; Write-TsJson $TsStateFile ([pscustomobject]$s) }
}
function Owned([string]$launchedAt = '2026-12-07T09:10:05') { @{ ownedPid = 100; launchedAt = $launchedAt; startedByScheduler = $true; launches = 1; startAttempts = 1 } }
function Tick([string]$At) { $M.Now = [datetime]$At; Invoke-TsTick }
function Count([string]$Like) { @($M.Calls | Where-Object { $_ -like $Like }).Count }
function St { Get-TsState -ReadOnly }

# ---------------- mini framework ----------------
$script:Results = New-Object Collections.ArrayList
function Test([string]$Name, [scriptblock]$Body) {
  if ($Filter -and $Name -notlike "*$Filter*") { return }
  Reset-Mock
  $sw = [Diagnostics.Stopwatch]::StartNew()
  try { & $Body; $ok = $true; $err = $null } catch { $ok = $false; $err = "$($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))" }
  [void]$Results.Add([pscustomobject]@{ Name = $Name; Ok = $ok; Error = $err; Ms = $sw.ElapsedMilliseconds })
  Write-Host ("{0} {1}{2}" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $Name, $(if ($err) { "`n     $err" }))
}
function Should([bool]$Cond, [string]$What) { if (-not $Cond) { throw "expected $What" } }
function ShouldEq($Actual, $Expected, [string]$What) { if ("$Actual" -ne "$Expected") { throw "${What}: expected '$Expected', got '$Actual'" } }
function ShouldLike($Actual, [string]$Pattern, [string]$What) { if ("$Actual" -notlike $Pattern) { throw "${What}: expected like '$Pattern', got '$Actual'" } }
function Run-Child([string]$Code, [hashtable]$EnvVars = @{}) {
  # Runs PowerShell code in a separate process (for locks and concurrency). Returns @{ Out; Code }.
  $f = Join-Path $TestRoot ("child-" + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.ps1')
  Set-Content -LiteralPath $f -Value $Code -Encoding UTF8
  $saved = @{}; foreach ($k in $EnvVars.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $EnvVars[$k]) }
  try { $out = & $PsExe -NoProfile -ExecutionPolicy Bypass -File $f 2>&1; $code = $LASTEXITCODE }
  finally { foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }
  @{ Out = ($out | Out-String).Trim(); Code = $code }
}

# ================= bot process names =================
Test 'bot: official download name, the common rename and the configured file name are all recognized' {
  New-Env @{ exePath = 'X:\Bots\My Renamed Bot.exe' }
  $n = Get-TsBotProcessNames
  Should ($n -contains 'trade-secrets-windows-x64') 'official name'
  Should ($n -contains 'Trade Secrets') 'common rename'
  Should ($n -contains 'My Renamed Bot') 'configured file name'
}

# ================= status validation =================
Test 'status: endpoint unavailable is invalid' {
  Set-Bot; $M.Status = $null
  $s = Get-TsStatus; Should (-not $s.Valid) 'invalid'; ShouldEq $s.Reason 'unavailable' 'reason'; Should (-not $s.Idle) 'not idle'
}
Test 'status: malformed responses are invalid' {
  Set-Bot
  foreach ($bad in @('<html>busy</html>', [pscustomobject]@{ current_action = 'x' }, [pscustomobject]@{ started = 'true'; current_action = 'x' },
                    [pscustomobject]@{ started = $true; current_action = 5 })) {
    $M.Status = $bad; $s = Get-TsStatus; Should (-not $s.Valid) "invalid for $($bad | ConvertTo-Json -Compress)"; ShouldEq $s.Reason 'malformed' 'reason'
  }
}
Test 'status: a listener outside the bot process tree is rejected' {
  Set-Bot; $M.Owner = 999
  $s = Get-TsStatus; Should (-not $s.Valid) 'invalid'; ShouldEq $s.Reason 'not-owned' 'reason'
  $M.Owner = $null; ShouldEq (Get-TsStatus).Reason 'not-owned' 'no listener'
}
Test 'status: a listener in a child process of the bot is accepted' {
  Set-Bot; $M.Owner = 300; $M.Table = @([pscustomobject]@{ Id = 300; ParentId = 100; Name = 'helper.exe'; CommandLine = '' })
  $s = Get-TsStatus; Should $s.Valid 'valid'; Should $s.Idle 'idle'; ShouldEq $s.Started $true 'started'
}
Test 'status: only started and current_action are read' {
  Set-Bot; $s = Get-TsStatus
  ShouldEq (($s.psobject.Properties.Name | Sort-Object) -join ',') 'Action,Idle,Reason,Started,Valid' 'fields'
  Should (($s | ConvertTo-Json) -notmatch 'never read') 'log_messages not copied'
}
Test 'renderer: only --type=renderer descendants of the bot are measured' {
  Set-Bot
  $M.Table = @(
    [pscustomobject]@{ Id = 200; ParentId = 100; Name = 'msedgewebview2.exe'; CommandLine = 'msedgewebview2.exe --embedded-browser-webview=1' }
    [pscustomobject]@{ Id = $PID; ParentId = 200; Name = 'msedgewebview2.exe'; CommandLine = 'msedgewebview2.exe --type=renderer --x' }
    [pscustomobject]@{ Id = 201; ParentId = 200; Name = 'msedgewebview2.exe'; CommandLine = 'msedgewebview2.exe --type=gpu-process' }
    [pscustomobject]@{ Id = 202; ParentId = 1; Name = 'msedgewebview2.exe'; CommandLine = 'msedgewebview2.exe --type=renderer' })
  $r = Get-TsRenderer; ShouldEq $r.Id $PID 'renderer id'; ShouldEq $r.Count 1 'renderer count'; Should ($r.PrivateMB -gt 0 -and $r.WorkingSetMB -gt 0) 'sizes'
}

# ================= Stop safety =================
Test 'stop: nothing happens when status is unavailable' {
  Set-Bot; $M.Status = $null
  $r = Stop-TsBot -Close; ShouldEq $r.Code 'status-unavailable' 'code'; ShouldEq (Count 'press*') 0 'presses'
  $r = Stop-TsBot -Close -Force; ShouldEq $r.Code 'status-unavailable' 'forced code'; ShouldEq (Count 'press*') 0 'forced presses'
}
Test 'stop: refuses while the bot is busy' {
  Set-Bot -Action 'Placing order'
  $r = Stop-TsBot -Close; ShouldEq $r.Code 'busy' 'code'; ShouldEq (Count 'press*') 0 'presses'
}
Test 'stop: an alert between the two idle reads cancels the stop' {
  Set-Bot; $M.OnSleep = { $M.Status.current_action = 'Placing order' }
  $r = Stop-TsBot -Close; ShouldEq $r.Code 'busy' 'code'; ShouldEq (Count 'press*') 0 'presses'
}
Test 'stop: status lost between the two idle reads cancels the stop' {
  Set-Bot; $M.OnSleep = { $M.Status = $null }
  $r = Stop-TsBot -Close; ShouldEq $r.Code 'status-unavailable' 'code'; ShouldEq (Count 'press*') 0 'presses'
}
Test 'stop: idle twice -> Stop, verified stopped, then closed' {
  Set-Bot
  $r = Stop-TsBot -Close; Should $r.Ok 'ok'; ShouldEq $r.Code 'closed' 'code'
  ShouldEq (Count 'press Stop') 1 'Stop presses'; ShouldEq (Count 'press Close window') 1 'close presses'
}
Test 'stop: never closes when the bot still reports started' {
  Set-Bot; $M.StopWorks = $false
  $r = Stop-TsBot -Close; ShouldEq $r.Code 'still-started' 'code'; ShouldEq (Count 'press Close window') 0 'close presses'
}
Test 'stop: -Force stops a busy bot (confirmed manual stop only)' {
  Set-Bot -Action 'Placing order'
  $r = Stop-TsBot -Force; Should $r.Ok 'ok'; ShouldEq (Count 'press Stop') 1 'Stop presses'; ShouldEq (Count 'press Close window') 0 'no close'
}
Test 'stop: refuses with two windows open' {
  Set-Bot; $M.Procs = @($M.Procs) + [pscustomobject]@{ Id = 101; Path = $FakeExe; HasWindow = $true; Handle = [IntPtr]2 }
  $r = Stop-TsBot -Close; ShouldEq $r.Code 'multiple-windows' 'code'; ShouldEq (Count 'press*') 0 'presses'
}

# ================= scheduler: launch and Start =================
Test 'tick: 09:10 launches, presses Start and verifies' {
  New-Env; Set-Bot -Off
  $r = Tick '2026-12-07T09:10:04'; ShouldLike $r '*started (verified)*' 'result'
  $s = St; ShouldEq $s.launches 1 'launches'; ShouldEq $s.startAttempts 1 'attempts'; ShouldEq $s.ownedPid 100 'owned'
  Should $s.startedByScheduler 'startedByScheduler'; ShouldEq $s.last.text 'Started automatically.' 'activity'
  ShouldEq (Count 'launch') 1 'launch calls'
}
Test 'tick: 09:05 waits; a slightly early 09:09:40 tick launches' {
  New-Env; Set-Bot -Off
  ShouldLike (Tick '2026-12-07T09:05:02') 'idle: outside*' '09:05'; ShouldEq (Count 'launch') 0 'no launch at 09:05'
  ShouldLike (Tick '2026-12-07T09:09:40') 'launch/start*' '09:09:40'
}
Test 'tick: Start retries are bounded (09:10, 09:15, 09:20, then stop)' {
  New-Env; Set-Bot -Off; $M.StartWorks = $false
  ShouldLike (Tick '2026-12-07T09:10:03') '*never reported started*' '09:10'
  ShouldLike (Tick '2026-12-07T09:15:03') '*never reported started*' '09:15'
  ShouldLike (Tick '2026-12-07T09:20:03') '*start attempts 3*' '09:20'
  ShouldLike (Tick '2026-12-07T09:25:03') 'FAIL: Start attempt limit*' '09:25'
  ShouldLike (Tick '2026-12-07T09:30:03') 'FAIL: Start attempt limit*' '09:30'
  ShouldEq (Count 'press Start') 3 'Start presses'; ShouldEq (Count 'launch') 1 'launches'; ShouldEq (Count 'toast*') 1 'one notification'
}
Test 'tick: a failing launch is also bounded (no endless retries)' {
  New-Env @{ exePath = (Join-Path $TestRoot 'missing.exe') }; Set-Bot -Off
  foreach ($t in '09:10', '09:15', '09:20') { ShouldLike (Tick "2026-12-07T$($t):03") '*not found*' $t }
  ShouldLike (Tick '2026-12-07T09:25:03') 'FAIL: Start attempt limit*' '09:25'
  ShouldEq (Count 'launch') 0 'launch calls'; ShouldEq (Count 'toast*') 1 'one notification'
}
Test 'tick: launch limit is separate and notifies once' {
  New-Env -State @{ launches = 3 }; Set-Bot -Off
  ShouldLike (Tick '2026-12-07T10:00:03') 'FAIL: launch limit*' '1st'; ShouldLike (Tick '2026-12-07T10:05:03') 'FAIL: launch limit*' '2nd'
  ShouldEq (Count 'launch') 0 'launch calls'; ShouldEq (Count 'toast*') 1 'one notification'
}
Test 'tick: no automatic launch after the latest start time' {
  New-Env; Set-Bot -Off
  ShouldEq (Tick '2026-12-07T15:35:03') 'idle: past the latest automatic start time' 'result'; ShouldEq (Count 'launch') 0 'launch'
}
Test 'tick: weekends and holidays do nothing' {
  New-Env; Set-Bot -Off
  ShouldEq (Tick '2026-12-25T09:10:03') 'idle: market closed today' 'Christmas'
  ShouldEq (Tick '2026-12-05T09:10:03') 'idle: market closed today' 'Saturday'
}
Test 'tick: disabled and paused do nothing; pause ends on time' {
  New-Env @{ enabled = $false }; Set-Bot -Off
  ShouldEq (Tick '2026-12-07T09:10:03') 'idle: scheduling disabled' 'disabled'
  New-Env @{ pausedUntil = '2026-12-07T12:00:00' }
  ShouldLike (Tick '2026-12-07T11:00:03') 'idle: paused*' 'paused'; ShouldEq (Count 'launch') 0 'no launch while paused'
  ShouldLike (Tick '2026-12-07T12:00:03') 'launch/start*' 'after pause'
}

# ================= overrides, crashes, manual instances =================
Test 'override: bot closed by hand (no crash) pauses today only' {
  New-Env -State (Owned); Set-Bot -Off
  ShouldEq (Tick '2026-12-07T11:00:03') 'override: bot closed manually' 'result'
  ShouldEq (Get-TsConfig).overrideDate '2026-12-07' 'overrideDate'
  ShouldEq (Tick '2026-12-07T11:05:03') 'idle: manual override for today' 'next tick'
  ShouldEq (Count 'launch') 0 'no launch today'
  ShouldLike (Tick '2026-12-08T09:10:03') 'launch/start*' 'next day'
}
Test 'crash: a crash log newer than the launch is recovered' {
  New-Env -State (Owned); Set-Bot -Off; $M.Crash = @([datetime]'2026-12-07T10:58:00')
  ShouldLike (Tick '2026-12-07T11:00:03') 'launch/start after a crash*' 'result'
  ShouldEq (St).last.text 'Restarted automatically after a crash.' 'activity'
}
Test 'crash: a stale crash log (before the launch) is ignored' {
  New-Env -State (Owned); Set-Bot -Off; $M.Crash = @([datetime]'2026-12-04T13:00:00', [datetime]'2026-12-07T08:00:00')
  ShouldEq (Tick '2026-12-07T11:00:03') 'override: bot closed manually' 'result'
}
Test 'reboot: a PC restart after the launch is recovered' {
  New-Env -State (Owned); Set-Bot -Off; $M.Boot = [datetime]'2026-12-07T10:30:00'
  ShouldLike (Tick '2026-12-07T11:00:03') 'launch/start after a PC restart*' 'result'
}
Test 'override: bot stopped inside the app pauses today' {
  New-Env -State (Owned); Set-Bot -Started $false
  ShouldEq (Tick '2026-12-07T11:00:03') 'override: bot stopped manually' 'result'; ShouldEq (Count 'press*') 0 'presses'
  ShouldEq (Get-TsConfig).overrideDate '2026-12-07' 'overrideDate'
}
Test 'manual instance: an app opened by hand is left alone' {
  New-Env; Set-Bot -Started $false
  ShouldLike (Tick '2026-12-07T10:00:03') 'idle: bot open but not started*' 'result'
  ShouldEq (Count 'press*') 0 'presses'; ShouldEq (Count 'launch') 0 'launch'
  Set-Bot; ShouldLike (Tick '2026-12-07T10:05:03') 'ok: running*' 'started by hand'
}
Test 'duplicates: two windows are never touched' {
  New-Env -State (Owned); Set-Bot; $M.Procs = @($M.Procs) + [pscustomobject]@{ Id = 101; Path = $FakeExe; HasWindow = $true; Handle = [IntPtr]2 }
  ShouldLike (Tick '2026-12-07T11:00:03') 'WARN: more than one*' 'result'; ShouldEq (Count 'press*') 0 'presses'
}
Test 'status unavailable while running: automation waits' {
  New-Env -State (Owned); Set-Bot; $M.Status = $null
  ShouldLike (Tick '2026-12-07T11:00:03') 'WARN: bot running but status not verifiable*' 'result'; ShouldEq (Count 'press*') 0 'presses'
  ShouldEq (Get-TsConfig).overrideDate '' 'no override from an unknown state'
}
Test 'memory restart is off by default' {
  New-Env -State (Owned); Set-Bot
  $M.Table = @([pscustomobject]@{ Id = $PID; ParentId = 100; Name = 'msedgewebview2.exe'; CommandLine = 'x --type=renderer' })
  Write-TsJson $TsConfigFile ([pscustomobject]@{ enabled = $true; exePath = $FakeExe; memoryRestartLimitMB = 1 })
  ShouldLike (Tick '2026-12-07T11:00:03') 'ok: running*' 'result'; ShouldEq (Count 'press*') 0 'presses'
}
Test 'memory restart (opt-in) restarts an idle owned bot' {
  New-Env @{ memoryRestartDuringSession = $true; memoryRestartLimitMB = 1 } -State (Owned); Set-Bot
  $M.Table = @([pscustomobject]@{ Id = $PID; ParentId = 100; Name = 'msedgewebview2.exe'; CommandLine = 'x --type=renderer' })
  ShouldLike (Tick '2026-12-07T11:00:03') 'launch/start to free memory*' 'result'
  ShouldEq (Count 'press Stop') 1 'Stop'; ShouldEq (Count 'launch') 1 'relaunch'; ShouldEq (St).launches 2 'launches'
}

Test 'override: closing an app you opened yourself also pauses today' {
  New-Env; Set-Bot
  ShouldLike (Tick '2026-12-07T10:00:03') 'ok: running*' 'seen running'
  Set-Bot -Off; ShouldEq (Tick '2026-12-07T10:05:03') 'override: bot closed manually' 'closed by you'
  ShouldEq (Count 'launch') 0 'not relaunched'
}
Test 'memory restart is skipped when no start attempts are left' {
  New-Env @{ memoryRestartDuringSession = $true; memoryRestartLimitMB = 1 } -State (@{ ownedPid = 100; launchedAt = '2026-12-07T09:10:05'; startedByScheduler = $true; launches = 1; startAttempts = 3 }); Set-Bot
  $M.Table = @([pscustomobject]@{ Id = $PID; ParentId = 100; Name = 'msedgewebview2.exe'; CommandLine = 'x --type=renderer' })
  ShouldLike (Tick '2026-12-07T11:00:03') 'ok: running*' 'result'; ShouldEq (Count 'press*') 0 'presses'
}
Test 'memory restart that stops but cannot close is not treated as a manual stop' {
  New-Env @{ memoryRestartDuringSession = $true; memoryRestartLimitMB = 1 } -State (Owned); Set-Bot; $M.Buttons['Close window'] = $false
  $M.Table = @([pscustomobject]@{ Id = $PID; ParentId = 100; Name = 'msedgewebview2.exe'; CommandLine = 'x --type=renderer' })
  function Close-TsWindow { [void]$M.Calls.Add('close-window'); $true }   # window refuses to close
  ShouldLike (Tick '2026-12-07T11:00:03') 'memory restart deferred*' 'deferred'
  ShouldLike (Tick '2026-12-07T11:05:03') 'launch/start*' 'next run starts it again'; ShouldEq (Get-TsConfig).overrideDate '' 'no override'
}
Test 'an unexpected error after launching keeps ownership and the launch count' {
  New-Env; Set-Bot -Off
  function Test-TsButton([string]$Name) { throw 'UI Automation failure' }
  ShouldLike (Tick '2026-12-07T09:10:03') '*unexpected error*' 'result'
  $s = St; ShouldEq $s.launches 1 'launch counted'; ShouldEq $s.ownedPid 100 'owned'
}
Test 'close: a late first run does not catch an app opened after the close' {
  New-Env -State (Owned); Set-Bot
  $M.Procs = @([pscustomobject]@{ Id = 200; Path = $FakeExe; HasWindow = $true; Handle = [IntPtr]1; StartTime = [datetime]'2026-12-07T16:12:00' })
  ShouldEq (Tick '2026-12-07T16:15:03') 'idle: nothing to close' 'result'; ShouldEq (Count 'press*') 0 'presses'
}
Test 'close: a PC that slept through the shutdown window still notifies' {
  New-Env -State (Owned); Set-Bot
  $M.Procs = @([pscustomobject]@{ Id = 100; Path = $FakeExe; HasWindow = $true; Handle = [IntPtr]1; StartTime = [datetime]'2026-12-07T09:10:00' })
  ShouldLike (Tick '2026-12-07T19:30:03') 'WARN: could not shut down*' 'result'; ShouldEq (Count 'toast*') 1 'notified'
}
Test 'config: cutoff, pause and override values are validated' {
  foreach ($bad in @(@{ closeAfterMinutes = 180 }, @{ closeGiveUpAtET = '15:00' }, @{ pausedUntil = 'tomorrow-ish' }, @{ overrideDate = '7 Dec' })) {
    $c = ConvertTo-TsConfig ([pscustomobject]$bad); Should (@(Test-TsConfig $c).Count -gt 0) "rejects $($bad | ConvertTo-Json -Compress)"
  }
}
Test 'state: a temporarily locked state file is not wiped' {
  New-Env -State @{ launches = 2 }
  $fs = [IO.File]::Open($TsStateFile, 'Open', 'Read', 'None')
  try { $threw = $false; try { [void](Get-TsState) } catch { $threw = $true }; Should $threw 'reports the error' } finally { $fs.Dispose() }
  ShouldEq (St).launches 2 'counters kept'; Should (-not (Test-Path "$TsStateFile.bad")) 'no backup'
}
Test 'view: no next automatic start once today''s limits are used up' {
  $c = ConvertTo-TsConfig ([pscustomobject]@{ enabled = $true }); $st = [pscustomobject](New-TsState); $st.startAttempts = 3
  ShouldEq (Get-TsNextOperation $c $st ([datetime]'2026-12-07T10:42') $false).AtET.ToString('s') '2026-12-08T09:10:00' 'tomorrow'
}

# ================= after the close =================
Test 'close: 16:10 stops and closes an idle bot, once' {
  New-Env -State (Owned); Set-Bot
  ShouldEq (Tick '2026-12-07T16:05:03') 'ok: running, Waiting for Monitor Alerts' '16:05'
  ShouldEq (Tick '2026-12-07T16:10:03') 'after-close: stopped and closed (verified)' '16:10'
  ShouldEq (Tick '2026-12-07T16:15:03') 'idle: closed for today' '16:15'
  ShouldEq (Count 'press Stop') 1 'Stop'; ShouldEq (Count 'press Close window') 1 'close'; ShouldEq (St).last.text 'Shut down after the close.' 'activity'
}
Test 'close: waits while busy and gives up at 19:00 with one notification' {
  New-Env -State (Owned); Set-Bot -Action 'Placing order'
  ShouldLike (Tick '2026-12-07T16:10:03') 'after-close: busy*' '16:10'; ShouldLike (Tick '2026-12-07T16:15:03') 'after-close: busy*' '16:15'
  ShouldEq (Count 'press*') 0 'presses'
  ShouldLike (Tick '2026-12-07T19:00:03') 'WARN: could not shut down*' '19:00'; [void](Tick '2026-12-07T19:05:03')
  ShouldEq (Count 'toast*') 1 'one notification'
}
Test 'close: an app opened after the close is not touched' {
  New-Env; Set-Bot -Off
  ShouldEq (Tick '2026-12-07T16:10:03') 'idle: nothing to close' '16:10'
  Set-Bot -Id 200; ShouldEq (Tick '2026-12-07T16:15:03') 'idle: nothing to close' '16:15'; ShouldEq (Count 'press*') 0 'presses'
}
Test 'close: a second instance opened after the close blocks automation' {
  New-Env -State (Owned); Set-Bot -Action 'Placing order'
  [void](Tick '2026-12-07T16:10:03')
  $M.Procs = @($M.Procs) + [pscustomobject]@{ Id = 200; Path = $FakeExe; HasWindow = $false; Handle = [IntPtr]0 }
  ShouldLike (Tick '2026-12-07T16:15:03') 'WARN: another Trade Secrets instance*' 'result'; ShouldEq (Count 'press*') 0 'presses'
}
Test 'close: early-close day stops at 13:10' {
  $M.Now = [datetime]'2026-11-27T09:10:05'; New-Env -State (Owned '2026-11-27T09:10:05'); Set-Bot
  ShouldLike (Tick '2026-11-27T13:05:03') 'ok: running*' '13:05'
  ShouldEq (Tick '2026-11-27T13:10:03') 'after-close: stopped and closed (verified)' '13:10'
}

# ================= manual actions =================
Test 'manual: Stop when busy asks for confirmation and changes nothing' {
  New-Env; Set-Bot -Action 'Placing order'
  $r = Invoke-TsManual 'Stop'; ShouldEq $r.Code 'busy' 'code'; ShouldEq (Count 'press*') 0 'presses'; ShouldEq (Get-TsConfig).overrideDate '' 'no override'
}
Test 'manual: Stop with unknown status fails safe' {
  New-Env; Set-Bot; $M.Status = $null
  $r = Invoke-TsManual 'StopForce'; ShouldEq $r.Code 'failed' 'code'; ShouldEq (Count 'press*') 0 'presses'
  ShouldLike (St).last.text "Couldn't read the bot's status*" 'activity'
}
Test 'manual: Stop pauses today; Start clears the pause' {
  New-Env; Set-Bot
  ShouldEq (Invoke-TsManual 'Stop').Code 'ok' 'stop'; ShouldEq (Get-TsConfig).overrideDate '2026-12-07' 'override set'
  ShouldEq (St).last.text 'Bot stopped. Automation paused for today.' 'activity'
  ShouldEq (Invoke-TsManual 'Start').Code 'ok' 'start'; ShouldEq (Get-TsConfig).overrideDate '' 'override cleared'
}

# ================= dry run and test mode =================
Test 'dry run reads only: no actions, notifications, log or file changes' {
  New-Env -State @{ launches = 0 }; Set-Bot -Off
  $before = @([IO.File]::ReadAllBytes($TsConfigFile), [IO.File]::ReadAllBytes($TsStateFile)) | ForEach-Object { [Convert]::ToBase64String($_) }
  $M.Now = [datetime]'2026-12-07T09:10:03'
  ShouldEq (Invoke-TsTick -DryRun) 'dryrun: would launch and press Start' 'result'
  $after = @([IO.File]::ReadAllBytes($TsConfigFile), [IO.File]::ReadAllBytes($TsStateFile)) | ForEach-Object { [Convert]::ToBase64String($_) }
  ShouldEq ($after -join '') ($before -join '') 'files unchanged'; ShouldEq $M.Calls.Count 0 'calls'
  Should (-not (Test-Path (Join-Path $TsRoot 'controller.log'))) 'no log'
  New-Env -State (Owned); Set-Bot -Off; $M.Now = [datetime]'2026-12-07T11:00:03'
  ShouldLike (Invoke-TsTick -DryRun) 'dryrun: would treat*' 'override dry run'; ShouldEq (Get-TsConfig).overrideDate '' 'no override written'
}
Test 'dry run with a corrupt state file does not create a backup' {
  New-Env; Set-Content $TsStateFile '{ not json'
  [void](Invoke-TsTick -DryRun); Should (-not (Test-Path "$TsStateFile.bad")) 'no .bad'
}
Test 'test mode: the real side-effect functions refuse to run' {
  foreach ($k in 'Launch', 'Press', 'CloseWin', 'Toast') {
    $threw = $false; try { & $Real[$k] 'x' 'y' } catch { $threw = $_.Exception.Message -like 'blocked in test mode*' }
    Should $threw "$k blocked"
  }
}

# ================= config and state files =================
Test 'config: defaults are safe' {
  $c = ConvertTo-TsConfig $null
  ShouldEq $c.enabled $false 'enabled'; ShouldEq $c.memoryRestartDuringSession $false 'memory restart'
  ShouldEq "$($c.launchAtET) $($c.closeAfterMinutes) $($c.maxStartAttemptsPerDay) $($c.maxLaunchesPerDay)" '09:10 10 3 3' 'times and limits'
  ShouldEq @(Test-TsConfig $c).Count 0 'valid'
}
Test 'config: 1.x renderLimitMB migrates' {
  $c = ConvertTo-TsConfig ([pscustomobject]@{ renderLimitMB = 5000 })
  ShouldEq $c.memoryRestartLimitMB 5000 'migrated'; Should (-not ($c.psobject.Properties.Name -contains 'renderLimitMB')) 'old key dropped'
}
Test 'config: invalid values are rejected and the file is kept' {
  foreach ($bad in @(@{ launchAtET = '9:10' }, @{ enabled = 'yes' }, @{ launchAtET = '16:00' }, @{ maxStartAttemptsPerDay = -1 }, @{ extraHolidays = @('12/25/2026') })) {
    $c = ConvertTo-TsConfig ([pscustomobject]$bad); Should (@(Test-TsConfig $c).Count -gt 0) "rejects $($bad | ConvertTo-Json -Compress)"
  }
  New-Env; $before = Get-Content $TsConfigFile -Raw
  $threw = $false; try { [void](Update-TsConfig { param($c) $c.launchAtET = 'soon' }) } catch { $threw = $true }
  Should $threw 'update throws'; ShouldEq (Get-Content $TsConfigFile -Raw) $before 'file unchanged'
}
Test 'config: unreadable settings stop the scheduler safely' {
  Set-Content $TsConfigFile 'not json{'; Set-Bot -Off
  ShouldLike (Tick '2026-12-07T09:10:03') 'error: settings unreadable*' 'result'; ShouldEq (Count 'launch') 0 'launch'
}
Test 'state: a corrupt state file is backed up and replaced' {
  New-Env; Set-Content $TsStateFile '{ not json'
  $s = Get-TsState; ShouldEq $s.launches 0 'fresh'; Should (Test-Path "$TsStateFile.bad") 'backup kept'
}
Test 'files: atomic writes leave no temp files' {
  1..5 | ForEach-Object { Write-TsJson $TsConfigFile ([pscustomobject]@{ n = $_ }) }
  ShouldEq (Read-TsJson $TsConfigFile).n 5 'last write'; ShouldEq @(Get-ChildItem $TsRoot -Filter '*.tmp').Count 0 'temp files'
}
Test 'files: concurrent settings updates from two processes are not lost' {
  New-Env @{ closeAfterMinutes = 0 }
  $code = ". '$Src\ts-common.ps1'; 1..40 | ForEach-Object { [void](Update-TsConfig { param(`$c) `$c.closeAfterMinutes = [int]`$c.closeAfterMinutes + 1 }) }"
  $f = Join-Path $TestRoot 'inc.ps1'; Set-Content $f $code
  $p = 1..2 | ForEach-Object { Start-Process $PsExe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$f`"" -PassThru -WindowStyle Hidden }
  $p | ForEach-Object { $_.WaitForExit(120000) | Out-Null }
  ShouldEq (Get-TsConfig).closeAfterMinutes 80 'increments'
}

# ================= locks =================
Test 'lock: one operation at a time, scoped to the data folder' {
  $l = Enter-TsLock 'operation'; Should ($null -ne $l) 'acquired'
  try {
    $probe = ". '$Src\ts-common.ps1'; if (`$m = Enter-TsLock 'operation') { 'free'; Exit-TsLock `$m } else { 'held' }"
    ShouldEq (Run-Child $probe).Out 'held' 'same folder'
    ShouldEq (Run-Child $probe @{ TSC_DATA_DIR = (Join-Path $TestRoot 'other') }).Out 'free' 'other folder'
    New-Env; Set-Bot -Off
    $r = Run-Child "& '$Src\ts-scheduler.ps1'"; ShouldEq $r.Code 0 'tick exits quietly'; Should (-not (Test-Path $TsStateFile)) 'tick did nothing'
  } finally { Exit-TsLock $l }
  ShouldEq (Run-Child $probe).Out 'free' 'released'
}

# ================= calendar =================
Test 'calendar: NYSE holidays 2026 and 2027' {
  ShouldEq ((Get-TsHolidays 2026) -join ',') '2026-01-01,2026-01-19,2026-02-16,2026-04-03,2026-05-25,2026-06-19,2026-07-03,2026-09-07,2026-11-26,2026-12-25' '2026'
  ShouldEq ((Get-TsHolidays 2027) -join ',') '2027-01-01,2027-01-18,2027-02-15,2027-03-26,2027-05-31,2027-06-18,2027-07-05,2027-09-06,2027-11-25,2027-12-24' '2027'
  Should ($null -ne (Get-TsSession ([datetime]'2027-12-31') (ConvertTo-TsConfig $null))) 'Dec 31 2027 trades (Saturday New Year is not observed)'
}
Test 'calendar: early closes and extra dates' {
  $c = ConvertTo-TsConfig $null
  foreach ($d in '2026-11-27', '2026-12-24', '2027-11-26') { Should (Get-TsSession ([datetime]$d) $c).Early "$d early" }
  Should (-not (Get-TsSession ([datetime]'2026-12-23') $c).Early) 'normal day'
  $sch = Get-TsSchedule ([datetime]'2026-11-27') $c
  ShouldEq "$($sch.CloseAt.ToString('HH:mm')) $($sch.LastLaunch.ToString('HH:mm'))" '13:10 12:30' 'early-close schedule'
  $c = ConvertTo-TsConfig ([pscustomobject]@{ extraHolidays = @('2026-12-28'); extraEarlyCloses = @('2026-12-29') })
  Should ($null -eq (Get-TsSession ([datetime]'2026-12-28') $c)) 'extra holiday'; Should (Get-TsSession ([datetime]'2026-12-29') $c).Early 'extra early close'
}
Test 'calendar: Eastern daylight saving changes' {
  ShouldEq $TsEt.GetUtcOffset([datetime]'2026-03-06T12:00').TotalHours -5 'EST before'
  ShouldEq $TsEt.GetUtcOffset([datetime]'2026-03-09T12:00').TotalHours -4 'EDT after'
  ShouldEq $TsEt.GetUtcOffset([datetime]'2026-11-02T12:00').TotalHours -5 'EST again'
  $c = ConvertTo-TsConfig $null
  ShouldEq (Get-TsSchedule ([datetime]'2026-03-09') $c).Launch.ToString('HH:mm') '09:10' 'launch stays 09:10 ET'
  foreach ($t in '2026-03-09T09:10', '2026-11-02T16:10') {
    $et = [datetime]$t; ShouldEq (& $Real.ToEt (& $Real.ToLocal $et)) $et "round trip $t"
  }
}

# ================= what the window shows =================
function View([hashtable]$Cfg = @{}, $State, $Procs = @(), $Status, $Renderer, $Task = [pscustomobject]@{ Installed = $true; State = 'Ready' }, [string]$Now = '2026-12-07T10:42:00', $ConfigError) {
  $h = @{ enabled = $true }; foreach ($k in $Cfg.Keys) { $h[$k] = $Cfg[$k] }; $c = ConvertTo-TsConfig ([pscustomobject]$h)
  if (-not $State) { $State = [pscustomobject](New-TsState); $State.lastRun = $Now }
  Get-TsView -Config $c -ConfigError $ConfigError -State $State -Processes $Procs -Status $Status -Renderer $Renderer -Task $Task -Now ([datetime]$Now)
}
function P([int]$n = 1) { @(1..$n | ForEach-Object { [pscustomobject]@{ Id = 100 + $_; HasWindow = $true } }) }
function S([bool]$Valid = $true, $Started = $true, [string]$Action = $TsIdleAction, [string]$Reason) {
  [pscustomobject]@{ Valid = $Valid; Reason = $Reason; Started = $Started; Action = $Action; Idle = ($Action -eq $TsIdleAction) }
}
Test 'view: each bot state has distinct, verified wording' {
  $v = View; ShouldEq "$($v.StatusTitle)|$($v.StatusSub)" 'Bot offline|Trade Secrets is closed' 'offline'; Should ($v.CanStart -and -not $v.CanStop) 'offline buttons'
  $v = View -Procs (P) -Status (S); ShouldEq "$($v.StatusTitle)|$($v.StatusSub)|$($v.StatusTone)" 'Running|Waiting for alerts|ok' 'idle'
  $v = View -Procs (P) -Status (S -Action 'Placing order'); ShouldEq $v.StatusSub 'Working · Placing order' 'working'
  $v = View -Procs (P) -Status (S -Started $false); ShouldEq $v.StatusTitle 'Not running' 'open not started'; Should $v.CanStart 'can start'
  $v = View -Procs (P 2) -Status (S); ShouldEq $v.StatusTitle 'Two windows open' 'two windows'; Should (-not $v.CanStop) 'no stop'
  $st = [pscustomobject](New-TsState); $st.lastRun = '2026-12-07T10:40:00'; $st.busy = [pscustomobject]@{ kind = 'start'; pid = $PID }
  $v = View -State $st -Procs (P) -Status (S); ShouldEq $v.StatusTitle 'Starting…' 'busy'; Should (-not $v.CanStart -and -not $v.CanStop) 'busy buttons'
}
Test 'view: never shows Running without a verified status' {
  foreach ($r in 'unavailable', 'malformed', 'not-owned') {
    $v = View -Procs (P) -Status (S -Valid $false -Started $null -Reason $r)
    ShouldEq $v.StatusTitle 'Status unavailable' $r; Should ($v.StatusTone -eq 'warn' -and -not $v.CanStop -and -not $v.CanStart) "$r buttons"
  }
  ShouldEq (View -Procs (P) -Status (S -Valid $false -Reason 'not-owned')).StatusSub 'Status is coming from another program' 'not-owned wording'
}
Test 'view: scheduling, banner and pause wording' {
  $v = View -Cfg @{ overrideDate = '2026-12-07' }
  ShouldEq "$($v.Scheduling)|$($v.Banner)|$($v.PauseText)" 'Paused for today|Automation paused for today. Resume to re-enable.|Resume' 'override'
  ShouldEq (View -Cfg @{ enabled = $false }).PauseText 'Turn on' 'off'
  ShouldLike (View -Task ([pscustomobject]@{ Installed = $false })).Banner "*isn't installed*" 'task missing'
  $st = [pscustomobject](New-TsState); $st.lastRun = '2026-12-07T10:00:00'
  ShouldLike (View -State $st).Banner "*hasn't run*" 'stale scheduler'
  $v = View -ConfigError 'bad'; ShouldEq "$($v.Scheduling)|$($v.BannerTone)" 'Unavailable|fail' 'config error'; Should (-not $v.CanStart) 'no start'
  ShouldEq (View -Procs (P) -Status (S) -Renderer ([pscustomobject]@{ PrivateMB = 4100 })).MemoryTone 'warn' 'memory warn'
}
Test 'view: next operation, countdown and market text' {
  $c = ConvertTo-TsConfig ([pscustomobject]@{ enabled = $true })
  $n = Get-TsNextOperation $c $null ([datetime]'2026-12-07T08:52') $false; ShouldEq "$($n.Kind) $($n.AtET.ToString('s'))" 'start 2026-12-07T09:10:00' 'before open'
  $n = Get-TsNextOperation $c $null ([datetime]'2026-12-07T10:42') $true; ShouldEq "$($n.Kind) $($n.AtET.ToString('HH:mm'))" 'stop 16:10' 'running'
  $n = Get-TsNextOperation $c $null ([datetime]'2026-12-07T10:42') $false; ShouldEq $n.AtET.ToString('HH:mm') '10:45' 'next tick'
  $n = Get-TsNextOperation $c $null ([datetime]'2026-12-04T16:30') $false; ShouldEq $n.AtET.ToString('s') '2026-12-07T09:10:00' 'Friday -> Monday'
  $c.overrideDate = '2026-12-07'; $n = Get-TsNextOperation $c $null ([datetime]'2026-12-07T11:00') $false; ShouldEq $n.AtET.ToString('s') '2026-12-08T09:10:00' 'override -> tomorrow'
  $c.enabled = $false; ShouldEq (Get-TsNextOperation $c $null ([datetime]'2026-12-07T11:00') $false).Kind 'none' 'off'
  $c = ConvertTo-TsConfig $null
  ShouldEq (Get-TsMarketText $c ([datetime]'2026-12-25T10:00')).Text 'Closed today · Christmas Day' 'holiday'
  ShouldEq (Get-TsMarketText $c ([datetime]'2026-12-07T10:00')).Text 'Open now · 9:30 AM – 4:00 PM ET' 'open'
  ShouldEq (Get-TsMarketText $c ([datetime]'2026-11-27T10:00')).Text 'Open now · 9:30 AM – 1:00 PM ET · early close' 'early'
  ShouldEq (Format-TsTime ([datetime]'2026-12-07T09:10')) '9:10 AM ET' 'time'
  ShouldEq "$(Format-TsDuration ([timespan]'00:00:30'))|$(Format-TsDuration ([timespan]'00:05:00'))|$(Format-TsDuration ([timespan]'05:28:10'))" 'less than a minute|5 min|5 h 28 min' 'durations'
}
Test 'ui: theme colours meet WCAG contrast' {
  $ui = Get-Content (Join-Path $Src 'TradeSecretsControl.ps1') -Raw
  $th = @{}; foreach ($m in [regex]::Matches($ui, "(\w+) = '#([0-9A-Fa-f]{6})'")) { $th[$m.Groups[1].Value] = $m.Groups[2].Value }
  $th['White'] = 'FFFFFF'
  $lum = { param($hex) $ch = 0, 2, 4 | ForEach-Object { $v = [Convert]::ToInt32($hex.Substring($_, 2), 16) / 255; if ($v -le 0.03928) { $v / 12.92 } else { [math]::Pow(($v + 0.055) / 1.055, 2.4) } }; 0.2126 * $ch[0] + 0.7152 * $ch[1] + 0.0722 * $ch[2] }
  $ratio = { param($a, $b) $x = & $lum $th[$a]; $y = & $lum $th[$b]; ([math]::Max($x, $y) + 0.05) / ([math]::Min($x, $y) + 0.05) }
  foreach ($pair in @('Text/Bg/4.5', 'Text2/Bg/4.5', 'Text3/Bg/4.5', 'Text/Subtle/4.5', 'Text2/Subtle/4.5', 'White/Accent/4.5', 'Fail/Bg/4.5', 'Text/WarnBg/4.5', 'Text/FailBg/4.5',
                    'Ok/Bg/3', 'Warn/Bg/3', 'Focus/Bg/3', 'Violet/Bg/3')) {
    $a, $b, $min = $pair.Split('/'); $r = & $ratio $a $b
    Should ($r -ge [double]$min) ("{0} on {1} >= {2}:1 (is {3:N2})" -f $a, $b, $min, $r)
  }
}

# ================= installer =================
Test 'install: task definition (5-minute grid, one instance, user rights)' {
  $d = New-TsTaskDefinition 'C:\Example\controller'
  $start = [datetime]$d.Trigger.StartBoundary
  Should ($start.Minute % 5 -eq 0 -and $start.Second -eq 0) "StartBoundary on the 5-minute grid ($($d.Trigger.StartBoundary))"
  ShouldEq $d.Trigger.Repetition.Interval 'PT5M' 'interval'
  ShouldEq $d.Settings.MultipleInstances 'IgnoreNew' 'one instance'; ShouldEq $d.Principal.RunLevel 'Limited' 'user rights'
  ShouldEq $d.Principal.LogonType 'Interactive' 'interactive'
  ShouldLike $d.Action.Arguments '*-File "C:\Example\controller\ts-scheduler.ps1"*' 'action'
}
Test 'install: -PlanOnly changes nothing' {
  $dir = Join-Path $TestRoot 'plan'
  $r = Run-Child "& '$Src\install.ps1' -PlanOnly | Out-String" @{ TSC_DATA_DIR = $dir }
  ShouldEq $r.Code 0 'exit code'; ShouldLike $r.Out '*Trigger*' 'plan printed'; Should (-not (Test-Path (Join-Path $dir 'config.json'))) 'no settings written'
}
if ($env:CI -eq 'true') {
  Test 'install (CI only): install, reinstall without duplicates, uninstall keeps data' {
    $dir = Join-Path $TestRoot 'ci-install'
    $env2 = @{ TSC_DATA_DIR = $dir; TSC_TEST_MODE = '0' }
    $r = Run-Child "& '$Src\install.ps1' -ExePath '$FakeExe'" $env2; ShouldEq $r.Code 0 "install: $($r.Out)"
    $r = Run-Child "& '$Src\install.ps1'" $env2; ShouldEq $r.Code 0 "reinstall: $($r.Out)"
    $t = @(Get-ScheduledTask -TaskName 'Trade Secrets scheduler' -ErrorAction SilentlyContinue); ShouldEq $t.Count 1 'one task'
    ShouldEq $t[0].Settings.MultipleInstances 'IgnoreNew' 'registered settings'
    ShouldEq (Read-TsJson (Join-Path $dir 'config.json')).enabled $false 'fresh install starts disabled'
    $r = Run-Child "& '$Src\uninstall.ps1'" $env2; ShouldEq $r.Code 0 "uninstall: $($r.Out)"
    ShouldEq @(Get-ScheduledTask -TaskName 'Trade Secrets scheduler' -ErrorAction SilentlyContinue).Count 0 'task removed'
    Should (Test-Path (Join-Path $dir 'config.json')) 'data kept'
  }
}

# ================= UI render smoke test =================
if (-not $SkipUi) {
  Test 'ui: every window renders at 100/125/150 % without clipped text' {
    $out = Join-Path $TestRoot 'shots'
    $rows = & (Join-Path $Root 'tools\render-screenshots.ps1') -OutDir $out -PassThru
    ShouldEq @($rows).Count 36 'renders'  # 12 scenarios x 3 scales
    $bad = @($rows | Where-Object Clipped -ne 'none'); Should ($bad.Count -eq 0) "no clipping ($($bad | ForEach-Object { "$($_.Scenario) $($_.Scale): $($_.Clipped)" }))"
  }
}

# ---------------- summary ----------------
Remove-Item $TestRoot -Recurse -Force -ErrorAction SilentlyContinue
$failed = @($Results | Where-Object { -not $_.Ok })
Write-Host ("`n{0} passed, {1} failed ({2:N1} s)" -f ($Results.Count - $failed.Count), $failed.Count, (($Results | Measure-Object Ms -Sum).Sum / 1000))
if ($failed) { exit 1 }
exit 0
