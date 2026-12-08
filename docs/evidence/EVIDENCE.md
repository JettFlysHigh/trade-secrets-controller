# How the memory data was collected

Times are UTC. The files contain only memory counters and timestamps.

**`webview2-total-hourly-utc.csv`**: the private memory (`PrivateMemorySize64`) of every
`msedgewebview2.exe` process on my PC, added together. A PC health monitor sampled it about every
5 minutes; the file has hourly averages from Dec 1, 03:00 (when that monitor started) to Dec 7, 11:00.
Trade Secrets had been running since Nov 24 and was restarted at about 09:55 on Dec 7, so the 09:00
hour mixes before and after. Other apps' WebView2 processes are included in the total; after the
restart it was 511 MB.

**`renderer-memory-samples.csv`**: the private memory of the largest `msedgewebview2.exe` process
descended from `Trade Secrets.exe` (found through the parent-process chain), from a separate local
monitor. One sample before the restart and four in the 30 minutes after it. Command lines weren't
recorded, so the process type wasn't captured.

**`renderer-live-day-2026-12-07-utc.csv`**: the same counter from the same monitor, every 15 minutes
through the first full scheduled session (Dec 7, 14:14 to 21:14 UTC, which is 09:14 to 16:14 ET). The
controller opened the app at 09:10 ET and closed it at 16:10 ET; the last row is 0 because the app was
closed by then.

**Working-set check**: before the restart I sampled that process 21 times, 30 seconds apart. It
held about 7,030 MB private memory and about 6,610 MB working set, so the memory really was in RAM.
These raw samples aren't included.

**To reproduce**: [`tools/measure-renderer.ps1`](../../tools/measure-renderer.ps1) logs the renderer
(identified by `--type=renderer`), its working set, and the total of the app's WebView2 processes.
It only reads standard Windows process counters.
