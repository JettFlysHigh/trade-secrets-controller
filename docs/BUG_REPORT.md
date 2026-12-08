# Excessive WebView2 memory growth during extended uptime

## What I noticed

I usually leave Trade Secrets running for days at a time. After about 13 days (Nov 24 – Dec 7, 2026)
my PC was noticeably short on memory. Most of it was held by one WebView2 process belonging to Trade
Secrets: **about 7 GB of private memory**. When I restarted the app, that process came back at
**165 MB** and about 7 GB of RAM was freed. The app itself kept working normally the whole time; there
were no crashes or errors.

I had a PC monitor recording memory every 5 minutes, so I could look at how it built up. Over the
last six days of that run, the WebView2 memory grew by **roughly half a gigabyte per day**.

## Environment

| | |
|---|---|
| Trade Secrets | **v1.3.35** (shown next to the app name). `Trade Secrets.exe` is 59,202,560 bytes, dated 2026-11-20, SHA-256 `BBA49D2C7E802C4E66701EF7F85EBB9DA530C35963E183F0744A59CB7810F0BF` |
| WebView2 Runtime | 158.0.4370.61 (Evergreen) |
| Windows | Windows 11 Pro, build 26300, x64, 32 GB RAM |
| How I use it | Started once and left running; bot started during market hours; window usually minimized |

## Measurements

**Confirmed** (measured directly; data in [`evidence/`](evidence/)):

- **Before and after a restart.** The largest WebView2 process under `Trade Secrets.exe` was 7,049 MB
  of private memory before the restart and 165–166 MB for the first 30 minutes after it. Windows' available-memory counter went up by
  about 7.2 GB (I read that one live and didn't log it, so there's no raw data for it).
- **It was real RAM, not just reserved memory.** In a 10-minute check before the restart, that
  process had about 7,030 MB private memory and about 6,610 MB working set.
- **Daily growth.** The total for all WebView2 processes on my PC (hourly averages, all times UTC):

  | Day (UTC) | Dec 2 | Dec 3 | Dec 4 | Dec 5 | Dec 6 |
  |---|---|---|---|---|---|
  | Average MB | 5,210 | 5,765 | 6,198 | 6,788 | 7,355 |
  | Change | | +555 | +433 | +590 | +567 |

  After the restart the same total was 511 MB, so other apps account for roughly 0.35–0.5 GB of
  these numbers and the rest was Trade Secrets.
- **Nothing external was touching the app.** My controller wasn't running yet during Dec 2–6, so
  no tool was polling the status endpoint or using UI Automation on the window while it grew.
- **It still grows within a single day.** On Dec 7 the bot ran one full session (started 09:10 ET,
  closed 16:10 ET). The renderer was 313 MB after the start, held at about 320–345 MB until early
  afternoon, then climbed steadily to 460 MB by 15:59 ET. Closing the app released it. The daily
  shutdown keeps this from piling up across days, but the underlying growth is still there.

**Estimates** (my extrapolation, not measured):

- Around 3.5 GB per week of continuous uptime, assuming the rate above holds. I only have six days of
  detailed data, and it hadn't levelled off by the end of them.

**Not verified:**

- Whether the growing process is specifically the `--type=renderer` process. It was by far the largest
  WebView2 process under Trade Secrets, which is almost always the renderer, but my monitor didn't
  record command lines at the time. The measurement script in this repo now does.
- Whether the rate depends on activity (number of alerts, trades or log lines). I only have my own
  setup and usage pattern.

## How to reproduce

1. Start Trade Secrets, start the bot, and leave it running (minimized is fine).
2. Log the memory every 15 minutes with the read-only script in this repo (Windows PowerShell):

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\measure-renderer.ps1 -IntervalMinutes 15
   ```

   It records the renderer's private memory and working set, plus the total for all of the app's
   WebView2 processes, to `renderer-memory.csv`.
3. On my PC the increase is clear within a day or two.
4. Restart the app and compare.

## Ideas for narrowing it down

Since the memory is held by the page rather than the app's host process, my guess is that something
in the page keeps growing. It might be a log or alert list, chart data, DOM rows, or event listeners
and timers that get added again on reconnects. That's only a guess from the outside.

If DevTools can be opened on the WebView2 (for example with
`WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS=--auto-open-devtools-for-tabs`, or
`CoreWebView2.OpenDevToolsWindow()` in a debug build):

- Two heap snapshots a few hours apart, compared in the *Comparison* view, should show what's
  accumulating.
- The *Performance monitor* panel's "DOM Nodes" and "JS event listeners" counters are a quick way to
  spot steady growth.

## Possible fixes

In case they're useful:

- Capping in-memory logs, alert lists or chart series (keeping only the last N entries, and removing
  their DOM rows too).
- Making sure listeners, intervals and subscriptions are cleaned up on reconnect or re-render.
- As a stopgap, reloading the page or recreating the WebView2 after the bot stops for the day. This is
  what my controller effectively does by closing the app every evening. It caps the buildup at one
  session; it doesn't remove the leak.

## Evidence

- [`evidence/webview2-total-hourly-utc.csv`](evidence/webview2-total-hourly-utc.csv): hourly totals,
  Dec 1–7.
- [`evidence/renderer-memory-samples.csv`](evidence/renderer-memory-samples.csv): the process before
  and after the restart.
- [`evidence/renderer-live-day-2026-12-07-utc.csv`](evidence/renderer-live-day-2026-12-07-utc.csv): the
  renderer every 15 minutes through one full scheduled session.
- [`evidence/EVIDENCE.md`](evidence/EVIDENCE.md): how each number was collected.

These contain only memory counters and timestamps. I didn't decompile, inspect or modify the app.
