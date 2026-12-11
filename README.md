# Trade Secrets Controller

[![Latest release](https://img.shields.io/github/v/release/JettFlysHigh/trade-secrets-controller?sort=semver)](https://github.com/JettFlysHigh/trade-secrets-controller/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![CI](https://github.com/JettFlysHigh/trade-secrets-controller/actions/workflows/ci.yml/badge.svg)](https://github.com/JettFlysHigh/trade-secrets-controller/actions/workflows/ci.yml)

Automatic market-hours scheduling for the Trade Secrets trading bot on Windows. A small scheduled task starts the bot
before the open on NYSE trading days, shuts it down once it's idle after the close, and stays out of the way when you
take over. A compact control window shows what is happening and lets you start, stop, pause and configure it. It runs
on Windows PowerShell, which is built into Windows: nothing else to install, no administrator rights, no telemetry.

> **Unofficial.** This project isn't affiliated with or endorsed by the makers of Trade Secrets. It contains no Trade
> Secrets code. It only presses the app's own buttons and reads its local status.

**Contents:** [Download and install](#download-and-install) · [Screenshots](#screenshots) · [Features](#features) ·
[Requirements](#requirements) · [Using it](#using-it) · [Configuration](#configuration) ·
[Update, repair, rollback and uninstall](#update-repair-rollback-and-uninstall) ·
[Known issues and limitations](#known-issues-and-limitations) · [Troubleshooting](#troubleshooting) ·
[What it accesses](#what-it-accesses) · [Security](#security) · [Documentation](#documentation) · [For developers](#for-developers)

## Download and install

1. Get the bot itself from its official releases page,
   [Freebie-Frenzy/rsa-frenzy-releases](https://github.com/Freebie-Frenzy/rsa-frenzy-releases/releases/latest)
   (the Windows file is `trade-secrets-windows-x64.exe`). Put it anywhere you like; renaming it (for example to
   `Trade Secrets.exe`) is fine.
2. Download **`TradeSecretsController-<version>.zip`** from the
   [latest release of this project](https://github.com/JettFlysHigh/trade-secrets-controller/releases/latest)
   (under **Assets**). Tip: right-click the ZIP > **Properties** > tick **Unblock** > **OK** before extracting, so
   Windows doesn't warn about each script. Optional check: in Windows PowerShell,
   `Get-FileHash .\TradeSecretsController-<version>.zip` must match the line in the release's `SHA256SUMS.txt`.
   Each release's notes link its VirusTotal file report (v1.0.1:
   [0 of 64 engines flagged it](https://www.virustotal.com/gui/file/6d901cbe985a019c0760d33b0df9d8f765b009c6e60ea512885567bec2cd11ea),
   2026-12-11).
3. Extract it to a folder where it can stay and only you can change, for example
   `%LOCALAPPDATA%\Programs\TradeSecretsController-<version>` (not Downloads if you clean that folder: the scheduled
   task runs the scripts from there). Avoid a new folder directly under `C:\`: other accounts on the PC can write there,
   and Setup warns if they can.
4. In that folder, double-click **`Setup.cmd`**. It:
   - checks that the folder is complete;
   - finds the bot (it looks on your Desktop, in Downloads, Documents, Program Files and `%LOCALAPPDATA%\Programs` for
     `trade-secrets-windows-x64.exe` or `Trade Secrets.exe`);
   - registers the scheduled task and adds **Trade Secrets Control** to the Start menu and the desktop;
   - opens Trade Secrets Control.
5. In Trade Secrets Control, click **Turn on**. From now on the bot starts and stops by itself on trading days.

Optional: pin it with Start > All apps > right-click **Trade Secrets Control** > **Pin to Start**.

**If Setup can't find the bot** (it's somewhere else, or there's more than one copy), it says so. Either start the bot
once and run Setup again, or tell it where the bot is, in Windows PowerShell inside the folder:

```powershell
.\Setup.cmd -ExePath "D:\Apps\Trading\Trade Secrets.exe"
```

Running from a clone of this repository works the same way: the runtime files are in [`src`](src).

<details><summary>What Setup sets up (for the curious)</summary>

- A Windows scheduled task, `\TradeSecretsController\Trade Secrets scheduler`, that runs a quick check every 5 minutes
  while you're signed in. It needs no administrator rights and opens no window.
- `Trade Secrets Control` shortcuts in the Start menu (All apps) and on the desktop.
- Settings, state and the activity log in `%LOCALAPPDATA%\TradeSecretsController`, or next to the scripts if a
  `config.json` is already there ("portable" mode).

`.\Setup.cmd -PlanOnly` shows all of this, and the task definition, without changing anything. If you ever remove the
task, clicking **Turn on** in Trade Secrets Control sets it up again.
</details>

## Screenshots

| Before the open | Running | Paused after a manual stop |
|---|---|---|
| ![Control window before the open](screenshots/before-open.png) | ![Control window while the bot is running](screenshots/running.png) | ![Control window paused for the day](screenshots/paused.png) |

<sub>Rendered from the real control window code with simulated data, so no real account or session appears. More
states: [market closed](screenshots/closed.png) · [holiday](screenshots/holiday.png) ·
[early close](screenshots/early-close.png) · [starting](screenshots/starting.png) · [stopping](screenshots/stopping.png) ·
[high memory](screenshots/memory-high.png) · [problem](screenshots/error.png) · [Settings](screenshots/settings.png) ·
[Activity](screenshots/activity.png) · [150 % scaling](screenshots/running@150.png).</sub>

The window shows the **Bot** and the **Schedule** as two separate statuses, the **Scheduled start** or
**Scheduled shutdown** with a countdown over today's market session, the **Last activity** and the bot's
**Page memory**, and two separate controls: **Start/Stop bot** and **Pause/Resume schedule**.

## Features

- **Starts the bot on trading days** at 09:10 ET and confirms it's actually running, with up to two retries five
  minutes apart.
- **Shuts it down after the close** (16:10 ET, or 13:10 on early-close days), but only once the bot isn't processing
  an alert or trade. If it's still busy at the shutdown deadline (19:00 ET), it's left running and you get a
  notification.
- **NYSE calendar built in.** Weekends, holidays and early closes are handled, in Eastern Time from any time zone,
  including daylight saving.
- **You stay in charge.** Stop the bot yourself and automation pauses until the next trading day. An app you opened by
  hand is never started or stopped during the session.
- **Fails safe.** If the bot's status can't be read and verified, nothing gets stopped. Daily limits prevent restart
  loops.
- **Recovers** from a crash or a PC restart during the session (once you're signed in again).
- **A compact control window** with status, the next automatic action and a countdown, today's market hours, memory
  use and recent activity, plus Start, Stop, Pause and Settings.
- **Safe installs and updates.** Setup checks that the folder is complete, never creates a second task or duplicate
  shortcuts, keeps your settings, and `Setup.cmd -Status` shows what's installed.

## Requirements

- Windows 10 version 2004 or later, or Windows 11.
- Windows PowerShell 5.1 (built into those Windows versions).
- The Trade Secrets bot ([official releases](https://github.com/Freebie-Frenzy/rsa-frenzy-releases/releases/latest)).
- You must be signed in to Windows for the automatic start and stop (the bot is a desktop app).

## Using it

| You want | Do this |
|---|---|
| Turn automatic scheduling on (first time) | Trade Secrets Control > **Turn on** |
| Off for 24 hours | **Pause** (then **Resume**, or it resumes by itself) |
| Off until you turn it back on | **Settings** > switch off **Start and stop automatically** > **Save**. The task keeps running but does nothing. |
| Start or stop the bot now | **Start bot** / **Stop bot**. If the bot is busy when you click Stop, you're asked before anything is interrupted. A manual stop pauses automation until the next trading day. |
| See what happened | **Activity** (recent actions and the activity log) and **Details** (technical information for troubleshooting) |
| Stop the task entirely | Windows PowerShell: `Disable-ScheduledTask -TaskPath '\TradeSecretsController\' -TaskName 'Trade Secrets scheduler'` (`Enable-ScheduledTask` undoes it) |
| Remove everything | Double-click `Uninstall.cmd` (see [below](#update-repair-rollback-and-uninstall)) |

How the automatic start and stop works:

- The scheduled task checks every 5 minutes, **with no window open**. Neither Trade Secrets Control nor the bot has to
  be running; the task opens and starts the bot at 09:10 ET on trading days and stops and closes it after the close.
- It only runs while you're **signed in to Windows**. After a restart that stops at the sign-in screen, nothing happens
  until you sign in; the next 5-minute check then catches up (including the 09:15 and 09:20 retries).
- If you stop or close the bot yourself, it stays off until the next trading day.

## Configuration

**Settings** in the control window has the start time, the latest automatic start, the wait after the close, the
shutdown deadline and the optional memory-triggered restart (off by default). All times are Eastern. The installed
version is shown at the bottom.

Everything is stored in `config.json` in the data folder: `%LOCALAPPDATA%\TradeSecretsController` (paste that into
File Explorer's address bar), or the controller's own folder in portable mode. **Details** in the control window and
`.\Setup.cmd -Status` show which folder is used. Advanced options are edited in that file; see
[`src/config.example.json`](src/config.example.json) for all keys:

| Key | Default | Meaning |
|---|---|---|
| `exePath` | found by Setup | Full path of the bot's `.exe` |
| `launchAtET` / `lastLaunchAtET` | `09:10` / `15:30` | Automatic start time, and no automatic (re)starts after this |
| `closeAfterMinutes` / `closeGiveUpAtET` | `10` / `19:00` | Wait after the close, and the shutdown deadline |
| `maxLaunchesPerDay` / `maxStartAttemptsPerDay` | `3` / `3` | Daily limits (no restart loops) |
| `memoryRestartDuringSession` / `memoryRestartLimitMB` | `false` / `4000` | Optional restart while idle during market hours when the page memory is above the limit |
| `extraHolidays` / `extraEarlyCloses` | `[]` | `yyyy-MM-dd` NYSE closures or 13:00 ET closes the built-in calendar misses |
| `taskPath` / `taskName` | `\TradeSecretsController\` / `Trade Secrets scheduler` | Where the scheduled task lives (run Setup again after changing them) |

Invalid settings are refused with a message naming the setting; until they're fixed the scheduler does nothing.

## Update, repair, rollback and uninstall

Your settings and activity log are kept in every case below unless you explicitly remove them.

- **Update:** download the new release ZIP, extract it to a new folder (for example
  `%LOCALAPPDATA%\Programs\TradeSecretsController-1.1.0`) and double-click `Setup.cmd` there. The scheduled task and the shortcuts
  move to the new folder (updated in place, never duplicated). Settings in `%LOCALAPPDATA%\TradeSecretsController` are
  used as they are; settings kept next to the old copy's scripts (portable mode) are copied to the new data folder,
  and the old folder isn't changed. Keep the old folder until you're happy with the new version, then delete it.
  Extracting over the existing folder and running `Setup.cmd` again also works.
- **Repair:** double-click `Setup.cmd` again in the installed folder. It re-registers the task and the shortcuts and
  keeps your settings.
- **Rollback:** double-click `Setup.cmd` in the previous version's folder (or extract the previous release's ZIP
  again). The task and shortcuts point back to that copy; settings are kept.
- **Uninstall:** double-click `Uninstall.cmd` in the installed folder. It removes the scheduled task and the shortcuts;
  Trade Secrets itself isn't touched. Settings and the activity log stay so a reinstall picks them up. To delete them
  too, run `.\Uninstall.cmd -RemoveData` in Windows PowerShell inside the folder. Then delete the folder.
- **Check what's installed:** `.\Setup.cmd -Status` shows the installed version, the install and data folders, the
  task state and last result, and the shortcuts. `.\Setup.cmd -PlanOnly` shows what Setup would do, without changing
  anything.

Two copies never run side by side: if Setup finds a scheduler task of another copy under a different task name or
folder, it stops and explains. Uninstall that copy first, or run `.\Setup.cmd -ReplaceExisting` to replace it.
`Uninstall.cmd` in an old folder leaves the task alone once it runs a newer copy.

## Known issues and limitations

- **Trade Secrets' memory keeps growing while it runs.** Left running for about 13 days, its WebView2 process reached
  about **7 GB** on my PC, growing roughly **0.4–0.6 GB per day**; restarting brought it back to **165 MB**. That's the
  bot's own issue, reported in [docs/BUG_REPORT.md](docs/BUG_REPORT.md). The daily shutdown stops it from piling up
  across days, but it's a mitigation, not a fix: memory still grows within each session.
- **Signed in only.** The scheduled task runs only while you're signed in to Windows, because the bot is a desktop app.
- **Depends on the app's buttons and status.** It drives the app's window through Windows UI Automation. If a future
  Trade Secrets update renames the Start or Stop buttons or changes the status endpoint, the controller stops acting
  rather than guess: you'll see "Status unavailable" or a failed start in Activity.
- **No guarantee that a stop never meets a new alert.** "Idle" means the bot reports it's waiting for alerts. Before an
  automatic or normal Stop, the controller needs that in a first reading and again at least 2 seconds later, in a final
  check made after the window is restored and the Stop button is found, immediately before it presses Stop. An alert
  that arrives in the moment between that last reading and the press (one local status request plus the button press;
  expected well under a second, not measured against the real app) can't be detected from outside the app. Only Trade
  Secrets itself could make "stop when idle" atomic. A confirmed **Stop anyway** skips the idle checks by design.
- **External UI automation, not an integration.** The controller can only see what the app shows and reports. It can't
  tell whether a brokerage order is in flight beyond the bot's own `current_action`, and it can't prevent the app from
  misbehaving. Treat it as a convenience scheduler, not as a trading safety system.
- **Time zones.** The 5-minute checks land exactly on 09:10 and 16:10 ET in time zones whose offset from Eastern Time
  is a whole number of 5-minute steps (all US zones).
- **Live verification so far:** a full live trading day went cleanly on Dec 7, 2026: it opened the app and started the
  bot at 09:10 ET on the first attempt (verified through the status), checked it every 5 minutes through the session,
  and stopped and closed it at 16:10 ET once idle (verified). The renderer was 313 MB after the start and 460 MB just
  before the close; closing the app released it. Recovery from a real crash or a PC restart hasn't happened during a
  scheduled day yet; it's covered by the automated tests only.
- **Unsigned scripts.** The release contains plain PowerShell and batch scripts (readable, not code-signed), so Windows
  may warn about files from the internet; see the Unblock tip in [Download and install](#download-and-install).

## Troubleshooting

| Symptom | What to do |
|---|---|
| Not sure what's installed or which folder is used | `.\Setup.cmd -Status` (Windows PowerShell, in the controller's folder) |
| "This folder is incomplete (missing: ...)" | The ZIP wasn't fully extracted. Extract the whole ZIP again and run `Setup.cmd` from that folder. |
| "Another Trade Secrets scheduler task exists" | Another copy is installed. Run `Uninstall.cmd` in that copy's folder, or `.\Setup.cmd -ReplaceExisting` to replace it. |
| Setup says the bot's path is NOT SET | Start the bot once and run Setup again, or `.\Setup.cmd -ExePath "C:\...\Trade Secrets.exe"`. |
| Banner "The scheduler isn't installed" | Double-click `Setup.cmd` (or click **Turn on**). |
| Banner "The scheduler hasn't run in the last 15 minutes" or "disabled in Task Scheduler" | `.\Setup.cmd -Status` shows the task state and last result; `Setup.cmd` repairs the task; `Enable-ScheduledTask` re-enables it. |
| "Status unavailable" | The app is open but isn't answering its local status; nothing is stopped automatically. Restart Trade Secrets; if it persists after a Trade Secrets update, open an issue. |
| "Settings can't be used: ..." | `config.json` has an invalid value and the message names it. Fix it in the data folder (see Details), or delete `config.json` and run Setup again for the defaults. |
| Windows warns about each script / "Windows protected your PC" | Unblock the ZIP before extracting (see [Download and install](#download-and-install)). |
| Something else | **Activity** and **Details** in the control window, and the activity log (`controller.log` in the data folder). Please leave account details out of any issue you open. |

## What it accesses

| | |
|---|---|
| **Runs as** | Your Windows user, with normal rights. No administrator rights, no service, no driver. |
| **Trade Secrets** | Presses the app's own **Start**, **Stop** and **Close window** buttons (Windows UI Automation; if there's no Close window button, the standard window Close), and launches the app from the path you set. Never changes its files, settings, strategies or accounts. Setup looks for the app's `.exe` on your Desktop and in Downloads, Documents, Program Files and `%LOCALAPPDATA%\Programs`. |
| **Bot status** | Requests `http://127.0.0.1:5671/api/status` on your own PC and uses only the `started` and `current_action` fields, and only when the port's listener belongs to the bot's own process tree (read from Windows' TCP listener table). The response also contains the bot's log messages, which can contain account details: they're received but never used, stored or logged. `current_action` (for example "Waiting for Monitor Alerts") does appear in the activity log. |
| **Processes and system** | The Windows process list (ids, parents and names), command lines of WebView2 processes only (to find the bot's page renderer and its memory use), the PC's boot time, and the file times in Trade Secrets' own crash-log folder (`%APPDATA%\Trade Secrets\logs\crash_logs`, to notice a crash); never their contents. |
| **Scheduled task** | One task in your own Task Scheduler folder (`\TradeSecretsController\`), every 5 minutes while you're signed in. |
| **Files** | Its settings, state and activity log in `%LOCALAPPDATA%\TradeSecretsController` (or next to the scripts in portable mode), plus Start menu and desktop shortcuts. |
| **Network** | None beyond the local status request above. No downloads, no updates fetched, no analytics, **no telemetry**. |
| **Notifications** | Windows toast notifications on your PC only. |

Everything is plain, readable PowerShell; the release ZIP is built from this repository by GitHub Actions and published
with a `SHA256SUMS.txt`.

## Security

Please report security problems privately through
[GitHub Security Advisories](https://github.com/JettFlysHigh/trade-secrets-controller/security/advisories/new); see
[SECURITY.md](SECURITY.md). The controller never changes Trade Secrets' files, settings or strategies, and never uses,
stores or logs the bot's log messages, which can contain account details: it only reads the `started` and
`current_action` status fields.

## Documentation

- [Excessive WebView2 memory growth during extended uptime](docs/BUG_REPORT.md): measurements, reproduction steps and
  evidence ([how the data was collected](docs/evidence/EVIDENCE.md)).
- [Native automatic scheduling and bot lifecycle management](docs/NATIVE_SCHEDULING.md): the feature I'd love to see
  built in, and how this controller works.
- [CHANGELOG.md](CHANGELOG.md): what changed in each version. [docs/RELEASING.md](docs/RELEASING.md): how versions and
  releases are made.

## For developers

| | |
|---|---|
| [`src/Setup.cmd`](src/Setup.cmd), [`src/Uninstall.cmd`](src/Uninstall.cmd) | Double-click wrappers for [`install.ps1`](src/install.ps1) / [`uninstall.ps1`](src/uninstall.ps1) |
| [`src/ts-common.ps1`](src/ts-common.ps1) | Scheduling logic, calendar, status checks and UI Automation |
| [`src/ts-scheduler.ps1`](src/ts-scheduler.ps1) | What the scheduled task runs; `-DryRun` shows the next decision without acting |
| [`src/TradeSecretsControl.ps1`](src/TradeSecretsControl.ps1) | The control window (WPF, built into Windows) |
| [`src/VERSION`](src/VERSION), [`src/MANIFEST.txt`](src/MANIFEST.txt) | The version (single source) and the files an installation needs |
| [`tests/run-tests.ps1`](tests/run-tests.ps1) | Tests against a mocked bot, clock and status; no real app, brokerage or network. The installer tests use script copies in the temp folder and a throwaway task folder that they delete. |
| [`tools/package.ps1`](tools/package.ps1) | Builds and checks the release ZIP and `SHA256SUMS.txt` (see [releasing](docs/RELEASING.md)) |
| [`tools/render-screenshots.ps1`](tools/render-screenshots.ps1) | Regenerates the screenshots and checks for clipped text at 100/125/150 % |
| [`tools/measure-renderer.ps1`](tools/measure-renderer.ps1) | Read-only memory logger for reproducing the leak |

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\run-tests.ps1
```

GitHub Actions runs the tests and builds the package on every push; pushing a `vX.Y.Z` tag publishes a release.
Measured on my PC, the control window uses about 190 MB of RAM while open. Each 5-minute scheduler run takes under a
second and then exits.

## How this was made

I'm a Trade Secrets user. I built this for myself after noticing that the app's memory kept growing the longer it ran,
and because I wanted the bot running every trading morning without having to be at my PC. I'm sharing it in case it's
useful to the developers or to other users. I designed and tested it with a lot of help from an AI coding assistant
(Claude), which wrote much of the code and documentation under my direction. The measurements come from my own PC.

## License

[MIT](LICENSE). Use, change or adapt any of it however you like. "Trade Secrets" is a third-party product and belongs
to its owners.
