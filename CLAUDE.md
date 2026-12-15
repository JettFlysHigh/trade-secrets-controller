# trade-secrets-controller: project instructions

Shared standards (security, privacy, versioning, API quotas) come from the global ~/.claude/CLAUDE.md; this file holds
only what is specific to this public repository.

- Windows PowerShell 5.1 controller for the Trade Secrets app. It must never place or influence trades: it only starts
  and stops the app, and stops only when the bot is idle. Do not add features beyond that scope.
- Tests are mocked (no app, brokerage or network): `powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-tests.ps1`;
  CI also parses every script, runs PSScriptAnalyzer and the shared baseline privacy check.
- Version in `src/VERSION`; `tools/prepare-release.ps1 -Version X` prepares a release; tag `vX` builds the ZIP and
  SHA256SUMS. The release workflow checks the package with `repo-check.mjs --package`.
- Review levels (sovio-engineering-standards docs/sovio-decision-quality-standard.md): every pull request is Level A
  (routine), B (independent review record pinned to the diff) or C (owner decision: install, scheduling and release
  packaging), classified by `.sovio/quality.json` and enforced by "Sovio quality gate (trusted)".
  `scripts/sovio-quality.mjs` is a copy of the shared gate: never edit it here.
- Public: screenshots come from `tools/render-screenshots.ps1` (simulated data). Look at every image and run
  `node .github/actions/baseline/repo-check.mjs` before publishing anything. Merge only with the noreply identity.
