# Technical changes

Implementation notes for developers and reviewers. The user-facing summary of each release is in
[CHANGELOG.md](../CHANGELOG.md) and on the GitHub release page; the full history is in the pull requests and commits.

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
