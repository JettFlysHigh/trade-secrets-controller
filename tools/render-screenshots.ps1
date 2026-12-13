# Renders the documentation screenshots from the real control window code with simulated data
# (tests/fixtures/ui-fixture.ps1), at 100 %, 125 % and 150 % scaling, and reports any clipped text.
# Nothing real is read or changed: each scenario uses its own temporary data folder and the fixture replaces every
# bot-facing function. Usage (Windows PowerShell):  powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\render-screenshots.ps1
# The README's top image, screenshots/running-large.png, is the 'running' scenario at 150 % (-KeepScaled writes it as
# running@150.png; it is renamed because some viewers mishandle '@' in file names).
param([string]$OutDir = (Join-Path $PSScriptRoot '..\screenshots'), [double[]]$Scales = @(1.0, 1.25, 1.5), [switch]$KeepScaled, [switch]$PassThru)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$ps = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
$ui = Join-Path $root 'src\TradeSecretsControl.ps1'
$fixture = Join-Path $root 'tests\fixtures\ui-fixture.ps1'
New-Item -ItemType Directory -Force $OutDir | Out-Null
$scratch = Join-Path ([IO.Path]::GetTempPath()) ("tsc-shots-" + [guid]::NewGuid().ToString('N').Substring(0, 8))

$hist = @(
  @{ at = '2026-12-07T09:10:41'; outcome = 'ok'; text = 'Bot started — scheduled start.' }
  @{ at = '2026-12-04T16:10:22'; outcome = 'ok'; text = 'Bot stopped — scheduled shutdown.' }
  @{ at = '2026-12-04T09:10:38'; outcome = 'ok'; text = 'Bot started — scheduled start.' }
  @{ at = '2026-12-03T16:10:19'; outcome = 'ok'; text = 'Bot stopped — scheduled shutdown.' }
  @{ at = '2026-12-03T09:15:44'; outcome = 'ok'; text = 'Bot started — scheduled start.' }
  @{ at = '2026-12-03T09:12:05'; outcome = 'fail'; text = "Automatic start failed: Trade Secrets opened, but its status didn't respond within 2 minutes. Retrying in 5 minutes." }
)
$cfg = [ordered]@{ enabled = $true; launchAtET = '09:10'; lastLaunchAtET = '15:30'; closeAfterMinutes = 10; closeGiveUpAtET = '17:00'
  maxLaunchesPerDay = 3; maxStartAttemptsPerDay = 3; memoryRestartDuringSession = $false; memoryRestartLimitMB = 4000 }
# Simulated update check results (update.json): up to date, and a newer version available.
$current = ([IO.File]::ReadAllText((Join-Path $root 'src\VERSION'))).Trim(); $vv = [version]$current; $next = "$($vv.Major).$($vv.Minor).$($vv.Build + 1)"
$rel = { param($v) @{ version = $v; page = "https://github.com/JettFlysHigh/trade-secrets-controller/releases/tag/v$v"; zipName = "TradeSecretsController-$v.zip"
  zipUrl = "https://github.com/JettFlysHigh/trade-secrets-controller/releases/download/v$v/TradeSecretsController-$v.zip"; zipSize = 61440
  sumsUrl = "https://github.com/JettFlysHigh/trade-secrets-controller/releases/download/v$v/SHA256SUMS.txt"; sumsSize = 99 } }
