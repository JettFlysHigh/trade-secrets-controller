# Trade Secrets Controller

[![Latest release](https://img.shields.io/github/v/release/JettFlysHigh/trade-secrets-controller?sort=semver)](https://github.com/JettFlysHigh/trade-secrets-controller/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![CI](https://github.com/JettFlysHigh/trade-secrets-controller/actions/workflows/ci.yml/badge.svg)](https://github.com/JettFlysHigh/trade-secrets-controller/actions/workflows/ci.yml)

A Windows add-on that starts the Trade Secrets trading bot before the market opens on trading days and shuts it down
after the close. A small control window shows what it's doing and lets you start, stop or pause it.

<p align="center"><img src="screenshots/running-large.png" width="384" alt="The Trade Secrets Control window while the bot is running"></p>

> **Unofficial.** This controller is a separate, free add-on made by a Trade Secrets user. It isn't made, endorsed or
> supported by the makers of Trade Secrets and contains none of their code. You still need the official **Trade
> Secrets** app; the controller only opens and closes it, presses its Start and Stop buttons, and reads its local
> status.

**Two programs:** **Trade Secrets** is the official trading bot app. **Trade Secrets Control** is this add-on: a
background scheduler plus a small window for viewing and managing it. You can open either one whenever you like; neither
turns the schedule off.

**[Download the latest version](https://github.com/JettFlysHigh/trade-secrets-controller/releases/latest)** (under **Assets**, choose `TradeSecretsController-<version>.zip`), then
follow [Install](#install).

**Contents:** [What it does](#what-it-does) · [Install](#install) · [Everyday use](#everyday-use) ·
[Update, repair, roll back, uninstall](#update-repair-roll-back-or-uninstall) · [Is it safe?](#is-it-safe) ·
[Known issues and limitations](#known-issues-and-limitations) · [Troubleshooting](#troubleshooting) ·
[Advanced](#advanced) · [Documentation](#documentation) · [For developers](#for-developers)

## What it does

- Starts the bot at 09:10 Eastern Time on trading days and confirms it started, with up to two retries 5 minutes
  apart. If Trade Secrets is closed it opens it; if it's already open it presses Start; if the bot is already running
  it leaves it alone.
- Shuts it down after the close (16:10 ET, or 13:10 on early-close days) once it isn't handling an alert or trade. If
  it's still busy at the shutdown deadline (17:00 ET by default, 14:00 on early-close days), it's never forced: it's
  left running and you get a notification.
- Knows the NYSE calendar: weekends, holidays and early closes, from any time zone.
- Respects your choice: if you stop the bot or close Trade Secrets during market hours, it stays off for the rest of
  that day. Starting it again yourself resumes automation. See
  [Using Trade Secrets yourself](#using-trade-secrets-yourself).
- Recovers from a crash or a PC restart during the session, once you're signed in again.
- Cautious by design: if it can't confirm the bot's status, it doesn't stop anything.

## Install

**You need:** Windows 10 (version 2004 or later) or Windows 11, and the official Trade Secrets app. No programming
knowledge, extra software or administrator rights are needed: the controller uses Windows PowerShell, which is part of
Windows.

1. **Get Trade Secrets** from its official releases page,
   [Freebie-Frenzy/rsa-frenzy-releases](https://github.com/Freebie-Frenzy/rsa-frenzy-releases/releases/latest)
   (the Windows file is `trade-secrets-windows-x64.exe`), if you don't have it yet. Keep it on your Desktop or in
   Downloads or Documents, and keep its name (`trade-secrets-windows-x64.exe`, or `Trade Secrets.exe`), so Setup can
   find it.
2. **Download the controller.** Open the [latest release](https://github.com/JettFlysHigh/trade-secrets-controller/releases/latest), scroll to **Assets** and click
   **`TradeSecretsController-<version>.zip`** (for example `TradeSecretsController-1.1.2.zip`). Don't use the
   "Source code" files: they're for developers.
3. **Verify and unblock the download.** Make sure you downloaded the ZIP from the official GitHub release page. You can
   review its VirusTotal report and optionally verify its digital fingerprint in the [Is it safe?](#is-it-safe)
   section below.

   Windows may display a security warning because the controller is not digitally signed. If you trust the download,
   right-click the ZIP, select **Properties**, tick **Unblock** if available, and click **OK** before extracting.

   If your antivirus detects a threat, do not run the file.
4. **Open the install folder.** Open File Explorer, click the address bar at the top, paste
   `%LOCALAPPDATA%\Programs` and press **Enter**. Then click the address bar again and copy the folder path it now
   shows (**Ctrl+C**). *(If Windows can't find that folder, paste `%LOCALAPPDATA%` instead, then right-click an empty
   space > **New** > **Folder**, name it `Programs` and open it.)*
5. **Extract the ZIP there.** Right-click the ZIP > **Extract All...**, click in the folder box, press **Ctrl+A** then
   **Ctrl+V** to paste the path you copied, and click **Extract**. A folder named `TradeSecretsController-<version>`
   appears.
6. **Run Setup.** Open that folder and double-click **`Setup.cmd`**. Setup shows its progress in a small black window and
   adds **Trade Secrets Control** to the Start menu and the desktop. Then the control window opens.
7. **Click Turn on schedule.** Automatic scheduling is now on: the bot starts and stops by itself on trading days.

Don't move, rename or delete this folder: the scheduled task runs the controller from it. Optional: Start > All apps > right-click
**Trade Secrets Control** > **Pin to Start**.

**Trade Secrets in another folder, or more than one copy?** Setup finds it on your Desktop and in Downloads,
Documents, Program Files and `%LOCALAPPDATA%\Programs`. If Setup says the bot's path is NOT SET, or that it found
several copies, open the copy you use and double-click `Setup.cmd` again: Setup remembers the copy that's open. You can
leave Trade Secrets open afterwards. A renamed file: see [Advanced](#advanced) (`-ExePath`).

### Using Trade Secrets yourself

You can open and use Trade Secrets whenever you like. Opening, minimizing or closing the **Trade Secrets Control**
window never changes anything: the schedule runs in the background either way.

- **Trade Secrets already open at the start time, bot not running:** the controller presses Start.
- **Bot already running at the start time** (you started it): nothing to do; it's left running and shut down after the
  close as usual.
- **You stop the bot, or close Trade Secrets, during market hours:** the controller takes that as "not today" and
  doesn't start it again that day (Activity says so). It's back to normal on the next trading day.
- **Changed your mind?** Click **Start bot** in the control window, or start the bot in Trade Secrets. Either way
  automation resumes, including the shutdown after the close. **Resume schedule** lifts the pause without starting the
  bot; it's then started at the next check (within 5 minutes).
- **Before market hours** (before 09:10 ET), opening and closing Trade Secrets doesn't count as stopping it.
- **A crash or a PC restart** doesn't count either: the controller opens and starts the bot again (Activity notes it,
  and a crash also sends a notification).

## Everyday use

Everything is done in the **Trade Secrets Control** window (Start menu or desktop).

| To... | Do this |
|---|---|
| Turn automatic scheduling on | **Turn on schedule** |
| Turn it off for 24 hours | **Pause schedule** (then **Resume schedule**, or it resumes by itself) |
| Turn it off until you turn it back on | **Settings** > switch off **Start and stop automatically** > **Save**. The scheduled task keeps running but does nothing. |
| Start or stop the bot now | **Start bot** / **Stop bot**. **Stop bot** also closes the Trade Secrets window. If the bot is busy, you're asked before anything is interrupted. Stopping the bot by hand during market hours pauses automation for the rest of the day; **Start bot** resumes it. |
| Change the start or shutdown times | **Settings** (all times are Eastern Time) |
| See what happened | **Activity** (recent actions) |
| Check the bot's memory | Hover over **Memory usage** for what it measures, the limits and whether automatic memory restarts are on |
| Get information for troubleshooting | **Settings** > **Technical details** (version, file locations, **Copy**, **View technical log**) |

Good to know:

- The control window doesn't need to be open, and opening or closing it has no effect. A Windows scheduled task checks
  every 5 minutes in the background, without opening a window.
- Your PC must be on, awake (not asleep) and **signed in to Windows** for the bot to start or stop (it's a desktop
  app). After sleep or a restart, nothing happens until the PC is awake and you're signed in; the next check then catches
  up.

<details><summary>More screenshots</summary>

**Before the open**<br>
<img src="screenshots/before-open.png" width="320" alt="Before the open">

**Paused after a manual stop**<br>
<img src="screenshots/paused.png" width="320" alt="Paused for the day">

**Market closed**<br>
<img src="screenshots/closed.png" width="320" alt="Market closed">

**Settings** (hover over a setting for more; updates and **Technical details** are at the bottom)<br>
<img src="screenshots/settings.png" width="320" alt="Settings">

**A new version is available** (the blue dot beside Settings, and Settings > Updates)<br>
<img src="screenshots/update-available.png" width="320" alt="Update available"> <img src="screenshots/settings-update.png" width="320" alt="Settings with an update available">

**Activity**<br>
<img src="screenshots/activity.png" width="320" alt="Activity">

Also: [holiday](screenshots/holiday.png) · [early close](screenshots/early-close.png) ·
[starting](screenshots/starting.png) · [stopping](screenshots/stopping.png) ·
[high memory](screenshots/memory-high.png) · [problem](screenshots/error.png) ·
[downloading an update](screenshots/settings-downloading.png) · [update verified](screenshots/settings-verified.png) ·
[download failed](screenshots/settings-failed.png). The screenshots are rendered from the
real control window code with simulated data, so no real account appears.
</details>

## Update, repair, roll back or uninstall

Your settings, Activity history and technical log are kept in every case unless you delete them. **Close the Trade Secrets Control
window first** (only one can be open at a time, so an old one would stay in front).

- **Update (easiest):** when a new version is out, a blue dot appears beside **Settings** (and you get one Windows
  notification). Click **Settings**, then **Download**. The controller downloads it from the official release,
  verifies it and extracts it into its own folder. Click **Open folder**, close the Trade Secrets Control window, and
  double-click **`Setup.cmd`**. You can also click **Check for updates** in Settings at any time.
- **Update (by hand):** download the new ZIP and repeat steps 3 to 6 of [Install](#install). Either way, the new
  version gets its own folder; Setup moves the scheduler and the shortcuts to it (it never makes duplicates). Once the
  new version works (**Settings** > Updates shows "Installed: v…"), you can delete the old folder.
- **Repair:** double-click `Setup.cmd` again in the installed folder.
- **Roll back:** double-click `Setup.cmd` in the previous version's folder (or download that version's ZIP from the
  [list of all releases](https://github.com/JettFlysHigh/trade-secrets-controller/releases), extract it the same way and
  run its `Setup.cmd`).
- **Uninstall:** double-click **`Uninstall.cmd`** in the installed folder. It removes the scheduler and the shortcuts;
  the Trade Secrets app isn't touched. Then delete the folder. To also delete your settings, Activity history and technical log, paste
  `%LOCALAPPDATA%` into File Explorer's address bar, press **Enter** and delete the `TradeSecretsController` folder.

## Is it safe?

The controller is a set of plain, readable PowerShell scripts. Each release is built from this repository by GitHub
Actions, checked automatically (tests and a package check; every change is also secret-scanned) and published with its
digital fingerprint.
That reduces risk, but no scan or check can guarantee that software is completely safe: read
[What it accesses](#what-it-accesses) and the [limitations](#known-issues-and-limitations) before you rely on it.

- **VirusTotal.** VirusTotal checks a file with dozens of antivirus programs. Version 1.1.2:
  [0 of 64 flagged it](https://www.virustotal.com/gui/file/27d50064fc38b3e90e5cd1e94c8a2455048d4cabc5838ba5738f56eec925a176) (scanned 2026-12-13). That means none of them recognized anything harmful, not that the
  file is guaranteed safe. Release notes link the report when one is available.
- **Digital fingerprint (SHA-256).** A fingerprint is a long code calculated from a file. If even one byte of the
  download changed, the fingerprint changes. It confirms the file is the one that was published; it can't tell you
  whether that file is safe. Each release lists it in `SHA256SUMS.txt`. Checking it is optional; see below.

<details><summary>Optional: check the download's fingerprint</summary>

1. Open your Downloads folder in File Explorer, click the address bar, type `powershell` and press **Enter**. A
   Windows PowerShell window opens in that folder.
2. Paste this (with your version number) and press **Enter**:

   ```powershell
   Get-FileHash .\TradeSecretsController-1.1.2.zip
   ```

3. Compare the long **Hash** value with the line for the same file in `SHA256SUMS.txt` on the
   [release page](https://github.com/JettFlysHigh/trade-secrets-controller/releases/latest) (upper or lower case doesn't matter). For 1.1.2 it's
   `27d50064fc38b3e90e5cd1e94c8a2455048d4cabc5838ba5738f56eec925a176`. If they're different, don't use the file:
   download it again from the release page.
</details>

### Windows security warnings

The controller isn't digitally signed (signing certificates cost money), so Windows may show a warning when you open
`Setup.cmd`, such as **"Windows protected your PC"** or **"Open File - Security Warning"**. That means Windows doesn't
recognize the file, not that it found a problem.

To avoid the warning, unblock the ZIP before extracting it, as described in [install step 3](#install). If you already
extracted it, delete the extracted folder, unblock the ZIP, then extract it again (step 5).

If Microsoft Defender or your antivirus detects a threat, do not run the file, and please [report it](SECURITY.md).

### What it accesses

| | |
|---|---|
| **Runs as** | Your Windows user, with normal rights. No administrator rights, no service, no driver. |
| **Trade Secrets** | Presses the app's own **Start**, **Stop** and **Close window** buttons (Windows UI Automation; if there's no Close window button, the standard window Close), and launches the app from the path you set. Never changes its files, settings, strategies or accounts. Setup looks for the app's `.exe` on your Desktop and in Downloads, Documents, Program Files and `%LOCALAPPDATA%\Programs`. |
| **Bot status** | Requests `http://127.0.0.1:5671/api/status` on your own PC and uses only the `started` and `current_action` fields, and only when the port's listener belongs to the bot's own process tree (read from Windows' TCP listener table). The response also contains the bot's log messages, which can contain account details: they're received but never used, stored or logged. `current_action` (for example "Waiting for Monitor Alerts") does appear in the technical log. |
| **Processes and system** | The Windows process list (ids, parents and names), command lines of WebView2 processes only (to find the bot's page renderer and its memory use), the PC's boot time, and the file times in Trade Secrets' own crash-log folder (`%APPDATA%\Trade Secrets\logs\crash_logs`, to notice a crash); never their contents. |
| **Scheduled task** | One task in your own Task Scheduler folder (`\TradeSecretsController\`), every 5 minutes while you're signed in. |
| **Files** | Its settings, state (including Activity history), technical log and last update check (`update.json`) in `%LOCALAPPDATA%\TradeSecretsController` (or next to the scripts in portable mode), plus Start menu and desktop shortcuts and a per-user `tradesecretscontrol:` link (so clicking an update notification opens Settings). A downloaded update goes in that folder's `updates` subfolder and is extracted to `%LOCALAPPDATA%\Programs\TradeSecretsController-<version>`. |
| **Network** | Besides the local status request above, only GitHub, for updates: with **Update notifications** on (the default), about once a day it asks GitHub's public API for this repository's latest release (`api.github.com`); when you click **Download** it downloads that release's ZIP and `SHA256SUMS.txt` from GitHub. No account, token, cookies or information about you or your PC are sent; GitHub sees your IP address, as with any visit. Turn **Update notifications** off in Settings to stop the automatic check (**Check for updates** then asks only when you click it). No analytics, **no telemetry**. |
| **Updates** | Never installed automatically. A download is kept only if its SHA-256 checksum matches the one published with the release; that shows the file is intact and unchanged, not that the software is safe, so you can also review the release notes and checksums on GitHub yourself. |
| **Notifications** | Windows toast notifications on your PC only (including one per new version, if update notifications are on). |

Report security problems privately through
[GitHub Security Advisories](https://github.com/JettFlysHigh/trade-secrets-controller/security/advisories/new); see
[SECURITY.md](SECURITY.md).

## Known issues and limitations

- **Trade Secrets' memory keeps growing while it runs.** Left running for about 13 days, its WebView2 process reached
  about **7 GB** on my PC, growing roughly **0.4–0.6 GB per day**; restarting brought it back to **165 MB**. That's the
  bot's own issue, reported in [docs/BUG_REPORT.md](docs/BUG_REPORT.md). The daily shutdown stops it from piling up
  across days, but it's a mitigation, not a fix: memory still grows within each session.
- **Signed in only.** The scheduled task runs only while you're signed in to Windows, because the bot is a desktop app.
- **Depends on the app's buttons and status.** It drives the app's window through Windows UI Automation. If a future
  Trade Secrets update renames the Start or Stop buttons or changes the status endpoint, the controller stops acting
  rather than guess: you'll see "Not responding" or a failed start in Activity.
- **A stop could, rarely, meet a brand-new alert.** The controller stops the bot only when it reports it's waiting
  for alerts: it checks twice, at least 2 seconds apart, the second time right before pressing Stop. Because it works
  from outside the app, checking and pressing are two separate steps, so an alert that arrives in the split second
  between them can't be seen (that gap hasn't been measured on the real app). Only Trade Secrets itself could rule
  this out completely. **Stop anyway** (which asks you to confirm) skips these checks by design.
- **External UI automation, not an integration.** The controller can only see what the app shows and reports. It can't
  tell whether a brokerage order is in flight beyond the bot's own `current_action`, and it can't prevent the app from
  misbehaving. Treat it as a convenience scheduler, not as a trading safety system.
- **Time zones.** The 5-minute checks land exactly on 09:10 and 16:10 ET in time zones whose offset from Eastern Time
  is a whole number of 5-minute steps (all US zones).
- **Live use so far:** on December 7–10, 2026 an earlier version started the bot at 09:10 ET and shut it down at
  16:10 ET every day, as scheduled (each confirmed through the bot's status). On December 7 the bot's memory was
  313 MB after the start and 460 MB just before the close; closing the app released it. On December 11 version 1.0.1
  couldn't find the Start button because of how the app runs as two processes; 1.0.2 fixed that, confirmed by
  pressing Start and Stop on the real app with the market closed. Recovery from a real crash or a PC restart hasn't happened during a
  scheduled day yet; it's covered by the automated tests only.
- **What counts as stopping it yourself.** The controller checks every 5 minutes, so it knows you stopped the bot only
  if it saw it running first. If you start and stop it within the same 5 minutes, the next check starts it again (use
  **Stop bot**, or stop it once more, to keep it off). Closing Trade Secrets counts as your choice unless the app
  wrote a crash log or the PC restarted; a crash without a crash log therefore keeps the bot off for the day, and
  Activity and a notification tell you.
- **Unsigned scripts.** The release contains plain PowerShell and batch scripts (readable, not code-signed), so Windows
  may show a warning when you open them; see [Windows security warnings](#windows-security-warnings).

## Troubleshooting

| Problem | What to do |
|---|---|
| "This folder is incomplete (missing: ...)" | The ZIP wasn't fully extracted. Extract the whole ZIP again (install step 5) and run `Setup.cmd` from the new folder. |
| Setup says the bot's path is NOT SET, or Activity says "Trade Secrets.exe was not found" | Open the Trade Secrets copy you use and double-click `Setup.cmd` again: Setup remembers the copy that's open. A renamed file: see [Advanced](#advanced) (`-ExePath`). |
| "Another Trade Secrets scheduler task exists" | Another copy of the controller is installed. Double-click `Uninstall.cmd` in that copy's folder, then run `Setup.cmd` again. If that folder no longer exists, see [Advanced](#advanced) (`-ReplaceExisting`). |
| "The scheduler isn't installed" | Double-click `Setup.cmd` in the controller's folder. |
| "The scheduler hasn't run in the last 15 minutes" or "disabled in Task Scheduler" | Double-click `Setup.cmd` in the installed folder to repair it. |
| "Not responding" (Open, but not answering) | Trade Secrets is open but isn't reporting its status, so nothing is stopped automatically. Restart Trade Secrets. If it continues after a Trade Secrets update, please [open an issue](https://github.com/JettFlysHigh/trade-secrets-controller/issues). |
| "Settings can't be used: ..." | `config.json` has an invalid value, and the message names it. **Settings** > **Technical details** shows the data folder: open `config.json` there with Notepad and correct the value, or delete `config.json`, double-click `Setup.cmd` again to get the defaults and click **Turn on schedule**. |
| A Windows security warning | See [Windows security warnings](#windows-security-warnings). |
| Something else | Check **Activity** and **Settings** > **Technical details** in the control window, and **View technical log** there (`controller.log` in the data folder). Leave account details out of any [issue](https://github.com/JettFlysHigh/trade-secrets-controller/issues) you open. |

## Advanced

<details><summary>Setup and uninstall options (Windows PowerShell)</summary>

Open Windows PowerShell in the controller's folder (type `powershell` in File Explorer's address bar there), then:

| Command | What it does |
|---|---|
| `.\Setup.cmd -Status` | Shows the installed version, folders, scheduler state and last result, and the shortcuts |
| `.\Setup.cmd -PlanOnly` | Shows what Setup would do, without changing anything |
| `.\Setup.cmd -ExePath "D:\Apps\Trade Secrets.exe"` | Uses this copy of the bot |
| `.\Setup.cmd -ReplaceExisting` | Replaces another copy's scheduler task |
| `.\Uninstall.cmd -RemoveData` | Uninstalls and also deletes settings, Activity history and the technical log |
| `Disable-ScheduledTask -TaskPath '\TradeSecretsController\' -TaskName 'Trade Secrets scheduler'` | Stops the scheduled task entirely (`Enable-ScheduledTask` undoes it) |

Two copies never run side by side: if Setup finds another copy's scheduler task, it stops and explains.
`Uninstall.cmd` in an old folder leaves the task alone once it runs a newer copy. When you update, settings kept next to
an old copy's scripts (portable mode) are copied to the data folder, and the old folder isn't changed.
</details>

<details><summary>What Setup installs</summary>

- A Windows scheduled task, `\TradeSecretsController\Trade Secrets scheduler`, that runs a quick check every 5 minutes
  while you're signed in. It runs as your user with normal rights and opens no window.
- `Trade Secrets Control` shortcuts in the Start menu (All apps) and on the desktop.
- A per-user `tradesecretscontrol:` link (in your own registry, no administrator rights) so that clicking an update
  notification opens Settings > Updates. Uninstall removes it.
- Settings, state (with Activity history) and the technical log (`controller.log`) in `%LOCALAPPDATA%\TradeSecretsController`, or next to the
  scripts if a `config.json` is already there ("portable" mode).

Setup warns if other accounts on the PC can change the scripts in the folder you chose (for example a new folder
directly under `C:\`). If you remove the task, double-click `Setup.cmd` again to restore it.
</details>

<details><summary>All settings (config.json)</summary>

**Settings** in the control window has the start time, the latest start time, the shutdown delay, the shutdown
deadline, the optional automatic memory restart (off by default) and update notifications (on by default). All times
are Eastern. Updates (with the installed version) and **Technical details** are at the bottom.

Everything is stored in `config.json` in the data folder: `%LOCALAPPDATA%\TradeSecretsController` (paste that into
File Explorer's address bar), or the controller's own folder in portable mode. **Technical details** (in Settings) and
`.\Setup.cmd -Status` show which folder is used. Advanced options are edited in that file; see
[`src/config.example.json`](src/config.example.json) for all keys:

| Key | Default | Meaning |
|---|---|---|
| `exePath` | found by Setup | Full path of the bot's `.exe` |
| `launchAtET` / `lastLaunchAtET` | `09:10` / `15:30` | Start time, and the latest start time (no automatic (re)starts after it) |
| `closeAfterMinutes` / `closeGiveUpAtET` | `10` / `17:00` | Shutdown delay after the close, and the shutdown deadline (set for a 4:00 PM close; on early-close days it moves earlier by the same amount) |
| `maxLaunchesPerDay` / `maxStartAttemptsPerDay` | `3` / `3` | Daily limits (no restart loops) |
| `memoryRestartDuringSession` / `memoryRestartLimitMB` | `false` / `4000` | Automatic memory restart: optional restart while idle during market hours when the memory usage is above the limit |
| `updateNotifications` | `true` | Check GitHub for a newer version once a day and notify you (never installs anything) |
| `extraHolidays` / `extraEarlyCloses` | `[]` | `yyyy-MM-dd` NYSE closures or 13:00 ET closes the built-in calendar misses |
| `taskPath` / `taskName` | `\TradeSecretsController\` / `Trade Secrets scheduler` | Where the scheduled task lives (run Setup again after changing them) |

Invalid settings are refused with a message naming the setting; until they're fixed the scheduler does nothing.
</details>

## Documentation

- [Excessive WebView2 memory growth during extended uptime](docs/BUG_REPORT.md): measurements, reproduction steps and
  evidence ([how the data was collected](docs/evidence/EVIDENCE.md)).
- [Native automatic scheduling and bot lifecycle management](docs/NATIVE_SCHEDULING.md): a proposal for built-in
  scheduling, and how this controller works.
- [CHANGELOG.md](CHANGELOG.md): what changed in each version. [docs/RELEASING.md](docs/RELEASING.md): how versions and
  releases are made.

## For developers

<details><summary>Repository layout, tests and building</summary>

Running from a clone of this repository works the same way as the release: the runtime files are in [`src`](src).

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

GitHub Actions runs the tests and builds the package on every pull request and every push to main; pushing a `vX.Y.Z` tag publishes a release.
Measured on my PC, the control window uses about 190 MB of RAM while open. Each 5-minute scheduler run takes under a
second and then exits.
</details>

## How this was made

I'm a Trade Secrets user. I built this for myself after noticing that the app's memory kept growing the longer it ran,
and because I wanted the bot running every trading morning without having to be at my PC. I'm sharing it in case it's
useful to the developers or to other users. I designed and tested it with a lot of help from an AI coding assistant
(Claude), which wrote much of the code and documentation under my direction. The measurements come from my own PC.

## License

[MIT](LICENSE): you may use, modify and redistribute it under those terms. "Trade Secrets" is a third-party product and belongs
to its owners.
