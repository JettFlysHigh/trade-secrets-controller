# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

`## [Unreleased]` lists changes on `main` that are not in a release yet; [`src/VERSION`](src/VERSION) holds the version
they will be released as. How a release is made: [docs/RELEASING.md](docs/RELEASING.md).

## [Unreleased]

### Added
- **Updates from inside the controller.** Settings has a new **Updates** section: your installed version, whether a
  newer one is available, **Check for updates**, and links to GitHub and the latest release (release notes, downloads
  and checksums, if you'd rather check or download it yourself).
  - **Download** gets the new version from the official GitHub release, shows its progress and checks it against the
    SHA-256 checksum published with the release. Only a matching download is kept ("Download verified"): it's
    extracted into its own folder, ready for you to run `Setup.cmd`, and **Open folder** takes you there. A download
    that doesn't match is deleted. The checksum proves the file is complete and unchanged; it doesn't by itself prove
    the software is safe.
  - Nothing is installed automatically, running scripts are never replaced and the bot is never interrupted. Your
    settings and activity history are kept when you run Setup.
  - **Update notifications** (on by default, can be turned off in Settings): once a day the controller asks GitHub
    whether a newer stable version exists, when the control window opens or from the existing scheduled task. A new
    version shows a small blue dot beside **Settings** (hover for the version) and one Windows notification per
    version; clicking either opens Settings at Updates. The dot goes away once the new version is installed. No account, token or personal information is sent. Failed checks stay
    quiet and are retried later.

### Changed
- **A tidier Settings window.** Sections are separated by thin dividers, and longer explanations moved into tooltips
  (hover over a setting). The key safety note stays visible: the bot only shuts down when idle, and if it's still busy
  at the deadline it keeps running and you're notified. Clearer names: **Latest start time** (was "No starts after"),
  **Shutdown delay** (was "Wait after the close") and **Automatic memory restart** (was "Restart when memory is high").
- **A tidier main window.** Same look, better placement:
  - The time of the next start or shutdown now sits beside the countdown.
  - The market's status heads the timeline: open or closed, and when it next closes or opens (for example "Closes at
    4:00 PM ET" or "Opens Mon 9:30 AM ET"), including early closes and holidays.
  - The memory bar now spans the full width.
  - Settings moved to the bottom right.
- **An earlier shutdown deadline: 5:00 PM ET instead of 7:00 PM.** The bot is still shut down at 4:10 PM ET (10 minutes
  after an early close) once it isn't handling an alert or trade. If it's still busy at the deadline, it's never
  stopped: it's left running and you're notified, now two hours sooner. On early-close days the deadline moves earlier
  by the same amount (2:00 PM ET after a 1:00 PM close). **Existing installations keep their current deadline**; to
  use the new one, choose 5:00 PM in **Settings** > **Shutdown deadline**. A shutdown delay of 30 minutes or more needs
  a later deadline, and Settings says so.
- **A simpler countdown.** The shutdown countdown no longer repeats the deadline ("until 7:00 PM"); hover over it to see
  the deadline.
- **A clearer memory display.** "Page memory" is now called **Memory usage**, and the small text under the bar is gone.
  The bar, its colors and its two marks are unchanged. Hover over the row for a plain-English explanation: it measures
  the Trade Secrets page inside the bot (not the whole app), when the value counts as high, where the restart limit is,
  and whether automatic memory restarts are on.
- **Technical details moved to Settings.** The "…" button on the main window is now **Technical details**, at the
  bottom of Settings. It opens the same troubleshooting information, including **Copy**.

Developers: the technical details of this release are in [docs/TECHNICAL-CHANGES.md](https://github.com/JettFlysHigh/trade-secrets-controller/blob/main/docs/TECHNICAL-CHANGES.md#110---unreleased).

## [1.0.2] - 2026-12-12

Install over 1.0.1 as usual: your settings and automatic schedule are kept.

### Fixed
- **Start and Stop work again.** Version 1.0.1 could not start or stop the bot (it reported "the Start button wasn't
  found"), so the bot did not start automatically on Friday, December 11. Trade Secrets runs as two linked programs,
  and 1.0.1 mistook them for two separate copies of the bot. 1.0.2 recognizes them as one copy, and still refuses to
  press anything if a genuine second copy of the bot is open.
- After an update that keeps automatic scheduling on, Setup no longer asks you to turn it on.

### Changed
- Easier installation guide: a download link and screenshot at the top of the README, step-by-step instructions that
  need no PowerShell, and plain-English explanations of virus scans, file fingerprints and Windows warnings.

### Security
- Every release is checked automatically before it is published: the download must contain exactly the expected
  files, its fingerprint (SHA-256) is published next to it, and the project is scanned for accidentally included
  personal information.

Developers: the technical details of this release are in [docs/TECHNICAL-CHANGES.md](https://github.com/JettFlysHigh/trade-secrets-controller/blob/main/docs/TECHNICAL-CHANGES.md#102---2026-12-12).

## [1.0.1] - 2026-12-11

### Fixed
- Never stops or closes Trade Secrets while more than one bot process is running (including with a forced stop): the
  status of a hidden, idle instance can no longer vouch for a visible one that may be trading.
- Shorter gap between the last idle check and pressing Stop. The final check now runs after a minimized window has been
  restored and the Stop button found, immediately before the press, instead of before the restore (which could take up
  to about 15 seconds). If the bot stopped on its own in the meantime, Stop isn't pressed at all.
- The uninstaller no longer removes a scheduled task that doesn't run this controller, even if `config.json` names it,
  and Setup refuses to overwrite one.
- A Stop that never happened (button not found) is no longer recorded as pressed.

### Security
- `config.json` is validated more strictly: the task folder must be a single folder of its own (never `\` or a Windows
  folder such as `\Microsoft\...`) with a plain task name, and a custom `logFile` must be a full local path ending in
  `.log` (otherwise the default log is used).
- The uninstaller deletes only the controller's own temporary files (`*.json.*.tmp`), not every `*.tmp` in the data
  folder, and removes a custom activity log only when it is inside the data folder.
- Command lines are read only for WebView2 processes (to find the bot's renderer), no longer for every process.
- Setup warns when other accounts can change the scripts in the install folder; the README now suggests
  `%LOCALAPPDATA%\Programs` instead of a folder under `C:\`.

### Changed
- README: a "What it accesses" section (everything the controller reads, presses and writes) and a clearer statement of
  the limits of external UI automation.

### Added
- CI: gitleaks secret scan of the full history, PSScriptAnalyzer (`tools/lint.ps1`), a supply-chain test (no
  downloads, no tracked executables), actions pinned to commit SHAs, Dependabot for actions.

## [1.0.0] - 2026-12-10

The first versioned release. The development steps that led to it are listed under
[Development history before 1.0.0](https://github.com/JettFlysHigh/trade-secrets-controller/blob/main/CHANGELOG.md#development-history-before-100-from-commit-history-unversioned).

### Added

- Automatic market-hours scheduling for the Trade Secrets bot: a scheduled task checks every 5 minutes while you're
  signed in, opens the app and starts the bot at 09:10 ET on trading days (up to two retries, 5 minutes apart), and stops
  and closes it after the close (16:10 ET, or 13:10 ET on early-close days) only once the bot reports it's idle. If it's
  still busy at the shutdown deadline (19:00 ET by default) it's left running and you're notified.
- Built-in NYSE calendar (weekends, holidays, early closes, daylight saving, any local time zone), plus `extraHolidays`
  and `extraEarlyCloses` in `config.json`.
- Manual control always wins: a manual stop or close pauses automation until the next trading day; Pause turns it off
  for 24 hours.
- Fail-safe behaviour: nothing is stopped or restarted unless a valid status from the bot's own process confirms it's
  safe; daily limits on launches and start attempts; crash and PC-restart recovery during the session; optional
  memory-triggered restart while idle (off by default).
- The Trade Secrets Control window: bot and schedule status, next automatic start or stop with a countdown over today's
  session, last activity, page memory, Start/Stop bot, Pause/Resume, Settings, Activity and Details. Own taskbar button
  and icon.
- Installer for the current user without administrator rights: double-click `Setup.cmd` / `Uninstall.cmd`; Setup finds
  the bot (official file name `trade-secrets-windows-x64.exe` or a renamed copy) and creates Start menu and desktop
  shortcuts. Turn on registers the scheduled task itself if it's missing.
- Release packaging: `tools/package.ps1` builds `TradeSecretsController-<version>.zip` (runtime files, README, LICENSE,
  CHANGELOG in one folder) and `SHA256SUMS.txt`, and fails if a required file is missing. A tag `vX.Y.Z` on `main`
  publishes a GitHub release through `.github/workflows/release.yml`; CI builds and checks the package on every push.
- One version source, `src/VERSION`, shown at the bottom of the Settings window and in Details.
- Install, update, repair and uninstall handling in `install.ps1` / `uninstall.ps1`:
  - Setup refuses an incomplete copy (every file in `src/MANIFEST.txt` and a valid `VERSION` must be present).
  - Setup detects existing installations (scheduler tasks that run `ts-scheduler.ps1` in any task folder, shortcuts that
    open `TradeSecretsControl.ps1`, existing data) and updates the task and shortcuts in place instead of adding
    duplicates. It refuses to add a second scheduler task next to another copy's unless you pass `-ReplaceExisting`.
  - Running Setup from a new folder moves the task and shortcuts to the new copy; settings, state and activity log in
    a portable copy (`config.json` next to the old scripts) are copied to the new data folder; the old copy isn't changed.
  - `Setup.cmd -PlanOnly` shows what would be done without changing anything; `Setup.cmd -Status` shows the installed
    version, install and data folders, task state and last result, and shortcuts.
  - `Uninstall.cmd` keeps settings and the activity log unless you add `-RemoveData`, and leaves a task alone that now
    runs another copy.
- Documentation: WebView2 memory growth report with measured evidence (`docs/BUG_REPORT.md`, `docs/evidence/`), native
  scheduling proposal (`docs/NATIVE_SCHEDULING.md`), release process (`docs/RELEASING.md`), security policy
  (`SECURITY.md`).
- Automated tests (mocked bot, clock and status; no real app, brokerage or network) run in GitHub Actions on every push.

### Fixed

- Keyboard focus is shown with a focus ring only when you navigate with the keyboard, not after mouse clicks.

## Development history before 1.0.0 (from commit history, unversioned)

These commits were made before the project had version numbers; none of them was released. Until 1.0.0 the code
carried an internal label "2.0.0" (it followed an earlier private set of scripts); that label was never a release and
is replaced by `src/VERSION`.

| Date | Commit | Change |
|---|---|---|
| 2026-12-07 | `92da9cd` | Trade Secrets Controller: market-hours scheduling, WebView2 memory report and native scheduling proposal |
| 2026-12-07 | `0161245` | Review fixes: safer restarts and manual-close detection, clearer errors, doc accuracy |
| 2026-12-07 | `cc22994` | Docs: record the first full live trading day with v2 (Dec 7, 2026) |
| 2026-12-08 | `5c5556d` | Docs: full live trading day results and memory data; daily shutdown is a mitigation, not a fix |
| 2026-12-08 | `1eba4bf` | README: exact test count (72 in CI, 71 locally) |
| 2026-12-10 | `6445a30` | Start menu shortcut, and README: how the automatic start works, turning it on/off, example full setup |
| 2026-12-10 | `bec5d63` | Recognize the official download name (trade-secrets-windows-x64.exe) and auto-find the bot at install; link the official releases |
| 2026-12-10 | `b68a14d` | App icon: gradient tile with a rising trend line, used by the window and the Start/desktop shortcuts (tools/make-icon.ps1) |
| 2026-12-10 | `77295ba` | Double-click setup and uninstall; Turn on sets up the scheduler itself |
| 2026-12-10 | `9bc0556` | Control window redesign to match RGB Lights |
| 2026-12-10 | `f07afe8` | Control window: session console redesign |
| 2026-12-10 | `d282988` | Control window: refinement pass |
| 2026-12-10 | `3b21227` | Own taskbar button and icon instead of PowerShell's |

[Unreleased]: https://github.com/JettFlysHigh/trade-secrets-controller/compare/v1.0.2...HEAD
[1.0.2]: https://github.com/JettFlysHigh/trade-secrets-controller/releases/tag/v1.0.2
[1.0.1]: https://github.com/JettFlysHigh/trade-secrets-controller/releases/tag/v1.0.1
[1.0.0]: https://github.com/JettFlysHigh/trade-secrets-controller/releases/tag/v1.0.0
