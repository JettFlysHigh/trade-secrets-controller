# Native automatic scheduling and bot lifecycle management

I'd find it really useful if Trade Secrets could start and stop the bot on its own around market
hours. I wanted it badly enough that I built an external controller to do it (the rest of this
repository). It's been working for me, and I'm sharing it as a working reference in case it helps.
I don't expect you to use my approach or my UI.

## What I'd love to see

- **Configurable operating hours.** Start the bot at a set time before the open (I use 09:10 ET) and
  stop it a few minutes after the close.
- **Verified startup.** Count the bot as started only once it's actually running, and retry a couple
  of times if it isn't.
- **Safe shutdown.** Stop only when the bot isn't processing an alert or trade, and if it's still busy
  at a cutoff time, leave it running and let me know.
- **Market calendar.** Skip weekends and NYSE holidays, handle early closes (13:00 ET), and use Eastern
  Time whatever time zone the PC is in, including daylight-saving changes.
- **Retries with limits.** A few spaced-out attempts if starting fails, but never a restart loop.
- **Manual override.** If I stop the bot myself, automation stays out of the way until the next
  trading day, with an easy way to resume.
- **Notifications.** A short message when the bot couldn't start, or couldn't be stopped after the
  close.
- **Status visibility.** Somewhere to see whether scheduling is on, paused or off, what happens next,
  and what happened last.

## Why it would help

- The bot is ready before the open without anyone needing to be at the PC, and it isn't left running
  over weekends or holidays by accident.
- Holidays, early closes and daylight saving are easy to get wrong by hand.
- Stopping and reloading once a day would also keep the
  [WebView2 memory growth](BUG_REPORT.md) in check until its cause is found.
- Inside the app this can be done more safely than from outside. The app knows for certain when an
  alert or order is in flight, so it can make "check idle, then stop" a single step.

## Settings I've found work well

| Setting | Default | Notes |
|---|---|---|
| Automatic scheduling | off | Opt-in |
| Automatic start time | 09:10 ET | 20 minutes before the open |
| Latest start time | 15:30 ET | No automatic starts late in the day; 30 min before an early close at the latest |
| Start attempts | 3, five minutes apart | Then notify |
| Shutdown delay after market close | 10 min | 16:10 ET, or 13:10 ET on early-close days |
| Shutdown deadline | 17:00 ET (14:00 on early-close days) | If still busy, leave it running and notify. Earlier by the same amount as an early close |
| After stopping | stop / stop and close / stop and reload | Reload would also reset memory |
| Extra holidays and early closes | none | For one-off market closures |

## My reference implementation

The code is MIT-licensed. You're welcome to use, modify or adapt any of it in whatever way is
useful, or ignore it entirely. It runs outside the app, so it has to work through the app's
window and status. A built-in version wouldn't need most of this.

### What it uses from Trade Secrets

- The buttons named **Start**, **Stop** and **Close window**, pressed through Windows UI Automation.
- The local status endpoint `http://127.0.0.1:5671/api/status`. Only the `started` and
  `current_action` fields are used. The log messages come back in the same response but are never
  used, stored or logged, since they can contain account details.
- The timestamps of files in the app's crash-log folder (never their contents), to tell a crash from
  a manual close.
- Standard Windows process information.

### A normal day

A Windows scheduled task runs the controller every 5 minutes on the :00/:05 grid. Each run makes one
decision and exits.

| Time (ET) | What happens |
|---|---|
| 09:10 | Open Trade Secrets if needed, press Start, and confirm `started = true` within 30 seconds. |
| 09:15, 09:20 | Try again if it didn't start. After 3 attempts (failed launches, crash recoveries and memory restarts all count), stop trying and notify. Separately, the app is opened at most 3 times a day, crash recovery included. |
| During the session | Nothing, unless the app crashed or the PC restarted (reopen it), the app is open with the bot not started (press Start), or I stopped or closed it myself (pause until tomorrow). |
| 15:30 | No automatic starts after this. |
| 16:10 (13:10 on early closes) | Stop the bot and close the app once it's idle. While it's busy, check again every 5 minutes. |
| 17:00 (14:00 on early closes) | If it was never idle, leave it running and notify once. |

### Safety rules

- **Nothing is stopped without a trustworthy status.** The status response must have the expected
  fields and types, and the process listening on the port must belong to Trade Secrets. If the status
  is missing, malformed or comes from another program, the controller waits and changes nothing.
- **Idle means the bot reports "Waiting for Monitor Alerts"**, which is when it isn't processing an
  alert or trade. Before pressing Stop, two readings 2 seconds apart must both say so. The app is
  closed only after the status confirms the bot has stopped.
- **Known limitation:** an alert that arrives between the last check and the Stop press can't be
  seen from outside. The last check is made right before the press, after the window has been
  restored and the Stop button found, so the gap is one local status request plus the press (not
  measured on the real app). Only the app can close it.
- **Manual override:** during the session, stopping the bot after it was seen running, or closing the
  app (with no newer crash log and no PC restart), pauses automation until the next trading day.
  Starting the bot again (in the app or from the control window) resumes it. Simply having the app
  open doesn't count: if the bot isn't running at a check, Start is pressed. A shutdown with Windows
  Fast Startup on doesn't leave a restart record, so the controller treats it as a manual close too.
- **Two Trade Secrets windows open:** the controller leaves both alone and warns.
- **Memory-triggered restarts during trading hours** exist but are off by default. The daily shutdown
  frees the memory each evening without interrupting trading. That limits the buildup to one session;
  it doesn't fix the leak itself.
- **One thing at a time:** scheduled runs and manual actions share a lock. Settings and state files are
  written atomically.
- **Missed runs:** each run decides from the current time, so after sleep or a missed run the next one
  simply catches up.

### Calendar

The calendar is calculated locally, with no network calls. It covers:

- New Year's Day (not moved to Friday when it falls on a Saturday, matching NYSE), MLK Day,
  Washington's Birthday, Good Friday, Memorial Day, Juneteenth, Independence Day, Labor Day,
  Thanksgiving and Christmas, with the usual weekend rules.
- Early closes on July 3 (Monday to Thursday), the day after Thanksgiving, and Christmas Eve on a
  weekday.
- Extra holidays and early closes can be added in the settings file.
- Times use Windows' "Eastern Standard Time" zone, which follows daylight saving.

The 2026 and 2027 dates are checked by the automated tests.

### What's been tested

| | |
|---|---|
| Scheduling decisions: starts, retries, limits, overrides, crash and restart recovery, shutdown, cutoff, calendar, daylight saving | Automated tests against a mocked bot ([`tests/run-tests.ps1`](../tests/run-tests.ps1)) |
| Pressing Start and Stop, closing the app, starting while minimized without stealing focus | Tested on my PC with the real app (v1.3.35) |
| A full live trading day | Verified Dec 7, 2026 with an earlier version (Dec 8–10 the same, from its history): opened the app and started the bot at 09:10 ET on the first attempt (confirmed by the status); checked every 5 minutes, all "running, Waiting for Monitor Alerts"; stopped and closed (verified) at 16:10 ET once idle. Renderer 313 MB after the start, 460 MB before the close, released on close ([data](evidence/renderer-live-day-2026-12-07-utc.csv)) |
| Recovery from a real crash or PC restart | Not verified live yet; neither has happened during a scheduled day. Covered by the automated tests only |
