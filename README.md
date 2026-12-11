# Trade Secrets Controller

Automatic market-hours scheduling for the Trade Secrets trading bot on Windows. It starts
the bot before the open, shuts it down once it's idle after the close, and stays out of the way when
you take over.

I'm a Trade Secrets user. I built this for myself after noticing that the app's memory kept growing
the longer it ran, and because I wanted the bot running every trading morning without having to be
at my PC. I'm sharing it in case it's useful to the developers or to other users.

> **Unofficial.** This project isn't affiliated with or endorsed by the makers of Trade Secrets. It
> contains no Trade Secrets code. It only presses the app's own buttons and reads its local status.

| Before the open | Running | Paused after a manual stop |
|---|---|---|
| ![Control window before the open](screenshots/before-open.png) | ![Control window while the bot is running](screenshots/running.png) | ![Control window paused for the day](screenshots/paused.png) |

<sub>Rendered from the real control window code with simulated data, so no real account or session
appears. More states: [market closed](screenshots/closed.png) · [starting](screenshots/starting.png) ·
[stopping](screenshots/stopping.png) · [problem](screenshots/error.png) · [Settings](screenshots/settings.png) ·
[Activity](screenshots/activity.png) · [150 % scaling](screenshots/running@150.png).</sub>

The window shows the bot and automatic scheduling as two separate statuses, the next automatic start or
stop as a countdown over today's market session, and two separate controls: **Start/Stop bot** and
**Pause/Resume schedule**.

## Features

- **Starts the bot on trading days** at 09:10 ET and confirms it's actually running, with up to two
  retries five minutes apart.
- **Shuts it down after the close** (16:10 ET, or 13:10 on early-close days), but only once the bot
  isn't processing an alert or trade. If it's still busy at the cutoff (19:00 ET), it's left running
  and you get a notification.
- **NYSE calendar built in.** Weekends, holidays and early closes are handled, in Eastern Time from any
  time zone, including daylight saving.
- **You stay in charge.** Stop the bot yourself and automation pauses until the next trading day. An
  app you opened by hand is never started or stopped during the session.
- **Fails safe.** If the bot's status can't be read and verified, nothing gets stopped.
- **A compact control window** with status, the next automatic action and a countdown, today's market
  hours, memory use and recent activity. It also has Start, Stop, Pause and Settings.

## The memory issue

Left running for about 13 days, Trade Secrets' WebView2 process reached about **7 GB** on my PC.
Over the last six days it grew by roughly **0.4–0.6 GB per day**. Restarting the app brought it back
to **165 MB** and freed about 7 GB of RAM. Shutting down every evening stops it from piling up across days. That's a
mitigation, not a fix: the leak is still there and still grows within each session.

- [Excessive WebView2 memory growth during extended uptime](docs/BUG_REPORT.md): measurements,
  reproduction steps and evidence.
- [Native automatic scheduling and bot lifecycle management](docs/NATIVE_SCHEDULING.md): the feature
  I'd love to see built in, and how this controller works.

## Install

