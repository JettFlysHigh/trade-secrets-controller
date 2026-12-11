# Static analysis with PSScriptAnalyzer and the repo's PSScriptAnalyzerSettings.psd1. Same command locally and in CI
# (Windows PowerShell 5.1, so the results match what the scripts run on). Exit code 1 on any finding.
#   Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Scope CurrentUser   (once)
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\lint.ps1
param([string]$Version = '1.25.0')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$mod = Get-Module -ListAvailable PSScriptAnalyzer | Where-Object { $_.Version -eq $Version } | Select-Object -First 1
if (-not $mod) { throw "PSScriptAnalyzer $Version is not installed: Install-Module PSScriptAnalyzer -RequiredVersion $Version -Scope CurrentUser" }
# The module ships Authenticode-signed by Microsoft; refuse a copy that isn't.
$sig = Get-AuthenticodeSignature (Join-Path $mod.ModuleBase 'PSScriptAnalyzer.psd1')
if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') { throw "PSScriptAnalyzer $Version signature is $($sig.Status) ($($sig.SignerCertificate.Subject))" }
Import-Module $mod.Path
$found = @(Invoke-ScriptAnalyzer -Path $root -Recurse -Settings (Join-Path $root 'PSScriptAnalyzerSettings.psd1'))
foreach ($f in $found) {
  $rel = $f.ScriptPath.Substring($root.Length + 1)
  if ($env:GITHUB_ACTIONS) { Write-Output "::error file=$($rel -replace '\\', '/'),line=$($f.Line)::$($f.RuleName): $($f.Message)" }
  else { Write-Output ('{0}:{1} {2} [{3}] {4}' -f $rel, $f.Line, $f.Severity, $f.RuleName, $f.Message) }
}
Write-Output "PSScriptAnalyzer $Version`: $($found.Count) finding(s)"
exit [int]($found.Count -gt 0)
