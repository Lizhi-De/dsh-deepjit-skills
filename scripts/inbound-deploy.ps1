# inbound-deploy.ps1 - pull a DeepJIT skills GitHub Release, verify provenance/checksums, stage it.
# Default is VERIFY/STAGE ONLY. -Apply requires an explicit safe -Destination and makes a backup first.
# This script never restarts DSH. New skills take effect on the next DSH reload/session.
param(
  [string]$Tag = 'latest',
  [string]$RepoSlug = 'Lizhi-De/dsh-deepjit-skills',
  [string]$WorkRoot = 'D:\Codex\tmp\deepjit-inbound',
  [string]$Destination = '',
  [switch]$Apply
)
$ErrorActionPreference = 'Stop'
$Gh = 'C:\Program Files\GitHub CLI\gh.exe'
$Node = 'C:\Users\ZhuanZ1\AppData\Local\Microsoft\WinGet\Packages\OpenJS.NodeJS.LTS_Microsoft.Winget.Source_8wekyb3d8bbwe\node-v24.20.0-win-x64\node.exe'
$Tar = Join-Path $env:SystemRoot 'System32\tar.exe'
$LogFile = 'D:\Codex\logs\deepjit-inbound.log'
function Log([string]$m) { $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m; Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8; Write-Output $line }
if (-not (Test-Path -LiteralPath 'D:\Codex\logs')) { New-Item -ItemType Directory -Path 'D:\Codex\logs' -Force | Out-Null }
if (-not (Test-Path -LiteralPath $WorkRoot)) { New-Item -ItemType Directory -Path $WorkRoot -Force | Out-Null }

try {
  if ($Tag -eq 'latest') { $Tag = (& $Gh release view --repo $RepoSlug --json tagName --jq '.tagName' 2>$null).Trim() }
  if ($Tag -notmatch '^v\d+\.\d+\.\d+$') { throw "invalid tag: $Tag" }
  $version = $Tag.Substring(1)
  $asset = "dsh-deepjit-skills-$Tag.tar.gz"
  if ($WorkRoot -notlike 'D:\Codex\tmp\*') { throw "WorkRoot must be under D:\Codex\tmp" }
  $downloadDir = Join-Path $WorkRoot $Tag
  $extractDir = Join-Path $WorkRoot ("extract-$Tag-" + [guid]::NewGuid().ToString('N').Substring(0, 6))
  if (Test-Path -LiteralPath $downloadDir) { Remove-Item -LiteralPath $downloadDir -Recurse -Force }
  New-Item -ItemType Directory -Path $downloadDir, $extractDir -Force | Out-Null
  Log "downloading $Tag assets"
  & $Gh release download $Tag --repo $RepoSlug --dir $downloadDir --clobber 2>&1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "gh release download failed ($LASTEXITCODE)" }

  $archive = Join-Path $downloadDir $asset
  $sumsFile = Join-Path $downloadDir 'SHA256SUMS'
  if (-not (Test-Path -LiteralPath $archive) -or -not (Test-Path -LiteralPath $sumsFile)) { throw 'release assets missing tarball or SHA256SUMS' }
  Log 'verifying build provenance attestation'
  & $Gh attestation verify $archive --repo $RepoSlug 2>&1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "attestation verification failed ($LASTEXITCODE)" }
  & $Gh attestation verify (Join-Path $downloadDir 'sbom.cdx.json') --repo $RepoSlug 2>&1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "SBOM attestation verification failed ($LASTEXITCODE)" }

  $checked = 0
  foreach ($line in (Get-Content -LiteralPath $sumsFile -Encoding UTF8)) {
    if ($line -notmatch '^([0-9a-f]{64})\s+\*?([^/\\]+)$') { throw "malformed SHA256SUMS line: $line" }
    $expected = $Matches[1].ToLowerInvariant(); $name = $Matches[2]
    if ($name -in @('SHA256SUMS')) { throw 'unexpected checksum target' }
    $file = Join-Path $downloadDir $name
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "checksum target missing: $name" }
    $actual = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $expected) { throw "SHA256 mismatch: $name" }
    $checked++
  }
  if ($checked -lt 1) { throw 'SHA256SUMS had no entries' }

  foreach ($entry in @(& $Tar -tzf $archive)) {
    if ($LASTEXITCODE -ne 0) { throw "tar list failed" }
    if ($entry -match '(^[/\\])|(^|[/\\])\.\.([/\\]|$)') { throw "unsafe tar entry: $entry" }
  }
  & $Tar -xzf $archive -C $extractDir
  if ($LASTEXITCODE -ne 0) { throw "tar extract failed ($LASTEXITCODE)" }
  $roots = @(Get-ChildItem -LiteralPath $extractDir -Directory)
  $pkgRoot = Join-Path $extractDir "dsh-deepjit-skills-$Tag"
  if ($roots.Count -ne 1 -or $roots[0].FullName -ne $pkgRoot) { throw 'unexpected package root' }
  $pkg = Get-Content -Raw -LiteralPath (Join-Path $pkgRoot 'package.json') | ConvertFrom-Json
  if ($pkg.version -ne $version) { throw "package version mismatch: $($pkg.version) != $version" }
  Log 'validating extracted package registry and artifacts'
  & $Node (Join-Path $pkgRoot 'scripts\validate-artifacts.cjs') 2>&1 | ForEach-Object { Log $_ }
  if ($LASTEXITCODE -ne 0) { throw "artifact validation failed ($LASTEXITCODE)" }
  Log "verified $Tag ($checked checksums): provenance OK, artifacts OK, staged at $pkgRoot"

  if (-not $Apply) { Log 'verify-only mode; no deployment. Pass -Apply -Destination <safe dir> to deploy.'; return }

  if (-not $Destination) { throw '-Apply requires -Destination' }
  $dest = [IO.Path]::GetFullPath($Destination).TrimEnd('\')
  $dshSkills = [IO.Path]::GetFullPath((Join-Path $env:USERPROFILE '.dsh\skills')).TrimEnd('\')
  $allowed = ($dest.StartsWith('D:\Codex\deliver\')) -or $dest.StartsWith($dshSkills + '\')
  if (-not $allowed) { throw "unsafe Destination (allowed: D:\Codex\deliver\* or ~\.dsh\skills\*): $dest" }
  $parent = Split-Path -Parent $dest
  if (-not (Test-Path -LiteralPath $parent)) { throw "destination parent missing: $parent" }
  $incoming = Join-Path $parent ('.incoming-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
  Copy-Item -LiteralPath $pkgRoot -Destination $incoming -Recurse -Force
  $backupDir = $null
  if (Test-Path -LiteralPath $dest) {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backupRoot = 'D:\Codex\backup\deepjit-inbound'
    if (-not (Test-Path -LiteralPath $backupRoot)) { New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null }
    $backupDir = Join-Path $backupRoot ("$Tag-$stamp-" + [guid]::NewGuid().ToString('N').Substring(0, 6))
    Copy-Item -LiteralPath $dest -Destination $backupDir -Recurse -Force
    Log "backup created: $backupDir"
    Remove-Item -LiteralPath $dest -Recurse -Force
  }
  try {
    Move-Item -LiteralPath $incoming -Destination $dest
  } catch {
    if ($backupDir -and (Test-Path -LiteralPath $backupDir) -and -not (Test-Path -LiteralPath $dest)) { Copy-Item -LiteralPath $backupDir -Destination $dest -Recurse -Force }
    throw
  }
  Log "deployed $Tag to $dest; DSH was NOT restarted. Rollback source: $backupDir"
} catch {
  Log ("ERROR: " + $_.Exception.Message)
  throw
}
