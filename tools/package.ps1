# Builds the release ZIP: dist\TradeSecretsController-<version>.zip with one top folder holding the runtime files listed in
# src\MANIFEST.txt plus README.md, LICENSE and CHANGELOG.md, and dist\SHA256SUMS.txt for the ZIP.
# Fails if a required file is missing, the version is not semantic (x.y.z), or the finished ZIP does not contain exactly
# the expected files. Only reads the repository; writes only to -OutDir.
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\package.ps1 [-OutDir .\dist]
param([string]$OutDir = (Join-Path (Split-Path $PSScriptRoot) 'dist'), [switch]$PassThru)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$root = Split-Path $PSScriptRoot
$src = Join-Path $root 'src'

$version = ([IO.File]::ReadAllText((Join-Path $src 'VERSION'))).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "src\VERSION must be a semantic version like 1.2.3 (is '$version')" }
$runtime = @(Get-Content -LiteralPath (Join-Path $src 'MANIFEST.txt') | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
foreach ($must in 'Setup.cmd', 'install.ps1', 'ts-common.ps1', 'ts-scheduler.ps1', 'TradeSecretsControl.ps1', 'VERSION', 'MANIFEST.txt') {
  if ($runtime -notcontains $must) { throw "src\MANIFEST.txt doesn't list $must" }
}
$files = [ordered]@{}   # name in the ZIP folder -> source file
foreach ($n in $runtime) { $files[$n] = Join-Path $src $n }
foreach ($n in 'README.md', 'LICENSE', 'CHANGELOG.md') { $files[$n] = Join-Path $root $n }
$missing = @($files.Keys | Where-Object { -not (Test-Path -LiteralPath $files[$_] -PathType Leaf) })
if ($missing) { throw "Can't package: missing $($missing -join ', ')" }

$name = "TradeSecretsController-$version"
New-Item -ItemType Directory -Force $OutDir | Out-Null
$zip = Join-Path (Resolve-Path $OutDir) "$name.zip"
Remove-Item -LiteralPath $zip -ErrorAction SilentlyContinue
$fs = [IO.File]::Open($zip, 'CreateNew')
try {
  $a = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create)
  try { foreach ($n in $files.Keys) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($a, $files[$n], "$name/$n", 'Optimal') } }
  finally { $a.Dispose() }
} finally { $fs.Dispose() }

# Completeness check on the finished ZIP: exactly the expected files, all under the one top folder, none empty.
$z = [IO.Compression.ZipFile]::OpenRead($zip)
try {
  $entries = @($z.Entries | ForEach-Object { $_.FullName })
  $empty = @($z.Entries | Where-Object { $_.Length -eq 0 } | ForEach-Object { $_.FullName })
} finally { $z.Dispose() }
$expected = @($files.Keys | ForEach-Object { "$name/$_" })
$diff = @(Compare-Object $expected $entries)
if ($diff -or $empty) { Remove-Item -LiteralPath $zip; throw "ZIP check failed: $(($diff | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" }) -join ', ') $(if ($empty) { "empty: $($empty -join ', ')" })" }

$hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
$sums = Join-Path (Split-Path $zip) 'SHA256SUMS.txt'
[IO.File]::WriteAllText($sums, "$hash  $name.zip`n", (New-Object Text.UTF8Encoding($false)))
$result = [pscustomobject]@{ Version = $version; Zip = $zip; Sha256 = $hash; Sums = $sums; Files = $entries }
if ($PassThru) { $result } else { "Built $zip ($($entries.Count) files, SHA-256 $hash)"; $entries | ForEach-Object { "  $_" } }
