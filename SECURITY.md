# Security policy

## Reporting a vulnerability

Please report security problems **privately** through GitHub:
[Report a vulnerability](https://github.com/JettFlysHigh/trade-secrets-controller/security/advisories/new)
(repository **Security** tab > **Advisories** > **Report a vulnerability**). Don't open a public issue for them.

Include what you found, how to reproduce it, and which version you used (shown at the bottom of the Settings window,
or `Setup.cmd -Status`). You'll get an answer on the advisory; fixes are released as a new version and noted in
[CHANGELOG.md](CHANGELOG.md).

## Supported versions

Only the latest release gets fixes. Update by installing the newest release (see [README](README.md#update-repair-rollback-and-uninstall)).

## Scope and design notes

- The controller runs as your Windows user with normal rights; it needs no administrator rights and installs no
  service. Its scheduled task runs only while you're signed in.
- It talks to Trade Secrets only through the app's own window (UI Automation), its local status endpoint
  (`http://127.0.0.1:5671/api/status`, fields `started` and `current_action` only, and only when the listener belongs to
  the bot's own process tree), and standard Windows process information (command lines only of WebView2 processes).
  It makes no other network connections and sends no telemetry. The full list is in
  [What it accesses](README.md#what-it-accesses).
- The release ZIP is built by GitHub Actions from the tagged commit; `SHA256SUMS.txt` (published with it) detects a
  corrupted or altered download but isn't a signature. The scripts aren't code-signed.
- It never uses, stores or logs the bot's log messages (they arrive in the status response), which can contain
  account details.
- It's external UI automation: it can't make "stop only when idle" atomic. See
  [Known issues and limitations](README.md#known-issues-and-limitations) for the remaining gap.
- Problems in the Trade Secrets app itself belong to its makers, not to this project.
