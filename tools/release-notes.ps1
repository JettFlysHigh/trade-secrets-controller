# Prints the CHANGELOG.md section of one released version (used as the GitHub release notes by release.yml).
# Fails unless the section exists, is dated (## [x.y.z] - yyyy-MM-dd) and has entries.
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\release-notes.ps1 -Version 1.0.0
param([Parameter(Mandatory)][string]$Version, [string]$Root = (Split-Path $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$text = [IO.File]::ReadAllText((Join-Path $Root 'CHANGELOG.md'))
$m = [regex]::Match($text, "(?ms)^## \[$([regex]::Escape($Version))\] - (\d{4}-\d{2}-\d{2})[ \t]*\r?\n(.*?)(?=^## |^\[[^\]]+\]:|\z)")
if (-not $m.Success) { throw "CHANGELOG.md has no dated section '## [$Version] - yyyy-MM-dd'. Run tools\prepare-release.ps1 -Version $Version first." }
$body = $m.Groups[2].Value.Trim()
if ($body -notmatch '(?m)^- ') { throw "The CHANGELOG.md section for $Version has no entries" }
$body