$upToDate = @{ checkedAt = '2026-12-07T10:30:00'; nextCheckAt = '2026-12-08T10:30:00'; latest = (& $rel $current) }
$newer = @{ checkedAt = '2026-12-07T10:30:00'; nextCheckAt = '2026-12-08T10:30:00'; latest = (& $rel $next); notified = $next }
$scenarios = @(
  @{ name = 'before-open'; window = 'Main'; fx = @{ now = '2026-12-07T08:52:00'; running = $false }
     cfg = @{}; state = @{ day = '2026-12-07'; lastRun = '2026-12-07T08:50:00'; last = $hist[1]; history = @($hist[1..5]) } }
  @{ name = 'running'; window = 'Main'; fx = @{ now = '2026-12-07T10:42:00'; running = $true; started = $true; action = 'Waiting for Monitor Alerts'; rendererMB = 412 }
     cfg = @{}; state = @{ day = '2026-12-07'; lastRun = '2026-12-07T10:40:00'; ownedPid = 4242; startedByScheduler = $true; launches = 1; startAttempts = 1; last = $hist[0]; history = $hist } }
  @{ name = 'paused'; window = 'Main'; fx = @{ now = '2026-12-07T11:05:00'; running = $false }
     cfg = @{ overrideDate = '2026-12-07' }; state = @{ day = '2026-12-07'; lastRun = '2026-12-07T11:05:00'
       last = @{ at = '2026-12-07T11:03:12'; outcome = 'ok'; text = 'Bot manually stopped — automation paused for today.' }; history = @(@{ at = '2026-12-07T11:03:12'; outcome = 'ok'; text = 'Bot manually stopped — automation paused for today.' }) + $hist } }
  @{ name = 'closed'; window = 'Main'; fx = @{ now = '2026-12-12T13:20:00'; running = $false }
     cfg = @{}; state = @{ day = '2026-12-12'; lastRun = '2026-12-12T13:20:00'; last = $hist[1]; history = $hist } }
  @{ name = 'starting'; window = 'Main'; fx = @{ now = '2026-12-07T09:10:20'; running = $true; started = $false; action = 'Loading' }
     cfg = @{}; state = @{ day = '2026-12-07'; lastRun = '2026-12-07T09:10:00'; busy = @{ kind = 'start'; pid = $PID; at = '2026-12-07T09:10:02' }; last = $hist[1]; history = $hist } }
  @{ name = 'stopping'; window = 'Main'; fx = @{ now = '2026-12-07T16:10:20'; running = $true; started = $true; action = 'Waiting for Monitor Alerts'; rendererMB = 2380 }
     cfg = @{}; state = @{ day = '2026-12-07'; lastRun = '2026-12-07T16:10:00'; busy = @{ kind = 'stop'; pid = $PID; at = '2026-12-07T16:10:02' }; last = $hist[0]; history = $hist } }
  @{ name = 'error'; window = 'Main'; fx = @{ now = '2026-12-07T10:42:00'; running = $true; status = 'unavailable'; rendererMB = 4310 }
     cfg = @{}; state = @{ day = '2026-12-07'; lastRun = '2026-12-07T10:20:00'; last = $hist[5]; history = $hist } }
  @{ name = 'holiday'; window = 'Main'; fx = @{ now = '2026-12-25T10:00:00'; running = $false }
     cfg = @{}; state = @{ day = '2026-12-25'; lastRun = '2026-12-25T10:00:00'; last = $hist[1]; history = $hist } }
  @{ name = 'early-close'; window = 'Main'; fx = @{ now = '2026-11-27T11:30:00'; running = $true; started = $true; action = 'Waiting for Monitor Alerts'; rendererMB = 640 }
     cfg = @{}; state = @{ day = '2026-11-27'; lastRun = '2026-11-27T11:30:00'; ownedPid = 4242; startedByScheduler = $true; launches = 1; startAttempts = 1; last = $hist[0]; history = $hist } }
  @{ name = 'memory-high'; window = 'Main'; fx = @{ now = '2026-12-07T14:20:00'; running = $true; started = $true; action = 'Waiting for Monitor Alerts'; rendererMB = 3420 }
     cfg = @{}; state = @{ day = '2026-12-07'; lastRun = '2026-12-07T14:20:00'; ownedPid = 4242; startedByScheduler = $true; launches = 1; startAttempts = 1; last = $hist[0]; history = $hist } }
  @{ name = 'settings'; window = 'Settings'; fx = @{ now = '2026-12-07T10:42:00'; running = $false }; cfg = @{}; state = @{}; update = $upToDate }
  @{ name = 'update-available'; window = 'Main'; fx = @{ now = '2026-12-07T10:42:00'; running = $true; started = $true; action = 'Waiting for Monitor Alerts'; rendererMB = 412 }
     cfg = @{}; state = @{ day = '2026-12-07'; lastRun = '2026-12-07T10:40:00'; ownedPid = 4242; startedByScheduler = $true; launches = 1; startAttempts = 1; last = $hist[0]; history = $hist }; update = $newer }
  @{ name = 'settings-update'; window = 'Settings'; fx = @{ now = '2026-12-07T10:42:00'; running = $false }; cfg = @{}; state = @{}; update = $newer }
  @{ name = 'settings-downloading'; window = 'Settings'; fx = @{ now = '2026-12-07T10:42:00'; running = $false; update = @{ phase = 'downloading'; received = 27648; total = 61440 } }; cfg = @{}; state = @{}; update = $newer }
  @{ name = 'settings-verified'; window = 'Settings'; fx = @{ now = '2026-12-07T10:42:00'; running = $false; update = @{ phase = 'ready'; folder = 'C:\Apps\TradeSecretsController' } }; cfg = @{}; state = @{}; update = $newer }
  @{ name = 'settings-failed'; window = 'Settings'; fx = @{ now = '2026-12-07T10:42:00'; running = $false; update = @{ phase = 'failed'; error = "The download didn't pass verification: its SHA-256 checksum doesn't match the one published with the release. It was deleted and nothing was installed." } }; cfg = @{}; state = @{}; update = $newer }
  # checkOnly: rendered for the clipping check but not saved, since the window shows real local folder paths.
  @{ name = 'details'; window = 'Details'; checkOnly = $true; fx = @{ now = '2026-12-07T10:42:00'; running = $true; started = $true; action = 'Waiting for Monitor Alerts'; rendererMB = 412 }
     cfg = @{}; state = @{ day = '2026-12-07'; lastRun = '2026-12-07T10:40:00'; ownedPid = 4242; startedByScheduler = $true; launches = 1; startAttempts = 1; last = $hist[0]; history = $hist } }
  @{ name = 'activity'; window = 'Activity'; fx = @{ now = '2026-12-07T10:42:00'; running = $false }; cfg = @{}; state = @{ history = $hist } }
)
$report = @()
try {
  foreach ($sc in $scenarios) {
    $dir = Join-Path $scratch $sc.name; New-Item -ItemType Directory -Force $dir | Out-Null
    $c = [ordered]@{}; foreach ($k in $cfg.Keys) { $c[$k] = $cfg[$k] }; foreach ($k in $sc.cfg.Keys) { $c[$k] = $sc.cfg[$k] }
    $c | ConvertTo-Json | Set-Content -Encoding utf8 (Join-Path $dir 'config.json')
    $sc.state | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 (Join-Path $dir 'state.json')
    $sc.fx | ConvertTo-Json -Depth 4 | Set-Content -Encoding utf8 (Join-Path $dir 'fixture.json')
    if ($sc.update) { $sc.update | ConvertTo-Json -Depth 4 | Set-Content -Encoding utf8 (Join-Path $dir 'update.json') }
    foreach ($scale in $Scales) {
      $suffix = if ($scale -eq 1) { '' } else { '@' + [int]($scale * 100) }
      $out = if ($scale -eq 1 -and -not $sc.checkOnly) { Join-Path $OutDir "$($sc.name).png" } else { Join-Path $scratch "$($sc.name)$suffix.png" }
      if ($KeepScaled -and $scale -ne 1 -and -not $sc.checkOnly) { $out = Join-Path $OutDir "$($sc.name)$suffix.png" }
      $env:TSC_DATA_DIR = $dir; $env:TSC_FIXTURE = Join-Path $dir 'fixture.json'; $env:TSC_TEST_MODE = '1'
      $res = & $ps -NoProfile -STA -ExecutionPolicy Bypass -File $ui -SnapshotPath $out -SnapshotScale $scale -Fixture $fixture -SnapshotWindow $sc.window
      if ($LASTEXITCODE) { throw "render failed for $($sc.name) at $scale" }
      $j = ($res | Select-Object -Last 1) | ConvertFrom-Json
      $report += [pscustomobject]@{ Scenario = $sc.name; Scale = "$([int]($scale * 100)) %"; Size = "$($j.Width)x$($j.Height)"
        Clipped = $(if (@($j.Clipped).Count) { @($j.Clipped) -join ' | ' } else { 'none' }); File = (Split-Path $out -Leaf); MemoryTip = $j.MemoryTip }
    }
  }
} finally {
  Remove-Item Env:\TSC_DATA_DIR, Env:\TSC_FIXTURE, Env:\TSC_TEST_MODE -ErrorAction SilentlyContinue
  Remove-Item $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
if ($PassThru) { $report } else { $report | Format-Table -AutoSize }
