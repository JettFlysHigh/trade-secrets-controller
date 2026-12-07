# Logs the memory of Trade Secrets' WebView2 processes to a CSV, to reproduce the growth described in docs/BUG_REPORT.md.
# Read-only: it only reads standard Windows process counters (no app data, no network). Stop it with Ctrl+C.
#
# Columns:
#   renderer_*              the bot's WebView2 renderer (msedgewebview2.exe descended from Trade Secrets.exe whose command
#                           line contains --type=renderer; the largest if there are several)
#   private_mb              private bytes (committed memory only this process can use)
#   working_set_mb          physical RAM currently mapped by the process (shows whether the memory is actually resident)
#   webview2_total_private_mb  private bytes of ALL the bot's WebView2 processes (browser, GPU, utility, renderers)
#
# Usage (Windows PowerShell):
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\measure-renderer.ps1 [-IntervalMinutes 15] [-OutFile .\renderer-memory.csv] [-Once]
param([int]$IntervalMinutes = 15, [string]$OutFile = (Join-Path (Get-Location) 'renderer-memory.csv'), [switch]$Once)

function Get-WebViewSample {
  $bot = @(Get-Process -Name 'Trade Secrets' -ErrorAction SilentlyContinue | ForEach-Object Id)
  if (-not $bot) { return $null }
  $all = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name, CommandLine)
  $ids = New-Object System.Collections.Generic.HashSet[int]; $bot | ForEach-Object { [void]$ids.Add($_) }
  do { $added = $false; foreach ($p in $all) { if ($ids.Contains([int]$p.ParentProcessId) -and $ids.Add([int]$p.ProcessId)) { $added = $true } } } while ($added)
  $wv = @($all | Where-Object { $_.Name -eq 'msedgewebview2.exe' -and $ids.Contains([int]$_.ProcessId) })
  $total = 0; $best = $null
  foreach ($p in $wv) {
    $g = Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue; if (-not $g) { continue }
    $total += $g.PrivateMemorySize64
    if ($p.CommandLine -match '--type=renderer(\s|$)' -and (-not $best -or $g.PrivateMemorySize64 -gt $best.PrivateMemorySize64)) { $best = $g }
  }
  [pscustomobject]@{ RendererPid = $best.Id; RendererPrivate = $best.PrivateMemorySize64; RendererWs = $best.WorkingSet64; Total = $total; Count = $wv.Count }
}

if (-not (Test-Path $OutFile)) { 'time,renderer_pid,renderer_private_mb,renderer_working_set_mb,webview2_total_private_mb,webview2_process_count' | Set-Content -Encoding ascii $OutFile }
if (-not $Once) { "Logging to $OutFile every $IntervalMinutes min. Ctrl+C to stop." }
while ($true) {
  $s = Get-WebViewSample
  $line = if ($s) {
    '{0},{1},{2},{3},{4},{5}' -f (Get-Date -Format s), $s.RendererPid, $(if ($s.RendererPid) { [int]($s.RendererPrivate / 1MB) }), $(if ($s.RendererPid) { [int]($s.RendererWs / 1MB) }), [int]($s.Total / 1MB), $s.Count
  } else { '{0},,,,,' -f (Get-Date -Format s) }
  Add-Content -Encoding ascii $OutFile $line; $line
  if ($Once) { break }
  Start-Sleep -Seconds ($IntervalMinutes * 60)
}
