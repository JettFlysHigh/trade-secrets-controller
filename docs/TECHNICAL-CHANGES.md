# Technical changes

Implementation notes for developers and reviewers. The user-facing summary of each release is in
[CHANGELOG.md](../CHANGELOG.md) and on the GitHub release page; the full history is in the pull requests and commits.

## 1.1.2 - 2026-12-12

- `Get-TsTickResult`, session branch, bot running but `started = false`: new state field `seenStartedPid` (the window
  process seen with `started = true` this session; reset daily, on a manual close, on our own close and when a memory
  restart stops but can't close). If that process is still there, or the old `ownedPid` + `startedByScheduler` pair
  holds (state written by 1.1.1), it's a manual stop (override, as before). Otherwise `Invoke-TsStartStep` presses
  Start in the open window (no launch; same attempt limit, latest start time, one-window and one-copy checks). The
  "opened by hand, left alone" branch is gone. Past the latest start time it's noted once and left alone.
- Override day: `overrideDate` is now checked after the schedule. During the session, one window, one copy and a valid
  status with `started = true` clear today's override ("Bot manually started — automation resumed"), so the
  after-close shutdown applies again. Two windows or an unreadable status keep the override.
- `Invoke-TsStartStep` takes ownership when it pressed Start (also in a window it didn't open) and records
  `seenStartedPid`. `Invoke-TsManual Start` reports whether it lifted a pause.
- Activity texts: "Bot started — scheduled start.", "Bot already running — no action needed." (once per day and
  process), "Bot manually stopped — automation paused for today.", "Trade Secrets manually closed — automation paused
  for today.", "Bot manually started — automation resumed.", "Bot stopped — scheduled shutdown.", "Bot restarted —
  after a crash." with a preceding "Unexpected bot closure — Trade Secrets recorded a crash…" entry and a one-time
  toast.
- First check of the session (`sessionBegun`, reset daily): if `launchedAt` is before the launch window (a manual
  Start bot before 09:10), the session-tracking fields are forgotten, so stopping or closing the bot before the session
  doesn't cancel the scheduled start.
- When none of the running processes were seen at the previous check (you reopened the app), `seenPids`, `seenSince`
  and (if not owned) `launchedAt` restart, so an earlier crash or PC restart can't turn your later close into a
  "recovery".
- Crash or PC restart during the session: an Activity entry (and, for a crash, a notification) keyed by the time the
  instance was first seen; it no longer promises a restart, and it also appears after the latest start time.
- `Invoke-TsTick` writes a non-idle result to the technical log only when it differs from the previous run's result.
- `Get-TsView`: an open but not started bot counts as not running for the next-operation countdown (next 5-minute
  check) and says it will be started at the next check when that's true (one window, attempts left, not a stop of
  the scheduler's own start); the override banner names the next start. The main window's Last activity shows the
  event before the dash; the full text is in its tooltip and in Activity.
- Shared resource dictionary: implicit `ScrollBar` style (6 px, no arrow buttons, transparent track, `Track` with a
  rounded `ScrollThumb` in `SubtlePressed`, `Text3` on hover, `Text2` while dragging), opacity 0 unless the parent
  `ScrollViewer` has the mouse over it or keyboard focus within it. Covers the Activity list and ComboBox dropdowns.
- Tests: 16 new (open-not-started start, its limits and latest start time, already running, stopping a self-started
  bot, opening/closing before the session, a manual Start bot before the session, a close after reopening following a
  PC restart, a crash after the latest start time, resuming on an override day and its refusals, two windows not
  started, log de-duplication, dry run, the control window being read-only, the scroll bar). An independent review of
  the change found no way for Start to be pressed when it shouldn't; its other findings are fixed above.

## 1.1.1 - 2026-12-12

- Activity window: the `Log` button is gone; Technical details has a Quiet-style **View technical log** button (bottom
  left, disabled with a tooltip until the log exists) that opens `Get-TsLogFile` in Notepad as before.
- Empty state "No recent activity" in `Get-TsUiData` (Last activity) and the Activity window.
- `Format-TsPath`: Technical details shows and copies `$TsRoot` and the log path with `%LOCALAPPDATA%` /
  `%USERPROFILE%` instead of the expanded profile path.
- Setup/uninstall messages say "technical log" for `controller.log` (Activity history lives in `state.json`).

## 1.1.0 - 2026-12-12

Minor version: adds update checking and downloading. Memory monitoring, the restart thresholds, idle checks and
button presses are unchanged. One scheduling change: the shutdown deadline (below).

### Updates (ts-common `# ---------- updates ----------`)
- `Invoke-TsUpdateCheck`: one unauthenticated GET of `api.github.com/repos/JettFlysHigh/trade-secrets-controller/releases/latest`
  (GitHub's latest *published, non-prerelease* release). `-IfDue`: only with `updateNotifications` on and when
  `nextCheckAt` has passed (24 h after a check, 6 h after a failed one), so at most a few requests a day per PC, far below
  the 60/hour anonymous limit. Called by `ts-scheduler.ps1` after each tick, outside the operation lock and never fatal,
  and by the control window on open in a background runspace. State in `update.json` (data folder).
- `ConvertFrom-TsRelease` accepts only `draft=false`, `prerelease=false`, tag `vX.Y.Z`, `html_url` of this repository,
  and exactly one `TradeSecretsController-X.Y.Z.zip` and one `SHA256SUMS.txt` whose `browser_download_url` is this
  repository's own release URL, with sane sizes (ZIP <= 20 MB). `Compare-TsVersion` compares numerically.
- `Invoke-TsHttp`: https only, URL must be github.com/api.github.com, final address after redirects must be github.com
  or `*.githubusercontent.com` (GitHub's release file hosts); size cap, timeouts, TLS 1.2, a User-Agent naming the
  project URL; no token, cookies or personal data. HTTP status kept for messages (403/429 = rate limit, 404).
- `Save-TsUpdate`: SHA256SUMS.txt first, then the ZIP to `updates\*.part` with progress (synchronized hashtable; closing
  Settings cancels), exact size check, SHA-256 compare; on mismatch or any error the partial file is deleted and the
  reason logged. Only then `Expand-TsUpdate` extracts to `%LOCALAPPDATA%\Programs\TradeSecretsController-X.Y.Z` via a
  temporary sibling folder, refusing entries outside the ZIP's top folder (`..`, absolute paths) and never writing over
  an existing folder (same version with `Setup.cmd` is reused). Downloaded this way the files carry no
  "downloaded from the internet" mark, so Setup doesn't warn; the checksum stands in for README's manual unblock step.
- Notification: `Send-TsToast -Launch tradesecretscontrol:updates` (protocol activation), once per version
  (`update.json.notified`). `install.ps1` registers that per-user link (HKCU\Software\Classes, no admin) to run the
  control window with `-Open Updates`; the command takes no input from the link. A running window picks the request up
  through `open-settings.txt`. `uninstall.ps1` removes the link when it points to its copy.
- UI: main window `UpdateDot` (7 px, focus colour) inside the Settings button when `Get-TsUpdateStatus` reports a
  newer version; tooltip and accessible name carry the version, and Settings then opens at Updates. Settings > Updates
  (`Initialize-UpdateSection`, `Show-UpdState`): toggle; a bordered box (S1 background) with "Installed: vX", one
  status line (up to date / version available / downloading / verifying / Download verified / failed, checksum note in
  the tooltip and help text) and one button only when there is something to do (Download, Open folder, Try again);
  progress bar (memory-bar style) and install steps inside the box; Check for updates, GitHub and Latest release
  below. Check failures appear only there.
- Tests: version comparison; release validation (draft, prerelease, tag, foreign repo, missing/oversized assets); once
  per day and per version; notifications off; offline, rate limit, invalid answer; verified download and extraction;
  checksum mismatch, missing checksum, truncated and failed downloads, path traversal, existing folder; https/GitHub-only
  URLs in the real downloader. Screenshots: `update-available`, `settings-update`, `settings-downloading`,
  `settings-verified`, `settings-failed`.

### Settings layout and wording
- Same controls, styles and widths; sections separated by 1 px `Line` dividers; row help text moved to tooltips and
  `AutomationProperties.HelpText` (start time's local-time hint still shows when ET differs). Kept visible: "Trading
  days only", the memory limit ("Above 4 GB, when idle") and the shutdown safety note. The version moved into the
  Updates box (and the Technical details tooltip).
- "No starts after" -> "Latest start time", "Wait after the close" -> "Shutdown delay", "Restart when memory is high" ->
  "Automatic memory restart"; validation messages use the same names.

### Shutdown deadline
- Default `closeGiveUpAtET` 19:00 -> 17:00. No technical or trading reason for 19:00 was found: reaching the deadline
  never stops a busy bot (`Invoke-TsTick` only logs, notifies once and leaves it running), so a later deadline only
  delays that notification and extends idle retries. Every 5-minute tick between `CloseAt` and the deadline still
  tries an idle-verified stop.
- `Get-TsSchedule`: on an early-close day `GiveUp` moves earlier by (16:00 - close), so the retry window after the
  close stays the same (13:00 close: 14:00 with the default), floored at `CloseAt` + 30 min.
- Stored configurations keep their value (an explicit 19:00 is indistinguishable from a chosen one), so upgrades don't
  change behaviour; the release notes say how to switch.
- The existing rule (deadline > 16:00 + `closeAfterMinutes` + 30 min) now limits the wait after the close to 29 minutes
  with the default deadline (shutdown delay); its message names the Settings labels.
- Countdown: " · when idle, until <deadline>" -> " · when idle"; the deadline (today's, shifted on early closes) is in
  the countdown's tooltip. Settings help mentions the early-close shift; activity and notification texts say
  "shutdown deadline".

### Main window layout (placement only; same components, styles and colours)
- Order: status cards; countdown with its ET time (semibold) and qualifier ("When idle", local time) right-aligned
  (`NextSide`; without a countdown the text spans the row); divider; timeline headed by the market status; legend;
  buttons; memory (label and value, full-width bar with the same markers); last activity; Activity left, Settings right.
- `Get-TsMarketStatus` (open/closed, early-close or holiday note, next close or next open within 14 days) feeds the
  timeline header; the old Market row under the buttons is removed. `Get-TsMarketText` is unchanged.
- The strip spans the content width (`$StripW` 324 -> 340).


### Memory usage row
- Label renamed; the caption row (`MemCaption`) is removed. Bar, band colors and the two markers (75 % of the limit and
  the limit, on a scale of 125 % of the limit) are unchanged.
- The tooltip text comes from `Get-TsMemoryTip` (ts-common), built from the configured `memoryRestartLimitMB`, the
  UI's high band (75 % of it) and `memoryRestartDuringSession`. When restarts are on, it lists the real conditions of
  the scheduler's restart step: owned bot, idle, before `lastLaunchAtET`, within the daily launch and start limits.
- One wrapped `ToolTip` (max 320 px, shown 30 s) on the label, bar, value and "Not running" text; the same text is the
  UI Automation help text for screen readers.

### Technical details
- The main window's details button (`BtnDetails`, glyph E712) is removed. Settings has a **Technical details** button
  (Info glyph E946, access key T) under the version; it opens the unchanged details window with Settings as its owner.
  The window title is now "Technical details".

### Tests
- `Get-TsMemoryTip` thresholds and on/off wording; a source check that the button moved and the caption is gone.
- Snapshot output now includes the memory tooltip, help text and show duration, which the render test checks.
- `tools/render-screenshots.ps1` also renders the details window at 100/125/150 % for the clipping check
  (`checkOnly`: not saved, since it shows local folder paths).

## 1.0.2 - 2026-12-12

Pull request #11 (start/stop fix), #10 (README), #9 and earlier (CI).

### Start and Stop with the real process layout
- One running copy of Trade Secrets is two processes of the same executable: a launcher without a window and the
  process it starts, which owns the window and listens on the local status endpoint (measured on the real app).
- 1.0.1 required exactly one Trade Secrets *process* before pressing a button (`Invoke-TsButton`, `Close-TsWindow`,
  `Start-TsBot`, `Stop-TsBot`), so every press was refused (`code=no-start-button`). The mocked tests modelled the app
  as one process, so they did not catch it.
- `Get-TsBotProcesses` now adds each process's parent id (one CIM query filtered by the bot's process ids) and marks a
  process as a copy's *root* unless its parent is a bot process with the same path that is not newer than it
  (`Add-TsBotRoot`; the start-time check guards against a reused process id). `Get-TsBotInstanceCount` counts roots.
- `Get-TsCopyProblem` returns why a press must be refused: parent lookup failed (nothing is pressed, and the message
  says so), more than one copy, or no window.
- `Test-TsStatusFromWindow`: the status endpoint's listening process must be the window's process or one of its
  descendants, so another copy can never vouch for the window (the safety goal of 1.0.1, stated precisely).
- Tests: the mocked button press now uses the real helpers; new tests cover the two-process layout, a separate second
  copy, an unreadable process table, a reused process id and a foreign status listener (90 tests).
- Verified against the real app with the market closed: open, Start (verified), Stop and close; also from a closed app.
  Not tested live: a genuine second copy (unsafe with a trading bot; covered by tests). Independent AI code review.

### Setup message
- `install.ps1` no longer prints the "turn on automatic scheduling" hint when an update kept scheduling on.

### Build and release checks
- CI runs a privacy scan of the repository (personal paths and e-mail addresses, sensitive file types, account-number
  patterns, commit author addresses) in addition to the gitleaks secret scan of the full history.
- The release workflow verifies the package contents against `src/MANIFEST.txt` and `SHA256SUMS.txt` before
  publishing.

### Documentation
- README rewritten for first-time users (download link, screenshot, step-by-step install, VirusTotal / fingerprint /
  SmartScreen explanations, technical details in expandable sections); settings screenshot re-rendered.
