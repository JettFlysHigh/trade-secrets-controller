# Security policy

## Reporting a vulnerability

Please report security problems **privately** through GitHub:
[Report a vulnerability](https://github.com/JettFlysHigh/trade-secrets-controller/security/advisories/new)
(repository **Security** tab > **Advisories** > **Report a vulnerability**). Don't open a public issue for them.

Include what you found, how to reproduce it, and which version you used (shown in **Settings** > Updates as
"Installed: v…", in **Technical details**, or by `Setup.cmd -Status`). You'll get an answer on the advisory; fixes are released as a new version and noted in
[CHANGELOG.md](CHANGELOG.md).

## Supported versions

Only the latest release gets fixes. Update by installing the newest release (see [README](README.md#update-repair-roll-back-or-uninstall)).

## Scope and design notes

- The controller runs as your Windows user with normal rights; it needs no administrator rights and installs no
  service. Its scheduled task runs only while you're signed in.
- It talks to Trade Secrets only through the app's own window (UI Automation), its local status endpoint
  (`http://127.0.0.1:5671/api/status`, fields `started` and `current_action` only, and only when the listener belongs to
  the bot's own process tree), and standard Windows process information (command lines only of WebView2 processes).
- Its only internet connections are to GitHub, for updates: about once a day (if **Update notifications** is on) it
  asks GitHub's public API for this repository's latest release, and when you click **Download** it downloads that
  release's ZIP and `SHA256SUMS.txt`. Addresses must be HTTPS on GitHub's own servers, including after redirects. No
  account, token or information about you is sent, and there's no telemetry. Updates are never installed
  automatically. The full list is in [What it accesses](README.md#what-it-accesses).
- The release ZIP is built by GitHub Actions from the tagged commit; `SHA256SUMS.txt` (published with it) detects a
  corrupted or altered download but isn't a signature. The in-app download checks the same checksum. The scripts
  aren't code-signed.
- It never uses, stores or logs the bot's log messages (they arrive in the status response), which can contain
  account details.
- It works from outside the app, so it checks that the bot is idle and then presses Stop as two separate steps. An
  alert that arrives in the brief moment between them can't be seen. See
  [Known issues and limitations](README.md#known-issues-and-limitations).
- This project covers the controller only. Problems in the Trade Secrets app itself are best reported to its makers
  through their own channels.
