# Trade Secrets Controller - automated tests (Windows PowerShell 5.1, no modules or downloads needed).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\run-tests.ps1 [-Filter text] [-SkipUi]
#
# Everything the controller does to the outside world is replaced by mocks below: the bot process list, the status
# endpoint, the window buttons, launching, notifications, crash logs, boot time and the clock. TSC_TEST_MODE=1 also
# makes the real side-effect functions throw, so a missed mock fails the test instead of touching a real app.
# No Trade Secrets installation, brokerage connection or network access is used. Each test gets a fresh temp data folder.
# The installer tests register real scheduled tasks, but only in a unique throwaway task folder (\TscTest-xxxxxxxx\) that
# they delete afterwards, with copies of the scripts, data and shortcuts in the temp folder.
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
  Launch = ${function:Invoke-TsLaunch}; Press = ${function:Invoke-TsButton}; CloseWin = ${function:Close-TsWindow}; Toast = ${function:Send-TsToast}; Http = ${function:Invoke-TsHttp}
  ToEt = ${function:ConvertTo-TsET}; ToLocal = ${function:ConvertTo-TsLocal}
}
$FakeExe = Join-Path $TestRoot 'Trade Secrets.exe'; Set-Content $FakeExe 'not a real program'

# ---------------- mocks ----------------
function Reset-Mock {
  $script:M = @{
    Now = [datetime]'2026-12-07T09:10:05'; Procs = @(); Status = $null; Owner = $null; Table = @(); Crash = @()
    Boot = [datetime]'2026-12-01T08:00:00'; Calls = (New-Object Collections.ArrayList)
    Buttons = @{ 'Start' = $true; 'Stop' = $true; 'Close window' = $true }
    StartWorks = $true; StopWorks = $true; OnSleep = $null; OnLaunch = $null; BeforeGuard = $null; Http = @{}
  }
  Remove-Item (Join-Path $env:TSC_DATA_DIR 'updates') -Recurse -Force -ErrorAction SilentlyContinue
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
function Send-TsToast([string]$Title, [string]$Body, [string]$Launch) { [void]$M.Calls.Add("toast $Title$(if ($Launch) { " -> $Launch" })") }
# GitHub: $M.Http maps a URL to text, a file to copy (OutFile), or a scriptblock (e.g. one that throws).
function Invoke-TsHttp([string]$Url, [string]$OutFile, [long]$MaxBytes = 1MB, $Progress) {
  [void]$M.Calls.Add("http $Url"); $v = $M.Http[$Url]
  if ($null -eq $v) { $x = New-Object Exception('not found'); $x.Data['HttpStatus'] = 404; throw $x }
  if ($v -is [scriptblock]) { return (& $v) }
  if ($OutFile) { Copy-Item -LiteralPath $v -Destination $OutFile -Force; if ($Progress) { $Progress.Received = (Get-Item $OutFile).Length }; return }
  $v
}
function Test-TsButton([string]$Name) { @($M.Procs | Where-Object HasWindow).Count -eq 1 -and $M.Buttons[$Name] }
# Same copy rule as the real Invoke-TsButton/Close-TsWindow: exactly one running copy and exactly one window.
function Test-MockOneCopy {
  $null -eq (Get-TsCopyProblem @($M.Procs)) -and (Test-TsStatusFromWindow (@($M.Procs | Where-Object HasWindow)[0]).Id)
}
function Invoke-TsButton([string]$Name, [scriptblock]$Guard) {
  # Mirrors the real order: find the window and button, then the guard, then the press.
  $script:TsGuardRefusal = $null
  if (-not (Test-MockOneCopy) -or -not $M.Buttons[$Name]) { [void]$M.Calls.Add("press $Name"); return $false }
  if ($M.BeforeGuard) { $f = $M.BeforeGuard; $M.BeforeGuard = $null; & $f }   # e.g. an alert arriving while the window is restored
  if ($Guard) { [void]$M.Calls.Add("guard $Name"); $x = & $Guard; if ($null -ne $x) { $script:TsGuardRefusal = $x; return $false } }
  [void]$M.Calls.Add("press $Name")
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
  $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'   # a child's error output is a result here, not a failure
  try { $out = & $PsExe -NoProfile -ExecutionPolicy Bypass -File $f 2>&1; $code = $LASTEXITCODE }
  finally { $ErrorActionPreference = $eap; foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }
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
Test 'stop: an alert while the window is restored (after the button is found) cancels the stop' {
  Set-Bot; $M.BeforeGuard = { $M.Status.current_action = 'Placing order' }
  $r = Stop-TsBot -Close; ShouldEq $r.Code 'busy' 'code'; ShouldEq (Count 'press*') 0 'presses'; ShouldEq (Count 'guard Stop') 1 'final check ran'
}
Test 'stop: the final check runs after the 2 s wait and immediately before the press' {
  Set-Bot
  $r = Stop-TsBot; Should $r.Ok 'ok'
  $i = [array]::IndexOf($M.Calls.ToArray(), 'sleep 2'); $g = [array]::IndexOf($M.Calls.ToArray(), 'guard Stop'); $p = [array]::IndexOf($M.Calls.ToArray(), 'press Stop')
  Should ($i -ge 0 -and $g -gt $i -and $p -eq $g + 1) "order sleep < guard < press ($($M.Calls -join ', '))"
}
Test 'stop: status lost or a second instance appearing just before the press cancels the stop' {
  Set-Bot; $M.BeforeGuard = { $M.Status = $null }
  ShouldEq (Stop-TsBot -Close).Code 'status-unavailable' 'status lost'; ShouldEq (Count 'press*') 0 'presses'
  Reset-Mock; Set-Bot; $M.BeforeGuard = { $M.Procs = @($M.Procs) + [pscustomobject]@{ Id = 300; Path = $FakeExe; HasWindow = $false; Handle = [IntPtr]0 } }
  ShouldEq (Stop-TsBot -Close).Code 'multiple-instances' 'second instance'; ShouldEq (Count 'press*') 0 'presses (instance)'
}
Test 'stop: a bot that stopped on its own before the press is closed without pressing Stop' {
  Set-Bot; $M.BeforeGuard = { $M.Status.started = $false; $M.Status.current_action = 'Stopped' }
  $r = Stop-TsBot -Close; ShouldEq $r.Code 'closed' 'code'; ShouldEq (Count 'press Stop') 0 'no Stop press'; Should (-not $r.Pressed) 'not pressed'
}
Test 'stop: a Stop button that is not found is not recorded as pressed' {
  Set-Bot; $M.Buttons['Stop'] = $false
  $r = Stop-TsBot -Close; ShouldEq $r.Code 'no-stop-button' 'code'; Should (-not $r.Pressed) 'not pressed'
}
Test 'stop: -Force has no final idle check' {
  Set-Bot -Action 'Placing order'
  $r = Stop-TsBot -Force; Should $r.Ok 'ok'; ShouldEq (Count 'guard*') 0 'no guard'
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
Test 'stop: refuses when a second, windowless instance could vouch for the visible one' {
  # Instance 100 (hidden) owns the status port and reports idle; instance 200 has the window and may be mid-trade.
  Set-Bot -Id 100; $M.Procs = @([pscustomobject]@{ Id = 100; Path = $FakeExe; HasWindow = $false; Handle = [IntPtr]0 },
                               [pscustomobject]@{ Id = 200; Path = $FakeExe; HasWindow = $true; Handle = [IntPtr]2 })
  $r = Stop-TsBot -Close; ShouldEq $r.Code 'multiple-instances' 'code'; Should (-not $r.Ok) 'not ok'; ShouldEq (Count 'press*') 0 'presses'
  $r = Stop-TsBot -Force; ShouldEq $r.Code 'multiple-instances' 'forced code'; ShouldEq (Count 'press*') 0 'forced presses'
}
Test 'copies: the launcher and the app it starts are one copy (the real app runs as two processes)' {
  # Measured 2026-12-12: Trade Secrets.exe starts a second Trade Secrets.exe (same file) that owns the window. 1.0.1
  # counted processes, saw two and refused every Start and Stop (Dec 11: "the Start button wasn't found").
  $pair = Add-TsBotRoot @([pscustomobject]@{ Id = 100; Path = $FakeExe; HasWindow = $false; Handle = [IntPtr]0; ParentId = 50; Root = $true },
                          [pscustomobject]@{ Id = 200; Path = $FakeExe; HasWindow = $true; Handle = [IntPtr]2; ParentId = 100; Root = $true })
  ShouldEq (Get-TsBotInstanceCount $pair) 1 'pair = one copy'; Should ($pair[0].Root -and -not $pair[1].Root) 'launcher is the root'
  $two = Add-TsBotRoot @($pair + [pscustomobject]@{ Id = 300; Path = $FakeExe; HasWindow = $false; Handle = [IntPtr]0; ParentId = 50; Root = $true })
  ShouldEq (Get-TsBotInstanceCount $two) 2 'separate launch = second copy'
  $other = Add-TsBotRoot @([pscustomobject]@{ Id = 100; Path = $FakeExe; HasWindow = $false; Handle = [IntPtr]0; ParentId = 50; Root = $true },
                           [pscustomobject]@{ Id = 200; Path = 'C:\elsewhere\Trade Secrets.exe'; HasWindow = $true; Handle = [IntPtr]2; ParentId = 100; Root = $true })
  ShouldEq (Get-TsBotInstanceCount $other) 2 'child of a different file = separate copy'
  $nopath = Add-TsBotRoot @([pscustomobject]@{ Id = 100; Path = $null; HasWindow = $false; Handle = [IntPtr]0; ParentId = 50; Root = $true },
                            [pscustomobject]@{ Id = 200; Path = $null; HasWindow = $true; Handle = [IntPtr]2; ParentId = 100; Root = $true })
  ShouldEq (Get-TsBotInstanceCount $nopath) 2 'unknown paths are never merged'
}
Test 'copies: Start and Stop work with the real two-process layout, and still refuse a second copy' {
  $pair = { Add-TsBotRoot @([pscustomobject]@{ Id = 100; Path = $FakeExe; HasWindow = $false; Handle = [IntPtr]0; ParentId = 50; Root = $true; StartTime = [datetime]'2026-12-07T09:10:00' },
                            [pscustomobject]@{ Id = 200; Path = $FakeExe; HasWindow = $true; Handle = [IntPtr]2; ParentId = 100; Root = $true; StartTime = [datetime]'2026-12-07T09:10:02' }) }
  Set-Bot -Id 200 -Started $false; $M.Procs = & $pair
  $r = Start-TsBot -AllowPress; Should $r.Ok "start ok ($($r.Code))"; ShouldEq (Count 'press Start') 1 'Start pressed'; ShouldEq $r.Pid 200 'owned = window process'
  Reset-Mock; Set-Bot -Id 200; $M.Procs = & $pair
  $r = Stop-TsBot -Close; Should $r.Ok "stop ok ($($r.Code))"; ShouldEq (Count 'press Stop') 1 'Stop pressed'
  Reset-Mock; Set-Bot -Id 200; $M.Procs = @(& $pair) + [pscustomobject]@{ Id = 300; Path = $FakeExe; HasWindow = $false; Handle = [IntPtr]0; ParentId = 50; Root = $true }
  $r = Stop-TsBot -Close; ShouldEq $r.Code 'multiple-instances' 'second copy refused'; ShouldEq (Count 'press*') 0 'no presses'
}
Test 'copies: unreadable process parents, a reused process id and a foreign status listener all refuse the press' {
  $mk = { param($ppid, $pst) Add-TsBotRoot @(
    [pscustomobject]@{ Id = 100; Path = $FakeExe; HasWindow = $false; Handle = [IntPtr]0; ParentId = 50; Root = $true; StartTime = $pst },
    [pscustomobject]@{ Id = 200; Path = $FakeExe; HasWindow = $true; Handle = [IntPtr]2; ParentId = $ppid; Root = $true; StartTime = [datetime]'2026-12-07T09:10:02' }) }
  # Windows didn't report parents (CIM failure): two copies as far as anyone can tell, and the message says why
  Set-Bot -Id 200 -Started $false; $M.Procs = & $mk $null ([datetime]'2026-12-07T09:10:00'); $script:TsParentLookupFailed = $true
  try { $r = Start-TsBot -AllowPress; ShouldEq $r.Code 'multiple-instances' 'code'; Should ($r.Message -match "didn't report") "message ($($r.Message))"; ShouldEq (Count 'press*') 0 'no presses' }
  finally { $script:TsParentLookupFailed = $false }
  # the "parent" started after the app: a reused process id, not its launcher
  ShouldEq (Get-TsBotInstanceCount (& $mk 100 ([datetime]'2026-12-07T09:30:00'))) 2 'reused id = separate copy'
  # status answered by the launcher, not by the window's process: no press
  Reset-Mock; Set-Bot -Id 200 -Started $false; $M.Procs = & $mk 100 ([datetime]'2026-12-07T09:10:00'); $M.Owner = 100
  $r = Start-TsBot -AllowPress; Should (-not $r.Ok) 'not ok'; ShouldEq (Count 'press Start') 1 'refused inside the press (counted as attempt)'; Should (-not $M.Status.started) 'never started'
  # status answered by a process the window started: allowed
  Reset-Mock; Set-Bot -Id 200 -Started $false; $M.Procs = & $mk 100 ([datetime]'2026-12-07T09:10:00'); $M.Owner = 300
  $M.Table = @([pscustomobject]@{ Id = 300; ParentId = 200; Name = 'msedgewebview2.exe'; CommandLine = $null })
  $r = Start-TsBot -AllowPress; Should $r.Ok "child listener ok ($($r.Code))"
}
Test 'supply chain: the app downloads nothing and the repo ships no executables' {
  # The only network call is the bot's own status endpoint on 127.0.0.1; no installer or script fetches code.
  $net = Get-ChildItem $Root -Recurse -Include *.ps1, *.cmd | Where-Object { $_.FullName -notmatch '\\(tests|dist)\\' } |
    Select-String -Pattern 'Invoke-WebRequest|Invoke-RestMethod|DownloadFile|DownloadString|Start-BitsTransfer|WebClient|\biwr\b|\birm\b|curl|wget'
  foreach ($h in $net) { Should ($h.Line -match 'Invoke-RestMethod -Uri \$TsStatusUrl') "no download in $($h.Filename):$($h.LineNumber)" }
  Should ($TsStatusUrl -like 'http://127.0.0.1:*') 'status endpoint is local'
  $bin = @(git -C $Root ls-files | Where-Object { $_ -match '\.(exe|dll|msi|sys|scr|com|bat|vbs|js|jar|zip)$' })
  ShouldEq ($bin -join ', ') '' 'tracked executables or archives'
}

# ================= scheduler: launch and Start =================
Test 'tick: 09:10 launches, presses Start and verifies' {
  New-Env; Set-Bot -Off
  $r = Tick '2026-12-07T09:10:04'; ShouldLike $r '*started (verified)*' 'result'
  $s = St; ShouldEq $s.launches 1 'launches'; ShouldEq $s.startAttempts 1 'attempts'; ShouldEq $s.ownedPid 100 'owned'
  Should $s.startedByScheduler 'startedByScheduler'; ShouldEq $s.last.text 'Bot started — scheduled start.' 'activity'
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
  ShouldEq (St).last.text 'Bot restarted — after a crash.' 'activity'
  Should (@((St).history | Where-Object { $_.text -like 'Unexpected bot closure*' }).Count -eq 1) 'closure explained'
  ShouldEq (Count 'toast*closed unexpectedly*') 1 'notified'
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
Test 'open but not started: Start is pressed in a Trade Secrets window you opened (no launch)' {
  New-Env; Set-Bot -Started $false
  ShouldLike (Tick '2026-12-07T09:10:03') '*started (verified)*' 'result'
  ShouldEq (Count 'press Start') 1 'Start pressed'; ShouldEq (Count 'launch') 0 'no launch'
  $s = St; ShouldEq $s.last.text 'Bot started — scheduled start.' 'activity'; ShouldEq $s.ownedPid 100 'owned'; ShouldEq $s.startAttempts 1 'attempt counted'
  ShouldLike (Tick '2026-12-07T09:15:03') 'ok: running*' 'next tick'; ShouldEq (Count 'press*') 1 'nothing more'
}
Test 'open but not started: also mid-session, and bounded by the attempt limit' {
  New-Env; Set-Bot -Started $false; $M.StartWorks = $false
  ShouldLike (Tick '2026-12-07T11:00:03') '*never reported started*' '1st'; ShouldLike (Tick '2026-12-07T11:05:03') '*never reported started*' '2nd'
  ShouldLike (Tick '2026-12-07T11:10:03') '*start attempts 3*' '3rd'; ShouldLike (Tick '2026-12-07T11:15:03') 'FAIL: Start attempt limit*' 'limit'
  ShouldEq (Count 'press Start') 3 'presses'; ShouldEq (Get-TsConfig).overrideDate '' 'never an override'
}
Test 'open but not started after the latest start time: left alone, noted once' {
  New-Env; Set-Bot -Started $false
  ShouldLike (Tick '2026-12-07T15:35:03') 'idle: bot open but not started; past*' '15:35'; [void](Tick '2026-12-07T15:40:03')
  ShouldEq (Count 'press*') 0 'presses'; ShouldEq @((St).history).Count 1 'one entry'
}
Test 'already running before the start: no action, one Activity entry, shut down after the close' {
  New-Env; Set-Bot
  ShouldLike (Tick '2026-12-07T09:10:03') 'ok: running*' '09:10'; ShouldLike (Tick '2026-12-07T09:15:03') 'ok: running*' '09:15'
  ShouldEq (Count 'press*') 0 'presses'; ShouldEq (Count 'launch') 0 'launch'
  ShouldEq @((St).history | Where-Object { $_.text -eq 'Bot already running — no action needed.' }).Count 1 'logged once'
  ShouldEq (Tick '2026-12-07T16:10:03') 'after-close: stopped and closed (verified)' 'scheduled shutdown'
  ShouldEq (St).last.text 'Bot stopped — scheduled shutdown.' 'shutdown activity'
}
Test 'override: stopping a bot you started yourself pauses today' {
  New-Env; Set-Bot
  ShouldLike (Tick '2026-12-07T10:00:03') 'ok: running*' 'seen running'
  Set-Bot -Started $false; ShouldEq (Tick '2026-12-07T10:05:03') 'override: bot stopped manually' 'stopped by you'
  ShouldEq (Count 'press*') 0 'not restarted'; ShouldEq (St).last.text 'Bot manually stopped — automation paused for today.' 'activity'
  ShouldEq (Tick '2026-12-07T10:10:03') 'idle: manual override for today' 'stays off'
}
Test 'override: opening or closing Trade Secrets before the session does not prevent the start' {
  New-Env; Set-Bot -Started $false; ShouldLike (Tick '2026-12-07T08:30:03') 'idle: outside*' 'opened early'
  Set-Bot -Off; ShouldLike (Tick '2026-12-07T08:50:03') 'idle: outside*' 'closed early'
  ShouldLike (Tick '2026-12-07T09:10:03') '*started (verified)*' '09:10 start'; ShouldEq (Get-TsConfig).overrideDate '' 'no override'
}
Test 'override: starting the bot yourself on a paused day resumes automation and the scheduled shutdown' {
  New-Env @{ overrideDate = '2026-12-07' }; Set-Bot -Started $false
  ShouldEq (Tick '2026-12-07T11:00:03') 'idle: manual override for today' 'open, not started: still paused'; ShouldEq (Count 'press*') 0 'no press'
  Set-Bot; ShouldLike (Tick '2026-12-07T11:05:03') 'ok: running*' 'started by you'
  ShouldEq (Get-TsConfig).overrideDate '' 'override cleared'; ShouldEq (St).last.text 'Bot manually started — automation resumed.' 'activity'
  ShouldEq (Tick '2026-12-07T16:10:03') 'after-close: stopped and closed (verified)' 'shutdown applies again'
}
Test 'override: two windows or an unreadable status on a paused day never resume it' {
  New-Env @{ overrideDate = '2026-12-07' }; Set-Bot; $M.Procs = @($M.Procs) + [pscustomobject]@{ Id = 101; Path = $FakeExe; HasWindow = $true; Handle = [IntPtr]2 }
  ShouldEq (Tick '2026-12-07T11:00:03') 'idle: manual override for today' 'two windows'
  Set-Bot; $M.Status = $null; ShouldEq (Tick '2026-12-07T11:05:03') 'idle: manual override for today' 'no status'
  ShouldEq (Get-TsConfig).overrideDate '2026-12-07' 'still paused'
}
Test 'override: Start bot and a stop or close before the session do not cancel the scheduled start' {
  New-Env; Set-Bot -Off; $M.Now = [datetime]'2026-12-07T08:00:00'
  $M.OnLaunch = { Set-Bot -Started $false }; ShouldEq (Invoke-TsManual 'Start').Code 'ok' 'manual start at 8:00'
  Set-Bot -Started $false; ShouldLike (Tick '2026-12-07T09:10:03') '*started (verified)*' 'stopped at 8:30, app left open: started at 9:10'
  New-Env; Set-Bot -Off; $M.Now = [datetime]'2026-12-07T08:00:00'; Remove-Item $TsStateFile -ErrorAction SilentlyContinue
  $M.OnLaunch = { Set-Bot -Started $false }; ShouldEq (Invoke-TsManual 'Start').Code 'ok' 'manual start at 8:00 (2)'
  Set-Bot -Off; ShouldLike (Tick '2026-12-07T09:10:03') '*started (verified)*' 'closed at 8:30: launched at 9:10'
  ShouldEq (Get-TsConfig).overrideDate '' 'no override'
}
Test 'override: a close after you reopened the app is yours, even after an earlier PC restart' {
  New-Env -State (Owned); Set-Bot
  ShouldLike (Tick '2026-12-07T10:00:03') 'ok: running*' 'seen'
  $M.Boot = [datetime]'2026-12-07T11:00:00'; Set-Bot -Id 300
  ShouldLike (Tick '2026-12-07T11:30:03') 'ok: running*' 'reopened by you after the restart'
  Set-Bot -Off; ShouldEq (Tick '2026-12-07T14:00:03') 'override: bot closed manually' 'your close'; ShouldEq (Count 'launch') 0 'not relaunched'
}
Test 'crash after the latest start time: noted and notified, not restarted' {
  New-Env -State (Owned); Set-Bot; [void](Tick '2026-12-07T15:00:03')
  Set-Bot -Off; $M.Crash = @([datetime]'2026-12-07T15:40:00')
  ShouldEq (Tick '2026-12-07T15:45:03') 'idle: past the latest automatic start time' 'result'; [void](Tick '2026-12-07T15:50:03')
  ShouldEq (Count 'launch') 0 'no launch'; ShouldEq (Count 'toast*closed unexpectedly*') 1 'one notification'
  ShouldEq @((St).history | Where-Object { $_.text -like "Unexpected bot closure*wasn't restarted*" }).Count 1 'one entry'
}
Test 'duplicates: two windows open and not started are never started' {
  New-Env; Set-Bot -Started $false; $M.Procs = @($M.Procs) + [pscustomobject]@{ Id = 101; Path = $FakeExe; HasWindow = $true; Handle = [IntPtr]2 }
  ShouldLike (Tick '2026-12-07T09:10:03') 'WARN: more than one*' 'result'; ShouldEq (Count 'press*') 0 'presses'; ShouldEq (Count 'launch') 0 'launch'
}
Test 'log: the same result is written once, not every 5 minutes' {
  New-Env -State (Owned); Set-Bot
  foreach ($t in '11:00', '11:05', '11:10') { [void](Tick "2026-12-07T$($t):03") }
  $log = Join-Path $TsRoot 'controller.log'
  ShouldEq @(Get-Content $log | Where-Object { $_ -like '*ok: running*' }).Count 1 'logged once'
}
Test 'control window: reading its data (opening, refreshing, closing it) changes no settings or state' {
  New-Env -State (Owned); Set-Bot -Started $false; $M.Now = [datetime]'2026-12-07T11:00:03'
  $before = @([IO.File]::ReadAllBytes($TsConfigFile), [IO.File]::ReadAllBytes($TsStateFile)) | ForEach-Object { [Convert]::ToBase64String($_) }
  [void](Get-TsUiData -Fresh); [void](Get-TsUiData)
  $after = @([IO.File]::ReadAllBytes($TsConfigFile), [IO.File]::ReadAllBytes($TsStateFile)) | ForEach-Object { [Convert]::ToBase64String($_) }
  ShouldEq ($after -join '') ($before -join '') 'files unchanged'; ShouldEq (Count 'press*') 0 'no presses'; ShouldEq (Count 'launch') 0 'no launch'
}
Test 'dry run: an open bot that is not started would get Start pressed' {
  New-Env; Set-Bot -Started $false; $M.Now = [datetime]'2026-12-07T09:10:03'
  ShouldEq (Invoke-TsTick -DryRun) 'dryrun: would press Start' 'result'; ShouldEq (Count 'press*') 0 'no press'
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
  ShouldEq (Count 'press Stop') 1 'Stop'; ShouldEq (Count 'press Close window') 1 'close'; ShouldEq (St).last.text 'Bot stopped — scheduled shutdown.' 'activity'
}
Test 'close: waits while busy and gives up at the 17:00 default deadline with one notification' {
  New-Env -State (Owned); Set-Bot -Action 'Placing order'
  ShouldLike (Tick '2026-12-07T16:10:03') 'after-close: busy*' '16:10'; ShouldLike (Tick '2026-12-07T16:55:03') 'after-close: busy*' '16:55'
  ShouldEq (Count 'press*') 0 'presses'
  ShouldLike (Tick '2026-12-07T17:00:03') 'WARN: could not shut down*' '17:00'; [void](Tick '2026-12-07T17:05:03')
  ShouldEq (Count 'toast*') 1 'one notification'; ShouldEq (Count 'press*') 0 'a busy bot is never stopped'
}
Test 'close: a configured later deadline is still honoured' {
  New-Env @{ closeGiveUpAtET = '19:00' } -State (Owned); Set-Bot -Action 'Placing order'
  ShouldLike (Tick '2026-12-07T18:55:03') 'after-close: busy*' '18:55'; ShouldLike (Tick '2026-12-07T19:00:03') 'WARN: could not shut down*' '19:00'
  ShouldEq (Count 'press*') 0 'presses'
}
Test 'close: on an early-close day the deadline moves earlier by the same amount (17:00 -> 14:00)' {
  $M.Now = [datetime]'2026-11-27T09:10:05'; New-Env -State (Owned '2026-11-27T09:10:05'); Set-Bot -Action 'Placing order'
  ShouldLike (Tick '2026-11-27T13:10:03') 'after-close: busy*' '13:10'; ShouldLike (Tick '2026-11-27T13:55:03') 'after-close: busy*' '13:55'
  ShouldLike (Tick '2026-11-27T14:00:03') 'WARN: could not shut down*' '14:00'; [void](Tick '2026-11-27T14:05:03')
  ShouldEq (Count 'toast*') 1 'one notification'; ShouldEq (Count 'press*') 0 'a busy bot is never stopped'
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
  ShouldEq (St).last.text 'Bot manually stopped — automation paused for today.' 'activity'
  ShouldEq (Invoke-TsManual 'Start').Code 'ok' 'start'; ShouldEq (Get-TsConfig).overrideDate '' 'override cleared'
  ShouldEq (St).last.text 'Bot manually started — automation resumed.' 'resumed activity'
  ShouldEq (Invoke-TsManual 'Start').Code 'ok' 'start again'; ShouldEq (St).last.text 'Bot already running — no action needed.' 'already'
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
    $threw = $false; try { if ($k -eq 'Press') { & $Real[$k] 'x' { $null } } else { & $Real[$k] 'x' 'y' } } catch { $threw = $_.Exception.Message -like 'blocked in test mode*' }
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
Test 'config: the pre-1.0.0 renderLimitMB name migrates' {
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
Test 'config: task location and log path are validated' {
  foreach ($ok in @(@('\TradeSecretsController\', 'Trade Secrets scheduler'), @('\TscTest-1a2b3c4d\', 'x (2)'))) { Should (Test-TsTaskLocation $ok[0] $ok[1]) "accepts $($ok -join '')" }
  foreach ($bad in @(@('\', 'x'), @('\Microsoft\', 'x'), @('\Microsoft\Windows\Defrag\', 'ScheduledDefrag'), @('\A\', 'a\b'), @('\..\', 'x'), @('TradeSecretsController', 'x'), @('\A\', ''))) {
    Should (-not (Test-TsTaskLocation $bad[0] $bad[1])) "rejects $($bad -join ' | ')"
  }
  Should (Test-TsLogPath 'D:\Logs\tsc.log') 'accepts a local .log path'
  foreach ($bad in @('\\server\share\tsc.log', 'C:\Windows\win.ini', 'tsc.log', 'C:\x\a.log:stream.log', 'C:\x\..\a.log', 'C:\x\*.log')) { Should (-not (Test-TsLogPath $bad)) "rejects $bad" }
  $c = ConvertTo-TsConfig ([pscustomobject]@{ logFile = 'C:\Windows\win.ini' }); Should (@(Test-TsConfig $c).Count -gt 0) 'config rejects a non-.log file'
  New-Env @{ logFile = 'C:\Windows\win.ini' }; ShouldEq (Get-TsLogFile) (Join-Path $TsRoot 'controller.log') 'an invalid log path falls back to the data folder'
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
  New-Env @{ closeAfterMinutes = 0; closeGiveUpAtET = '23:00' }   # room for 80 minutes under the cutoff rule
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
  ShouldEq "$($sch.CloseAt.ToString('HH:mm')) $($sch.LastLaunch.ToString('HH:mm')) $($sch.GiveUp.ToString('HH:mm'))" '13:10 12:30 14:00' 'early-close schedule'
  ShouldEq (Get-TsSchedule ([datetime]'2026-12-07') $c).GiveUp.ToString('HH:mm') '17:00' 'regular-day deadline (default)'
  ShouldEq $c.closeGiveUpAtET '17:00' 'default deadline'
  $late = ConvertTo-TsConfig ([pscustomobject]@{ closeAfterMinutes = 60; closeGiveUpAtET = '17:35' }); Should (@(Test-TsConfig $late).Count -eq 0) 'valid'
  ShouldEq (Get-TsSchedule ([datetime]'2026-11-27') $late).GiveUp.ToString('HH:mm') '14:35' 'early deadline keeps its offset (shutdown 14:00)'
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
  ShouldEq $v.StatusSub 'Trade Secrets is open; the bot will be started at the next check' 'will be started'
  ShouldEq "$($v.NextLabel) $($v.NextAtET.ToString('HH:mm'))" 'Next automatic start 10:45' 'countdown to the next check'
  $v = View -Cfg @{ overrideDate = '2026-12-07' } -Procs (P) -Status (S -Started $false); ShouldEq $v.StatusSub "Trade Secrets is open, but the bot isn't started" 'paused: not promised'
  $v = View -Procs (P) -Status (S -Started $false) -Now '2026-12-07T15:40:00'; ShouldEq $v.StatusSub "Trade Secrets is open, but the bot isn't started" 'too late: not promised'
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
  ShouldEq "$($v.Scheduling)|$($v.Banner)|$($v.PauseText)" 'Paused for today|Paused for today: the bot was stopped or Trade Secrets was closed by hand. Automation resumes Tue 9:10 AM ET. Start bot or Resume schedule resumes it sooner.|Resume' 'override'
  $v = View -Cfg @{ overrideDate = '2026-12-11' } -Now '2026-12-11T11:00:00'; ShouldLike $v.Banner '*resumes Mon 9:10 AM ET*' 'Friday pause resumes Monday'
  ShouldEq (View -Cfg @{ enabled = $false }).PauseText 'Turn on' 'off'
  ShouldLike (View -Task ([pscustomobject]@{ Installed = $false })).Banner "*isn't installed*" 'task missing'
  $st = [pscustomobject](New-TsState); $st.lastRun = '2026-12-07T10:00:00'
  ShouldLike (View -State $st).Banner "*hasn't run*" 'stale scheduler'
  $v = View -ConfigError 'bad'; ShouldEq "$($v.Scheduling)|$($v.BannerTone)" 'Unavailable|fail' 'config error'; Should (-not $v.CanStart) 'no start'
  ShouldEq (View -Procs (P) -Status (S) -Renderer ([pscustomobject]@{ PrivateMB = 4100 })).MemoryTone 'warn' 'memory warn'
}
Test 'view: memory tooltip states the configured thresholds and whether memory restarts are on' {
  $off = Get-TsMemoryTip -LimitMB 4000 -HighMB 3000 -RestartOn $false
  ShouldLike $off '*Trade Secrets page*not by the whole app*' 'scope'
  ShouldLike $off '*Normal below 3,000 MB, high from 3,000 MB, over the limit above 4,000 MB*' 'bands'
  ShouldLike $off '*Automatic memory restarts are off*' 'off'
  $on = Get-TsMemoryTip -LimitMB 5000 -HighMB 3750 -RestartOn $true
  ShouldLike $on '*above 5,000 MB*' 'limit'; ShouldLike $on '*3,750 MB*' 'high'; ShouldLike $on "*restarts are on*only while it's idle*" 'on'
}
Test 'ui: Technical details is in Settings, not on the main window; memory row has no caption' {
  $ui = Get-Content -Raw (Join-Path $Root 'src\TradeSecretsControl.ps1')
  $main = $ui.Substring(0, $ui.IndexOf('$script:W = New-TscWindow'))
  Should ($main -notmatch 'BtnDetails|&#xE712;') 'no ellipsis button on the main window'
  Should ($main -match 'Text="Memory usage"' -and $main -notmatch 'MemCaption|Page memory') 'memory label'
  Should ($ui -match 'x:Name="Details"[^>]*AutomationProperties.Name="Technical details"' -and $ui -match 'Show-Details -Owner \$script:Sw') 'Settings opens Technical details'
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
  $ms = { param($t) $m = Get-TsMarketStatus $c ([datetime]$t); "$($m.State)|$($m.Note)|$($m.Detail)" }
  ShouldEq (& $ms '2026-12-07T10:00') 'Open||Closes at 4:00 PM ET' 'open'
  ShouldEq (& $ms '2026-11-27T10:00') 'Open||Closes early at 1:00 PM ET' 'early close'
  ShouldEq (& $ms '2026-11-27T08:00') 'Closed|Early close today|Opens at 9:30 AM ET' 'before an early-close day'
  ShouldEq (& $ms '2026-12-07T17:00') 'Closed||Opens tomorrow 9:30 AM ET' 'after the close'
  ShouldEq (& $ms '2026-12-11T17:00') 'Closed||Opens Mon 9:30 AM ET' 'Friday evening'
  ShouldEq (& $ms '2026-12-12T10:00') 'Closed||Opens Mon 9:30 AM ET' 'weekend (no note)'
  ShouldEq (& $ms '2026-12-25T10:00') 'Closed|Christmas Day|Opens Mon 9:30 AM ET' 'holiday'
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

# ================= updates =================
$UpRepo = 'https://github.com/JettFlysHigh/trade-secrets-controller'
$UpApi = 'https://api.github.com/repos/JettFlysHigh/trade-secrets-controller/releases/latest'
function New-UpRelease([string]$V = '9.9.9', [hashtable]$Change = @{}) {
  $r = [ordered]@{ tag_name = "v$V"; draft = $false; prerelease = $false; html_url = "$UpRepo/releases/tag/v$V"
    assets = @([ordered]@{ name = "TradeSecretsController-$V.zip"; size = 1000; browser_download_url = "$UpRepo/releases/download/v$V/TradeSecretsController-$V.zip" },
               [ordered]@{ name = 'SHA256SUMS.txt'; size = 99; browser_download_url = "$UpRepo/releases/download/v$V/SHA256SUMS.txt" }) }
  foreach ($k in $Change.Keys) { $r[$k] = $Change[$k] }
  [pscustomobject]$r | ConvertTo-Json -Depth 4
}
function New-UpZip([string]$V = '9.9.9', [string[]]$Entries) {
  # A small release-like ZIP; returns @{ Path; Size; Hash }.
  Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
  $p = Join-Path $TestRoot "up-$([guid]::NewGuid().ToString('N').Substring(0, 6)).zip"
  if (-not $Entries) { $Entries = @("TradeSecretsController-$V/Setup.cmd", "TradeSecretsController-$V/VERSION", "TradeSecretsController-$V/ts-common.ps1") }
  $fs = [IO.File]::Open($p, 'CreateNew'); $a = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create)
  foreach ($e in $Entries) { $w = New-Object IO.StreamWriter($a.CreateEntry($e).Open()); $w.Write($(if ($e -like '*VERSION') { $V } else { "x $e" })); $w.Dispose() }
  $a.Dispose(); $fs.Dispose()
  @{ Path = $p; Size = (Get-Item $p).Length; Hash = (Get-FileHash $p -Algorithm SHA256).Hash.ToLowerInvariant() }
}
function New-UpCase([string]$V = '9.9.9', [string]$Hash, [string[]]$Entries) {
  $z = New-UpZip $V $Entries
  $rel = ConvertFrom-TsRelease ((New-UpRelease $V) | ConvertFrom-Json); $rel.zipSize = $z.Size
  $M.Http[$rel.sumsUrl] = "$(if ($Hash) { $Hash } else { $z.Hash })  TradeSecretsController-$V.zip`n0000000000000000000000000000000000000000000000000000000000000000  other.zip`n"
  $M.Http[$rel.zipUrl] = $z.Path
  @{ Rel = $rel; Zip = $z; Dest = (Join-Path $TestRoot "programs-$([guid]::NewGuid().ToString('N').Substring(0, 6))"); P = [hashtable]::Synchronized(@{ Cancel = $false }) }
}
Test 'update: versions compare as numbers (1.0.10 is newer than 1.0.9)' {
  ShouldEq (Compare-TsVersion '1.0.10' '1.0.9') 1 'newer'; ShouldEq (Compare-TsVersion '1.0.3' '1.0.3') 0 'same'
  ShouldEq (Compare-TsVersion '1.0.2' '1.0.3') -1 'older'; ShouldEq (Compare-TsVersion '2.0.0' '1.9.9') 1 'major'
  ShouldEq (Compare-TsVersion 'unknown' '1.0.0') -1 'invalid counts as older'
}
Test 'update: only a stable release of this repository with its own files is accepted' {
  $ok = ConvertFrom-TsRelease ((New-UpRelease) | ConvertFrom-Json)
  ShouldEq $ok.version '9.9.9' 'version'; ShouldEq $ok.zipUrl "$UpRepo/releases/download/v9.9.9/TradeSecretsController-9.9.9.zip" 'zip'
  $bad = @(
    @{ draft = $true }, @{ prerelease = $true }, @{ tag_name = 'v9.9.9-beta' }, @{ tag_name = 'latest' }
    @{ html_url = 'https://github.com/someone/fork/releases/tag/v9.9.9' }
    @{ assets = @(@{ name = 'TradeSecretsController-9.9.9.zip'; size = 1000; browser_download_url = 'https://github.com/someone/fork/releases/download/v9.9.9/TradeSecretsController-9.9.9.zip' }, @{ name = 'SHA256SUMS.txt'; size = 99; browser_download_url = "$UpRepo/releases/download/v9.9.9/SHA256SUMS.txt" }) }
    @{ assets = @(@{ name = 'TradeSecretsController-9.9.9.zip'; size = 1000; browser_download_url = "$UpRepo/releases/download/v9.9.9/TradeSecretsController-9.9.9.zip" }) }
    @{ assets = @(@{ name = 'TradeSecretsController-9.9.9.zip'; size = 999MB; browser_download_url = "$UpRepo/releases/download/v9.9.9/TradeSecretsController-9.9.9.zip" }, @{ name = 'SHA256SUMS.txt'; size = 99; browser_download_url = "$UpRepo/releases/download/v9.9.9/SHA256SUMS.txt" }) }
  )
  foreach ($b in $bad) {
    $threw = $false; try { [void](ConvertFrom-TsRelease ((New-UpRelease '9.9.9' $b) | ConvertFrom-Json)) } catch { $threw = $true }
    Should $threw "refused: $(($b.Keys | ForEach-Object { $_ }) -join ',')"
  }
}
Test 'update: a newer version is found, shown and notified once (click opens Settings > Updates)' {
  New-Env @{}; $M.Http[$UpApi] = New-UpRelease
  $s = Invoke-TsUpdateCheck -IfDue -Notify -Now ([datetime]'2026-12-07T10:00:00')
  ShouldEq $s.Available.version '9.9.9' 'available'; ShouldEq (Count 'toast*update*-> tradesecretscontrol:updates') 1 'toast with link'
  ShouldEq (Get-TsUpdateStatus).Available.version '9.9.9' 'kept for the windows'
  [void](Invoke-TsUpdateCheck -Notify -Now ([datetime]'2026-12-08T11:00:00'))
  ShouldEq (Count 'toast*') 1 'not notified again for the same version'
  $M.Http[$UpApi] = New-UpRelease '9.9.10'; [void](Invoke-TsUpdateCheck -Notify -Now ([datetime]'2026-12-09T12:00:00'))
  ShouldEq (Count 'toast*') 2 'a newer version is notified once'
}
Test 'update: automatic checks happen at most once a day, never when turned off, and not for the same or older version' {
  New-Env @{}; $M.Http[$UpApi] = New-UpRelease $TsVersion
  $s = Invoke-TsUpdateCheck -IfDue -Notify -Now ([datetime]'2026-12-07T10:00:00')
  Should (-not $s.Available) 'same version: nothing available'; ShouldEq (Count 'toast*') 0 'no toast'
  ShouldEq (Count 'http*') 1 'checked once'
  [void](Invoke-TsUpdateCheck -IfDue -Notify -Now ([datetime]'2026-12-08T09:59:00')); ShouldEq (Count 'http*') 1 'not again within 24 hours'
  [void](Invoke-TsUpdateCheck -IfDue -Notify -Now ([datetime]'2026-12-08T10:00:00')); ShouldEq (Count 'http*') 2 'again after 24 hours'
  New-Env @{ updateNotifications = $false }; $M.Http[$UpApi] = New-UpRelease
  [void](Invoke-TsUpdateCheck -IfDue -Notify -Now ([datetime]'2026-12-10T10:00:00')); ShouldEq (Count 'http*') 2 'off: no automatic check'
  $s = Invoke-TsUpdateCheck -Notify -Now ([datetime]'2026-12-10T10:00:00')
  ShouldEq $s.Available.version '9.9.9' 'Check for updates still works'; ShouldEq (Count 'toast*') 0 'off: no notification'
}
Test 'update: network failures, rate limits and bad answers are explained, kept quiet and retried after 6 hours' {
  New-Env @{}
  $M.Http[$UpApi] = { $x = New-Object Exception('GitHub request failed: NameResolutionFailure'); $x.Data['HttpStatus'] = 0; throw $x }
  $s = Invoke-TsUpdateCheck -IfDue -Notify -Now ([datetime]'2026-12-07T10:00:00')
  ShouldLike $s.Error "Couldn't reach GitHub*" 'offline'; ShouldEq (Count 'toast*') 0 'no toast for a failed check'
  [void](Invoke-TsUpdateCheck -IfDue -Now ([datetime]'2026-12-07T15:59:00')); ShouldEq (Count 'http*') 1 'not retried within 6 hours'
  $M.Http[$UpApi] = { $x = New-Object Exception('GitHub request failed: ProtocolError'); $x.Data['HttpStatus'] = 403; throw $x }
  $s = Invoke-TsUpdateCheck -IfDue -Now ([datetime]'2026-12-07T16:00:00'); ShouldLike $s.Error '*limiting requests*' 'rate limit'
  $M.Http[$UpApi] = '<html>not json'; $s = Invoke-TsUpdateCheck -Now ([datetime]'2026-12-07T17:00:00'); ShouldLike $s.Error "*couldn't be read*" 'invalid answer'
  $M.Http[$UpApi] = New-UpRelease '9.9.9' @{ prerelease = $true }; $s = Invoke-TsUpdateCheck -Now ([datetime]'2026-12-07T18:00:00')
  ShouldLike $s.Error '*not a stable release*' 'prerelease ignored'; Should (-not $s.Available) 'nothing offered'
}
Test 'update: download is verified, then extracted into its own folder (nothing installed)' {
  $u = New-UpCase
  $folder = Save-TsUpdate $u.Rel $u.P $u.Dest
  ShouldEq $folder (Join-Path $u.Dest 'TradeSecretsController-9.9.9') 'folder'
  Should (Test-Path (Join-Path $folder 'Setup.cmd')) 'Setup.cmd extracted'; ShouldEq $u.P.Received $u.Zip.Size 'progress reached the full size'
  Should (-not (Get-ChildItem $u.Dest -Filter '*.download-*')) 'no leftovers'
  ShouldLike (Get-Content (Get-TsLogFile) -Raw) "*verified version 9.9.9 (SHA-256 $($u.Zip.Hash.ToUpper()))*" 'logged with the checksum'
  ShouldEq (Save-TsUpdate $u.Rel $u.P $u.Dest) $folder 'downloading the same version again reuses the folder'
}
Test 'update: a checksum mismatch deletes the download and extracts nothing' {
  $u = New-UpCase -Hash ('0' * 64); $threw = $null
  try { [void](Save-TsUpdate $u.Rel $u.P $u.Dest) } catch { $threw = $_.Exception.Message }
  ShouldLike $threw "*didn't pass verification*nothing was installed*" 'explained'
  Should (-not (Test-Path $u.Dest)) 'nothing extracted'
  Should (-not (Get-ChildItem (Join-Path $TsRoot 'updates') -File)) 'download deleted'
}
Test 'update: missing checksum, incomplete or failed downloads and unsafe ZIPs are refused' {
  $u = New-UpCase; $M.Http[$u.Rel.sumsUrl] = 'abc  other.zip'; $e = $null
  try { [void](Save-TsUpdate $u.Rel $u.P $u.Dest) } catch { $e = $_.Exception.Message }; ShouldLike $e "*doesn't list*can't be verified*" 'no checksum'
  $u = New-UpCase; $u.Rel.zipSize = $u.Zip.Size + 10; $e = $null
  try { [void](Save-TsUpdate $u.Rel $u.P $u.Dest) } catch { $e = $_.Exception.Message }; ShouldLike $e '*incomplete*' 'truncated download'
  $u = New-UpCase; $M.Http[$u.Rel.zipUrl] = { $x = New-Object Exception('GitHub request failed: Timeout'); $x.Data['HttpStatus'] = 0; throw $x }; $e = $null
  try { [void](Save-TsUpdate $u.Rel $u.P $u.Dest) } catch { $e = $_.Exception.Message }; ShouldLike $e "Couldn't reach GitHub*" 'network failure'
  Should (-not (Get-ChildItem (Join-Path $TsRoot 'updates') -File)) 'no partial file kept'
  $u = New-UpCase -Entries @('TradeSecretsController-9.9.9/Setup.cmd', 'TradeSecretsController-9.9.9/../evil.txt'); $e = $null
  try { [void](Save-TsUpdate $u.Rel $u.P $u.Dest) } catch { $e = $_.Exception.Message }; ShouldLike $e '*unexpected layout*' 'path outside the folder'
  Should (-not (Test-Path (Join-Path $u.Dest 'evil.txt'))) 'nothing written outside'; Should (-not (Get-ChildItem $u.Dest -ErrorAction SilentlyContinue)) 'nothing extracted'
  $u = New-UpCase; New-Item -ItemType Directory -Force (Join-Path $u.Dest 'TradeSecretsController-9.9.9') | Out-Null; $e = $null
  try { [void](Save-TsUpdate $u.Rel $u.P $u.Dest) } catch { $e = $_.Exception.Message }; ShouldLike $e '*already exists*' 'never extracts over another folder'
}
Test 'update: the real downloader refuses anything but GitHub addresses' {
  $e = $null; try { & $Real.Http 'https://example.com/x.zip' } catch { $e = $_.Exception.Message }
  ShouldLike $e 'not a GitHub address*' 'other site'
  $e = $null; try { & $Real.Http 'http://github.com/x' } catch { $e = $_.Exception.Message }; ShouldLike $e 'not a GitHub address*' 'plain http'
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
# Installer tests run real install.ps1/uninstall.ps1 in child processes, but only ever against throwaway things: a copy of
# the scripts in the temp folder, TSC_DATA_DIR there, shortcuts in a temp folder (TSC_SHORTCUT_DIR), and a unique task
# folder (\TscTest-xxxxxxxx\, also the only folder the installer may look at: TSC_TASK_SCAN_PATH), removed afterwards.
# The copies keep automatic scheduling off, so even if a throwaway task fires it does nothing.
function New-TsCopy([string]$Dir) {
  New-Item -ItemType Directory -Force $Dir | Out-Null
  foreach ($n in @(Get-Content (Join-Path $Src 'MANIFEST.txt') | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })) { Copy-Item -LiteralPath (Join-Path $Src $n) $Dir }
  $Dir
}
function New-TsSandbox {
  $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
  $box = @{ TaskPath = "\TscTest-$id\"; Dir = (Join-Path $TestRoot "inst-$id"); Lnk = (Join-Path $TestRoot "inst-$id\links"); LinkKey = "HKCU:\Software\TscTest-$id\tradesecretscontrol" }
  New-Item -ItemType Directory -Force $box.Lnk | Out-Null
  $box.Env = { param($data) @{ TSC_DATA_DIR = $data; TSC_TASK_SCAN_PATH = $box.TaskPath; TSC_SHORTCUT_DIR = $box.Lnk; TSC_LINK_KEY = $box.LinkKey; TSC_TEST_MODE = '1' } }.GetNewClosure()
  $box
}
function Remove-TsSandbox($box) {
  Remove-Item -LiteralPath (Split-Path $box.LinkKey) -Recurse -Force -ErrorAction SilentlyContinue
  Get-ScheduledTask -TaskPath $box.TaskPath -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false -ErrorAction SilentlyContinue
  try { $svc = New-Object -ComObject Schedule.Service; $svc.Connect(); $svc.GetFolder('\').DeleteFolder($box.TaskPath.Trim('\'), 0) } catch { }
}
function Get-SandboxTasks($box) { @(Get-ScheduledTask -TaskPath $box.TaskPath -ErrorAction SilentlyContinue) }
function Get-TaskFolder($t) { Get-TsScriptFolder "`"$($t.Actions[0].Execute)`" $($t.Actions[0].Arguments)" 'ts-scheduler.ps1' }
function Get-LinkFolders($box) { $sh = New-Object -ComObject WScript.Shell; @(Get-ChildItem $box.Lnk -Filter *.lnk | ForEach-Object { Get-TsScriptFolder $sh.CreateShortcut($_.FullName).Arguments 'TradeSecretsControl.ps1' }) }

Test 'install: -PlanOnly changes nothing' {
  $box = New-TsSandbox; $dir = Join-Path $box.Dir 'data'
  $r = Run-Child "& '$Src\install.ps1' -PlanOnly | Out-String" (& $box.Env $dir)
  ShouldEq $r.Code 0 'exit code'; ShouldLike $r.Out '*Plan for the copy*Nothing is changed*' 'plan printed'; ShouldLike $r.Out '*schedule: every 5 min*' 'task definition printed'
  Should (-not (Test-Path (Join-Path $dir 'config.json'))) 'no settings written'
  ShouldEq @(Get-SandboxTasks $box).Count 0 'no task'; ShouldEq @(Get-ChildItem $box.Lnk).Count 0 'no shortcut'
}
Test 'install: an incomplete copy or a damaged VERSION is refused before anything is written' {
  $box = New-TsSandbox
  $a = New-TsCopy (Join-Path $box.Dir 'partial'); Remove-Item (Join-Path $a 'ts-scheduler.ps1')
  $r = Run-Child "& '$a\install.ps1' -ExePath '$FakeExe'" (& $box.Env $a)
  Should ($r.Code -ne 0) 'fails'; ShouldLike $r.Out '*incomplete (missing: ts-scheduler.ps1)*' 'names the missing file'
  Should (-not (Test-Path (Join-Path $a 'config.json'))) 'no settings written'
  $b = New-TsCopy (Join-Path $box.Dir 'badver'); Set-Content (Join-Path $b 'VERSION') 'one point oh'
  $r = Run-Child "& '$b\install.ps1' -PlanOnly" (& $box.Env $b)
  Should ($r.Code -ne 0) 'fails'; ShouldLike $r.Out '*VERSION file*damaged*' 'explains'
  ShouldEq @(Get-SandboxTasks $box).Count 0 'no task'
}
Test 'install: install, repair, update from another folder (settings carried over), no duplicates, -Status, uninstall' {
  $box = New-TsSandbox
  try {
    # Old copy A in portable mode (settings next to the scripts), like an install made before 1.0.0.
    $a = New-TsCopy (Join-Path $box.Dir 'old'); $ea = & $box.Env $a
    Write-TsJson (Join-Path $a 'config.json') ([pscustomobject]@{ enabled = $false; exePath = $FakeExe; taskPath = $box.TaskPath; launchAtET = '09:15' })
    Write-TsJson (Join-Path $a 'state.json') ([pscustomobject]@{ day = '2026-12-07'; history = @(@{ at = '2026-12-07T09:10:41'; outcome = 'ok'; text = 'Started automatically.' }) })
    Set-Content (Join-Path $a 'controller.log') 'old log line'
    $r = Run-Child "& '$a\install.ps1'" $ea; ShouldEq $r.Code 0 "install: $($r.Out)"
    $r = Run-Child "& '$a\install.ps1'" $ea; ShouldEq $r.Code 0 "repair: $($r.Out)"
    $t = @(Get-SandboxTasks $box); ShouldEq $t.Count 1 'one task after repair'
    ShouldEq $t[0].Settings.MultipleInstances 'IgnoreNew' 'one instance'; Should (Test-TsSameFolder (Get-TaskFolder $t[0]) $a) 'task runs A'
    $l = @(Get-LinkFolders $box); ShouldEq $l.Count 1 'one shortcut'; Should (Test-TsSameFolder $l[0] $a) 'shortcut opens A'

    # New copy B with its own (empty) data folder: plan first, then the update.
    $b = New-TsCopy (Join-Path $box.Dir 'new'); $eb = & $box.Env $b
    $r = Run-Child "& '$b\install.ps1' -PlanOnly | Out-String" $eb; ShouldEq $r.Code 0 "plan: $($r.Out)"
    ShouldLike $r.Out "*copy settings, state and technical log from $a*" 'plan shows the carry-over'; ShouldLike $r.Out '*update task*' 'plan updates the task'
    Should (-not (Test-Path (Join-Path $b 'config.json'))) 'plan wrote nothing'; Should (Test-TsSameFolder (Get-TaskFolder @(Get-SandboxTasks $box)[0]) $a) 'plan left the task'
    $r = Run-Child "& '$b\install.ps1'" $eb; ShouldEq $r.Code 0 "update: $($r.Out)"
    $cb = Read-TsJson (Join-Path $b 'config.json'); ShouldEq $cb.launchAtET '09:15' 'settings carried over'; ShouldEq $cb.taskPath $box.TaskPath 'task folder carried over'
    ShouldEq @((Read-TsJson (Join-Path $b 'state.json')).history).Count 1 'state carried over'; ShouldEq (Get-Content (Join-Path $b 'controller.log')) 'old log line' 'log carried over'
    Should (Test-Path (Join-Path $a 'config.json')) 'old copy unchanged'
    $t = @(Get-SandboxTasks $box); ShouldEq $t.Count 1 'still one task'; Should (Test-TsSameFolder (Get-TaskFolder $t[0]) $b) 'task now runs B'
    $l = @(Get-LinkFolders $box); ShouldEq $l.Count 1 'still one shortcut'; Should (Test-TsSameFolder $l[0] $b) 'shortcut now opens B'
    $cmd = (Get-Item -LiteralPath "$($box.LinkKey)\shell\open\command").GetValue('')
    Should (Test-TsSameFolder (Get-TsScriptFolder $cmd 'TradeSecretsControl.ps1') $b) "notification link opens B ($cmd)"; ShouldLike $cmd '*-Open Updates' 'link opens Settings > Updates'
    Should ($cmd -notlike '*%1*') 'the link passes nothing on'; ShouldEq (Get-ItemProperty -LiteralPath $box.LinkKey).'URL Protocol' '' 'registered as a link'

    $r = Run-Child "& '$b\install.ps1' -Status | Out-String" $eb; ShouldEq $r.Code 0 "status: $($r.Out)"
    ShouldLike $r.Out "*This copy*$b (version $TsVersion)*" 'status: this copy and version'
    ShouldLike $r.Out "*Scheduler task*$($box.TaskPath)Trade Secrets scheduler*runs the copy in $b (this copy), version $TsVersion*" 'status: task'
    ShouldLike $r.Out "*Shortcut*$b (this copy)*" 'status: shortcut'

    # A second scheduler task (another copy) is refused unless -ReplaceExisting.
    $d = New-TsTaskDefinition $a
    Register-ScheduledTask -TaskPath $box.TaskPath -TaskName 'Other scheduler' -Action $d.Action -Trigger $d.Trigger -Settings $d.Settings -Principal $d.Principal | Out-Null
    $r = Run-Child "& '$b\install.ps1'" $eb; Should ($r.Code -ne 0) 'refused'; ShouldLike $r.Out '*Another Trade Secrets scheduler task exists*Other scheduler*' 'explains'
    ShouldEq @(Get-SandboxTasks $box).Count 2 'nothing removed when refused'
    $r = Run-Child "& '$b\install.ps1' -ReplaceExisting" $eb; ShouldEq $r.Code 0 "replace: $($r.Out)"
    $t = @(Get-SandboxTasks $box); ShouldEq $t.Count 1 'one task after -ReplaceExisting'; ShouldEq $t[0].TaskName 'Trade Secrets scheduler' 'the configured one'

    # Uninstall from the old copy leaves the task that runs B; uninstall from B removes it and keeps the data.
    $r = Run-Child "& '$a\uninstall.ps1'" $ea; ShouldEq $r.Code 0 "uninstall A: $($r.Out)"; ShouldLike $r.Out '*task left in place*' 'A leaves B''s task'
    ShouldEq @(Get-SandboxTasks $box).Count 1 'task kept'; Should (Test-Path -LiteralPath $box.LinkKey) 'A leaves B''s notification link'
    $r = Run-Child "& '$b\uninstall.ps1'" $eb; ShouldEq $r.Code 0 "uninstall B: $($r.Out)"
    ShouldEq @(Get-SandboxTasks $box).Count 0 'task removed'; ShouldEq @(Get-ChildItem $box.Lnk).Count 0 'shortcut removed'
    Should (-not (Test-Path -LiteralPath $box.LinkKey)) 'notification link removed'
    Should (Test-Path (Join-Path $b 'config.json')) 'data kept'
    $r = Run-Child "& '$b\uninstall.ps1' -RemoveData" $eb; ShouldEq $r.Code 0 "remove data: $($r.Out)"
    Should (-not (Test-Path (Join-Path $b 'config.json')) -and -not (Test-Path (Join-Path $b 'state.json'))) 'data removed'
    Should (Test-Path (Join-Path $b 'install.ps1')) 'scripts kept'
  } finally { Remove-TsSandbox $box }
}
Test 'uninstall: never removes a task that does not run this controller' {
  $box = New-TsSandbox
  try {
    $act = New-ScheduledTaskAction -Execute "$env:WINDIR\System32\cmd.exe" -Argument '/c rem'
    Register-ScheduledTask -TaskPath $box.TaskPath -TaskName 'Other app task' -Action $act -Settings (New-ScheduledTaskSettingsSet) | Out-Null
    $a = New-TsCopy (Join-Path $box.Dir 'u'); $ea = & $box.Env $a
    Set-Content (Join-Path $a 'config.json') (@{ taskPath = $box.TaskPath; taskName = 'Other app task' } | ConvertTo-Json) -Encoding UTF8
    $r = Run-Child "& '$a\uninstall.ps1'" $ea; ShouldEq $r.Code 0 "uninstall: $($r.Out)"
    ShouldLike $r.Out "*doesn't run ts-scheduler.ps1*" 'explains'; ShouldEq @(Get-SandboxTasks $box).Count 1 'foreign task kept'
    Set-Content (Join-Path $a 'config.json') (@{ taskPath = '\Microsoft\Windows\Defrag\'; taskName = 'ScheduledDefrag' } | ConvertTo-Json) -Encoding UTF8
    $r = Run-Child "& '$a\uninstall.ps1'" $ea; ShouldLike $r.Out '*unexpected task location*' 'refuses a Windows task location'
    Set-Content (Join-Path $a 'config.json') (@{ taskPath = $box.TaskPath; taskName = 'Other app task'; exePath = $FakeExe } | ConvertTo-Json) -Encoding UTF8
    $r = Run-Child "& '$a\install.ps1' -NoShortcut" $ea; Should ($r.Code -ne 0) "install refuses: $($r.Out)"; ShouldLike $r.Out "*already exists and doesn't run this controller*" 'explains'
    $t = @(Get-SandboxTasks $box); ShouldEq $t.Count 1 'still one task'; ShouldLike $t[0].Actions[0].Execute '*cmd.exe' 'foreign task unchanged'
  } finally { Remove-TsSandbox $box }
}

# ================= version and release package =================
Test 'version: VERSION, ts-common and CHANGELOG agree' {
  $v = ([IO.File]::ReadAllText((Join-Path $Src 'VERSION'))).Trim()
  Should ($v -match '^\d+\.\d+\.\d+$') "semantic version (is '$v')"; ShouldEq $TsVersion $v 'ts-common reads VERSION'
  $log = [IO.File]::ReadAllText((Join-Path $Root 'CHANGELOG.md'))
  Should ($log -match '(?m)^## \[Unreleased\]') 'an Unreleased section'
  ShouldEq ([regex]::Matches($log, '(?m)^## \[\d+\.\d+\.\d+\](?! - \d{4}-\d{2}-\d{2})').Count) 0 'every version section is dated'
  $rel = @([regex]::Matches($log, '(?m)^## \[(\d+\.\d+\.\d+)\] - ') | ForEach-Object { [version]$_.Groups[1].Value })
  if ($rel -contains [version]$v) { ShouldEq $rel[0] $v 'VERSION is the newest released section' }
  else {
    if ($rel) { Should ([version]$v -gt ($rel | Sort-Object -Descending | Select-Object -First 1)) 'VERSION is newer than every release' }
    $un = [regex]::Match($log, '(?ms)^## \[Unreleased\][^\n]*\n(.*?)(?=^## )').Groups[1].Value
    Should ($un -match '(?m)^- ') 'the unreleased version has CHANGELOG entries'
  }
}
Test 'release: prepare-release dates the Unreleased section and release-notes extracts it' {
  $dir = Join-Path $TestRoot 'release'; New-Item -ItemType Directory -Force (Join-Path $dir 'src') | Out-Null
  # A sample changelog with an Unreleased entry (the real one may have an empty Unreleased section right after a release).
  Set-Content (Join-Path $dir 'CHANGELOG.md') "# Changelog`n`n## [Unreleased]`n`n### Added`n- something new`n`n## [1.0.0] - 2026-12-10`n- first`n`n[Unreleased]: x`n" -Encoding UTF8
  Copy-Item (Join-Path $Src 'VERSION') (Join-Path $dir 'src')
  $r = Run-Child "& '$Root\tools\prepare-release.ps1' -Version 9.8.7 -Date 2030-01-02 -Root '$dir'"; ShouldEq $r.Code 0 "prepare: $($r.Out)"
  ShouldEq ([IO.File]::ReadAllText((Join-Path $dir 'src\VERSION'))).Trim() '9.8.7' 'VERSION bumped'
  $log = [IO.File]::ReadAllText((Join-Path $dir 'CHANGELOG.md'))
  ShouldLike $log '*## `[Unreleased`]*## `[9.8.7`] - 2030-01-02*' 'dated section under a new Unreleased'
  $r = Run-Child "& '$Root\tools\release-notes.ps1' -Version 9.8.7 -Root '$dir'"; ShouldEq $r.Code 0 "notes: $($r.Out)"; ShouldLike $r.Out '*### Added*' 'notes'
  $r = Run-Child "& '$Root\tools\release-notes.ps1' -Version 9.9.9 -Root '$dir'"; Should ($r.Code -ne 0) 'unknown version fails'
}
Test 'package: the ZIP holds exactly the runtime files and docs, and installs from where it is extracted' {
  $out = Join-Path $TestRoot 'dist'
  $p = & (Join-Path $Root 'tools\package.ps1') -OutDir $out -PassThru
  $top = "TradeSecretsController-$TsVersion"
  ShouldEq (Split-Path $p.Zip -Leaf) "$top.zip" 'name carries VERSION'
  $want = @(Get-Content (Join-Path $Src 'MANIFEST.txt') | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') }) + 'README.md', 'LICENSE', 'CHANGELOG.md'
  ShouldEq (@(Compare-Object ($want | ForEach-Object { "$top/$_" }) $p.Files).Count) 0 "exact contents ($($p.Files -join ', '))"
  ShouldEq ([IO.File]::ReadAllText($p.Sums)) "$((Get-FileHash $p.Zip -Algorithm SHA256).Hash.ToLowerInvariant())  $top.zip`n" 'SHA256SUMS.txt'
  $x = Join-Path $TestRoot 'extracted'; Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($p.Zip, $x)
  $box = New-TsSandbox; $e = & $box.Env (Join-Path $x "$top\data")
  $r = Run-Child "& '$x\$top\install.ps1' -PlanOnly | Out-String" $e; ShouldEq $r.Code 0 "plan from the ZIP: $($r.Out)"; ShouldLike $r.Out "*version $TsVersion*" 'plan'
  $r = Run-Child "& '$x\$top\install.ps1' -Status | Out-String" $e; ShouldEq $r.Code 0 "status from the ZIP: $($r.Out)"; ShouldLike $r.Out '*Scheduler task     none found*' 'status'
}

# ================= UI render smoke test =================
if (-not $SkipUi) {
  Test 'ui: scroll bars are thin, hidden until the list is hovered or has keyboard focus, and scrolling still works' {
    $probe = @'
Add-Type -AssemblyName PresentationFramework
$ui = Get-Content -Raw '__SRC__'
$ast = [Management.Automation.Language.Parser]::ParseInput($ui, [ref]$null, [ref]$null)
$asg = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and "$($n.Left)" -in '$script:Theme', '$script:Dur', '$styles' }, $false)
foreach ($a in $asg) { . ([scriptblock]::Create($a.Extent.Text)) }
$x = '<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Width="200" Height="120"><Window.Resources>' + $styles + '</Window.Resources><ScrollViewer x:Name="SV" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" VerticalScrollBarVisibility="Auto"><StackPanel><Button x:Name="B" Height="40"/><Border Height="600"/></StackPanel></ScrollViewer></Window>'
$w = [Windows.Markup.XamlReader]::Parse($x); $w.ShowActivated = $false; $w.Left = -3000; $w.Show(); $w.UpdateLayout()
$sv = $w.FindName('SV'); $sv.ApplyTemplate() | Out-Null
$find = { param($v) for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($v); $i++) { $c = [Windows.Media.VisualTreeHelper]::GetChild($v, $i); if ($c -is [Windows.Controls.Primitives.ScrollBar] -and $c.Orientation -eq 'Vertical') { return $c }; $r = & $find $c; if ($r) { return $r } } }
$sb = & $find $sv; $o1 = $sb.Opacity
$w.FindName('B').Focus() | Out-Null; $w.Dispatcher.Invoke([Action]{}, 'Background'); $o2 = $sb.Opacity
$sv.ScrollToVerticalOffset(100); $w.UpdateLayout(); $off = $sv.VerticalOffset
"$($sb.ActualWidth)|$o1|$o2|$off"; $w.Close()
'@
    $r = Run-Child ($probe -replace '__SRC__', (Join-Path $Src 'TradeSecretsControl.ps1'))
    ShouldEq $r.Out '6|0|1|100' 'width | hidden | shown with keyboard focus | still scrolls'
  }
  Test 'ui: every window renders at 100/125/150 % without clipped text' {
    $out = Join-Path $TestRoot 'shots'
    $rows = & (Join-Path $Root 'tools\render-screenshots.ps1') -OutDir $out -PassThru
    ShouldEq @($rows).Count 54 'renders'  # 18 scenarios x 3 scales
    $hi = @($rows | Where-Object { $_.Scenario -eq 'memory-high' })[0].MemoryTip
    ShouldLike $hi.Tip '*high from 3,000 MB, over the limit above 4,000 MB*restarts are off*' 'memory tooltip in the window'
    ShouldEq $hi.Help $hi.Tip 'screen-reader help text'; ShouldEq $hi.Duration 30000 'tooltip stays long enough to read'
    $bad = @($rows | Where-Object Clipped -ne 'none'); Should ($bad.Count -eq 0) "no clipping ($($bad | ForEach-Object { "$($_.Scenario) $($_.Scale): $($_.Clipped)" }))"
  }
}

# ---------------- summary ----------------
Remove-Item $TestRoot -Recurse -Force -ErrorAction SilentlyContinue
$failed = @($Results | Where-Object { -not $_.Ok })
Write-Host ("`n{0} passed, {1} failed ({2:N1} s)" -f ($Results.Count - $failed.Count), $failed.Count, (($Results | Measure-Object Ms -Sum).Sum / 1000))
if ($failed) { exit 1 }
exit 0
