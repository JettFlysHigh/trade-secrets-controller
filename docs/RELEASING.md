# Releasing

The project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html): `MAJOR.MINOR.PATCH`.

- **PATCH** (1.0.0 -> 1.0.1): bug fixes only; settings and behaviour stay compatible.
- **MINOR** (1.0.1 -> 1.1.0): new features or options that existing settings keep working with.
- **MAJOR** (1.1.0 -> 2.0.0): changes that need the user to do something (incompatible settings, removed options).

## Where the version lives

[`src/VERSION`](../src/VERSION) is the only place the version is written. `ts-common.ps1` reads it (`$TsVersion`), the
Settings window and Technical details show it, `install.ps1` refuses to install a copy without a valid one, `tools/package.ps1`
names the ZIP after it, and the release workflow checks that the tag matches it. The tests check that `VERSION`,
`CHANGELOG.md` and the package name agree.

## Changelog

[`CHANGELOG.md`](../CHANGELOG.md) follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Add every
user-visible change under `## [Unreleased]` in the same pull request as the change (sections `Added`, `Changed`,
`Fixed`, `Removed`, `Security`). Between releases, `src/VERSION` already holds the version the Unreleased changes will
ship as; bump it in the first pull request after a release that needs a different number.

**Write for users.** The CHANGELOG section becomes the public release notes (and ships in the ZIP), so write it for
someone who just installs the app: what changed for them, in plain English, starting with anything that affects
trading days or upgrades; security changes described by what they protect. Leave out file and function names, test
counts, pull request mechanics, CI tool names and internal development practices. Put those technical details in
[`docs/TECHNICAL-CHANGES.md`](TECHNICAL-CHANGES.md) under the same version and link it at the end of the section.

## Making a release

1. On a branch, run (Windows PowerShell, in the repository folder):

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\prepare-release.ps1 -Version 1.0.0
   ```

   It writes the version to `src/VERSION` and turns `## [Unreleased]` into `## [1.0.0] - <today>` with a new, empty
   Unreleased section above it, and updates the links at the bottom. Review the diff (doing the same by hand is fine).
2. Commit, open a pull request, let CI pass (tests + package check), and merge it to `main`.
3. Tag the merge commit on `main` and push the tag (any shell with git):

   ```
   git checkout main
   git pull
   git tag v1.0.0
   git push origin v1.0.0
   ```

4. The [release workflow](../.github/workflows/release.yml) then checks that the tag equals `v` + `src/VERSION`, that the
   tagged commit is on `main` and that `CHANGELOG.md` has a dated section for the version; runs the tests; builds
   `TradeSecretsController-<version>.zip` and `SHA256SUMS.txt` with `tools/package.ps1`; and creates the GitHub release
   with both files and that CHANGELOG section as the release notes. If any check fails nothing is published: fix it,
   delete the tag (`git tag -d v1.0.0` and `git push origin :refs/tags/v1.0.0`) and tag again.

## Building the package locally

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\package.ps1
```

Writes `dist\TradeSecretsController-<version>.zip` (one folder: the runtime files listed in `src/MANIFEST.txt` plus
README.md, LICENSE and CHANGELOG.md) and `dist\SHA256SUMS.txt`. It fails if a file is missing or the ZIP doesn't contain
exactly the expected files. `dist\` is ignored by git.

If you add a file the installed app needs, list it in [`src/MANIFEST.txt`](../src/MANIFEST.txt); Setup and the
package check both read that list.
