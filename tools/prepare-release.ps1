# Prepares a release on a branch: writes the version to src\VERSION and turns the "## [Unreleased]" section of
# CHANGELOG.md into "## [<version>] - <date>" (with a new empty Unreleased section above it). Review, commit, merge to
# main, then tag v<version> on main (docs/RELEASING.md). Changes only those two files.
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\prepare-release.ps1 -Version 1.0.0 [-Date 2026-12-31]
param([Parameter(Mandatory)][string]$Version, [string]$Date = (Get-Date).ToString('yyyy-MM-dd'), [string]$Root)
$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path $PSScriptRoot -Parent }   # computed here: $PSScriptRoot is empty in param defaults on Windows PowerShell 5.1
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Version must be x.y.z (is '$Version')" }
if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$') { throw "Date must be yyyy-MM-dd (is '$Date')" }
$log = Join-Path $Root 'CHANGELOG.md'
$text = [IO.File]::ReadAllText($log)
if ($text -match "(?m)^## \[$([regex]::Escape($Version))\]") { throw "CHANGELOG.md already has a section for $Version" }
$m = [regex]::Match($text, '(?ms)^## \[Unreleased\][ \t]*\r?\n(.*?)(?=^## |^\[Unreleased\]:|\z)')
if (-not $m.Success) { throw 'CHANGELOG.md has no "## [Unreleased]" section' }
if ($m.Groups[1].Value -notmatch '(?m)^- ') { throw 'The Unreleased section has no entries; nothing to release' }
$nl = if ($text -match "`r`n") { "`r`n" } else { "`n" }
$text = $text.Remove($m.Index, $m.Length).Insert($m.Index, "## [Unreleased]$nl$nl## [$Version] - $Date$nl$($m.Groups[1].Value)")
$repo = 'https://github.com/JettFlysHigh/trade-secrets-controller'
$text = [regex]::Replace($text, '(?m)^\[Unreleased\]:.*$', "[Unreleased]: $repo/compare/v$Version...HEAD$nl[$Version]: $repo/releases/tag/v$Version")
[IO.File]::WriteAllText($log, $text, (New-Object Text.UTF8Encoding($false)))
[IO.File]::WriteAllText((Join-Path $Root 'src\VERSION'), "$Version`n", (New-Object Text.UTF8Encoding($false)))
"VERSION = $Version; CHANGELOG section [$Version] - $Date. Review the diff, commit, merge to main, then: git tag v$Version; git push origin v$Version"