You need Windows 10 (version 2004 or later) or Windows 11, and the Trade Secrets bot. Get the bot from its official
releases page, [Freebie-Frenzy/rsa-frenzy-releases](https://github.com/Freebie-Frenzy/rsa-frenzy-releases/releases/latest)
(the Windows file is `trade-secrets-windows-x64.exe`). This project is an unofficial add-on and is not part of that
project. Put the bot anywhere you like; renaming it (for example to `Trade Secrets.exe`) is fine. Windows
PowerShell 5.1 is built in. No administrator rights are needed.

**Setup (about a minute):**

1. On this page click **Code > Download ZIP**, unzip it, and move the `src` folder somewhere it can stay,
   for example `C:\Tools\TradeSecretsController`. (Don't run it from Downloads if you clean that folder.)
2. In that folder, double-click **`Setup.cmd`**. It:
   - finds the bot (it looks on your Desktop, in Downloads, Documents, Program Files and `%LOCALAPPDATA%\Programs`
     for `trade-secrets-windows-x64.exe` or `Trade Secrets.exe`);
   - adds **Trade Secrets Control** to the Start menu and the desktop;
   - opens Trade Secrets Control.
3. In Trade Secrets Control, click **Turn on**. That's it: from now on the bot starts and stops by itself on trading days.

Optional: pin it with Start > All apps > right-click **Trade Secrets Control** > **Pin to Start**.

**If Setup can't find the bot** (you keep it somewhere else, or have more than one copy), it says so. Either start
the bot once and run Setup again, or tell it where the bot is. Example, in Windows PowerShell inside the folder:

```powershell
.\Setup.cmd -ExePath "D:\Apps\Trading\Trade Secrets.exe"
```

Running Setup again later is safe: it updates everything in place and keeps your settings.

**Uninstall:** double-click **`Uninstall.cmd`** in the same folder. It removes the background task and the shortcuts;
Trade Secrets itself isn't touched. Your settings and activity log stay in
`%LOCALAPPDATA%\TradeSecretsController` (paste that into File Explorer's address bar to find it) so a reinstall picks
them up; delete that folder too if you want everything gone. Example: you move the controller to another drive ->
run `Uninstall.cmd`, move the folder, run `Setup.cmd` from the new place; your settings carry over.

<details><summary>What Setup actually sets up (for the curious)</summary>

A Windows scheduled task, `\TradeSecretsController\Trade Secrets scheduler`, that runs a quick check every 5 minutes
while you're signed in. It needs no administrator rights and opens no window. If you ever remove the task, clicking
**Turn on** in Trade Secrets Control sets it up again. Advanced: `install.ps1 -PlanOnly` shows the task definition
without changing anything.
</details>

### How the automatic start and stop works

- The scheduled task checks every 5 minutes, **with no window open**. Neither Trade Secrets Control nor the bot has
  to be running; the task opens and starts the bot at 09:10 ET on trading days and stops and closes it after the close.
- It only runs while you're **signed in to Windows**. After a restart that stops at the sign-in screen, nothing happens
  until you sign in; the next 5-minute check then catches up (including the 09:15 and 09:20 retries).
- If you stop or close the bot yourself, it stays off until the next trading day.

### Turning automatic scheduling on and off

| You want | Do this |
|---|---|
| Turn it on (first time) | Trade Secrets Control > **Turn on** |
| Off for 24 hours | **Pause** (then **Resume**, or it resumes by itself) |
| Off until you turn it back on | **Settings** > untick **Automatic scheduling** > Save. The task keeps running but does nothing. |
| Stop the task entirely | Windows PowerShell: `Disable-ScheduledTask -TaskPath '\TradeSecretsController\' -TaskName 'Trade Secrets scheduler'` (`Enable-ScheduledTask` undoes it) |
| Remove everything | Double-click `Uninstall.cmd` |

### Example: a full setup like the author's

1. Put the bot at `C:\Tools\Trade Secrets\Trade Secrets.exe` and the controller's `src` folder at
   `C:\Tools\TradeSecretsController`.
2. Double-click `Setup.cmd`, then click **Turn on** in the window that opens, and pin it to Start.
3. Leave the PC signed in. Each trading day the bot starts at 09:10 ET and closes after the market closes, with no
   window open.
4. Optional: in **Settings**, change the start time or shutdown delay. NYSE closures the built-in calendar misses go in
   `extraHolidays` / `extraEarlyCloses` in `%LOCALAPPDATA%\TradeSecretsController\config.json`.

## Using it

- **Start bot / Stop bot** work any time. If the bot is busy when you click Stop, you're asked
  before anything is interrupted. A manual stop pauses automatic scheduling until the next
  trading day.
- **Pause** stops automatic scheduling for 24 hours; **Resume** turns it back on.
- **Settings** has the start time, latest automatic start, shutdown delay, shutdown attempt cutoff, and
  the optional memory-triggered restart (off by default). All times are Eastern.
- **Activity** lists what happened recently. **Details** shows technical information for
  troubleshooting.

Advanced options (retry limits, extra holidays) live in `config.json` in the data folder; see
[`src/config.example.json`](src/config.example.json).

## Safety and limitations

- It never changes Trade Secrets' files, settings or strategies, and never uses, stores or logs the bot's
  log messages, which can contain account details. It only uses the `started` and `current_action`
  status fields.
- "Idle" means the bot reports it's waiting for alerts. Before stopping, the controller checks this
  twice, 2 seconds apart. An alert arriving between that check and the Stop press (normally 1–2 seconds,
  up to about 15 if the window was minimized) can't be detected from outside the app.
- It drives the app's window through Windows UI Automation. If a future Trade Secrets update renames
  the Start or Stop buttons or changes the status endpoint, the controller will stop acting rather than
  guess. You'll see "Status unavailable" or a failed start in Activity.
- The scheduled task only runs while you're signed in to Windows, because the bot is a desktop app.
- A full live trading day with this version went cleanly on Dec 7, 2026: it opened the app and started
  the bot at 09:10 ET on the first attempt (verified through the status), checked it every 5 minutes
  through the session, and stopped and closed it at 16:10 ET once idle (verified). The renderer was
  313 MB after the start and 460 MB just before the close; closing the app released it.
- Recovery from a real crash or a PC restart hasn't been verified live yet (neither has happened during
  a scheduled day). It's covered by the automated tests only.

## For developers

| | |
|---|---|
| [`src/Setup.cmd`](src/Setup.cmd), [`src/Uninstall.cmd`](src/Uninstall.cmd) | Double-click wrappers for `install.ps1` / `uninstall.ps1` |
| [`src/ts-common.ps1`](src/ts-common.ps1) | Scheduling logic, calendar, status checks and UI Automation |
| [`src/ts-scheduler.ps1`](src/ts-scheduler.ps1) | What the scheduled task runs; `-DryRun` shows the next decision without acting |
| [`src/TradeSecretsControl.ps1`](src/TradeSecretsControl.ps1) | The control window (WPF, built into Windows) |
| [`tests/run-tests.ps1`](tests/run-tests.ps1) | 73 tests in CI (72 locally; the real install/uninstall test runs only in CI) against a mocked bot, clock and status; no real app, brokerage or network |
| [`tools/measure-renderer.ps1`](tools/measure-renderer.ps1) | Read-only memory logger for reproducing the leak |
| [`tools/render-screenshots.ps1`](tools/render-screenshots.ps1) | Regenerates the screenshots and checks for clipped text at 100/125/150 % |

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\run-tests.ps1
```

GitHub Actions runs the tests on every push. Measured on my PC, the control window uses about 190 MB
of RAM while open. Each 5-minute scheduler run takes under a second and then exits.

## How this was made

I designed and tested this with a lot of help from an AI coding assistant (Claude), which wrote much
of the code and documentation under my direction. The measurements come from my own PC.

## License

[MIT](LICENSE). Use, change or adapt any of it however you like. "Trade Secrets" is a third-party
product and belongs to its owners.
