# sync-api.ps1 v3 (2026-12-27) - DeepJIT -> GitHub OUTBOX ONLY through GitHub REST API.
# Works when github.com:443 git transport is blocked but gh api works.
# Never pushes main, never copies hand-authored skills, stages in an isolated directory, opens PR only.
param(
  [switch]$Watch,
  [int]$IntervalSeconds = 60,
  [switch]$Once,
  [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$RepoSlug   = 'Lizhi-De/dsh-deepjit-skills'
$RepoDir    = 'D:\Codex\dsh-deepjit-skills'
$DeepJitDir = Join-Path $env:USERPROFILE '.dsh\deepjit'
$Git        = 'D:\Codex\tools\Git\cmd\git.exe'
$Gh         = 'C:\Program Files\GitHub CLI\gh.exe'
$Node       = 'C:\Users\ZhuanZ1\AppData\Local\Microsoft\WinGet\Packages\OpenJS.NodeJS.LTS_Microsoft.Winget.Source_8wekyb3d8bbwe\node-v24.20.0-win-x64\node.exe'
$LogDir     = 'D:\Codex\logs'
$LogFile    = Join-Path $LogDir 'deepjit-sync.log'
$SyncTmp    = 'D:\Codex\tmp\deepjit-sync'
$env:PATH   = (Split-Path -Parent $Git) + ';' + $env:PATH
foreach ($d in @($LogDir, $SyncTmp)) { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }

function Write-Log([string]$msg) {
  $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
  try { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 } catch { }
  Write-Output $line
}

function Invoke-GhApi {
  param([string]$Method = 'GET', [string]$Path, $Body = $null)
  $args = @('api', '--method', $Method, $Path)
  $tmp = $null
  if ($null -ne $Body) {
    $tmp = Join-Path $SyncTmp ('api-' + [guid]::NewGuid().ToString('N') + '.json')
    [IO.File]::WriteAllText($tmp, ($Body | ConvertTo-Json -Depth 20 -Compress), [Text.UTF8Encoding]::new($false))
    $args += @('--input', $tmp)
  }
  try {
    $out = @(& $Gh @args 2>&1)
    if ($LASTEXITCODE -ne 0) { throw ("gh api {0} {1} failed ({2}): {3}" -f $Method, $Path, $LASTEXITCODE, ($out -join ' ')) }
    return (($out -join "`n") | ConvertFrom-Json)
  } finally { if ($tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } }
}

$SecretPatterns = @('gh[pousr]_[A-Za-z0-9]{20,}', 'github_pat_[A-Za-z0-9_]{20,}', 'sk-(ws-)?[A-Za-z0-9._-]{20,}', '-----BEGIN [A-Z ]*PRIVATE KEY-----', 'Authorization\s*:\s*Bearer\s+[A-Za-z0-9._-]{12,}')

function Assert-SafeText([string]$path, [int]$maxBytes) {
  $item = Get-Item -LiteralPath $path -Force
  if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "reparse point rejected: $path" }
  if ($item.Length -lt 20 -or $item.Length -gt $maxBytes) { throw "size out of range ($($item.Length)): $path" }
  $text = [IO.File]::ReadAllText($item.FullName, [Text.Encoding]::UTF8)
  if ($text.IndexOf([char]0) -ge 0) { throw "NUL byte rejected: $path" }
  foreach ($pat in $SecretPatterns) { if ([regex]::IsMatch($text, $pat, [Text.RegularExpressions.RegexOptions]::IgnoreCase)) { throw "possible secret in artifact: $path" } }
}

function Get-GitBlobSha([byte[]]$bytes) {
  $header = [Text.Encoding]::ASCII.GetBytes("blob $($bytes.Length)" + [char]0)
  $all = New-Object byte[] ($header.Length + $bytes.Length)
  [Array]::Copy($header, 0, $all, 0, $header.Length)
  [Array]::Copy($bytes, 0, $all, $header.Length, $bytes.Length)
  $sha1 = [Security.Cryptography.SHA1]::Create()
  try { return (($sha1.ComputeHash($all) | ForEach-Object { $_.ToString('x2') }) -join '') } finally { $sha1.Dispose() }
}

function Invoke-Sync {
  $openJson = @(& $Gh pr list -R $RepoSlug --state open --json headRefName --jq '.[].headRefName' 2>$null)
  if ($LASTEXITCODE -ne 0) { throw "gh pr list failed ($LASTEXITCODE); check gh auth status" }
  if ($openJson | Where-Object { $_ -like 'autosync/*' }) { Write-Log 'skip: an autosync/* PR is already open'; return }

  $ref = Invoke-GhApi -Path "repos/$RepoSlug/git/ref/heads/main"
  $mainSha = $ref.object.sha
  # Preflight: stage only from a clean checkout exactly at remote main. This prevents a local
  # edit (for example a release version bump) from producing a registry for a different base.
  $dirty = @(& $Git -C $RepoDir status --porcelain 2>$null)
  if ($LASTEXITCODE -ne 0) { throw "git status failed ($LASTEXITCODE) for $RepoDir" }
  if ($dirty.Count -gt 0) { Write-Log 'skip: local repo has uncommitted changes; refusing to stage from a dirty checkout'; return }
  $localHead = (& $Git -C $RepoDir rev-parse HEAD 2>$null).Trim()
  if ($LASTEXITCODE -ne 0 -or $localHead -ne $mainSha) { Write-Log "skip: local HEAD $localHead is not remote main $mainSha; fast-forward the local repo first"; return }
  $mainCommit = Invoke-GhApi -Path "repos/$RepoSlug/git/commits/$mainSha"
  $baseTreeSha = $mainCommit.tree.sha
  $remoteTree = Invoke-GhApi -Path "repos/$RepoSlug/git/trees/$baseTreeSha`?recursive=1"
  $remoteSha = @{}
  foreach ($e in $remoteTree.tree) { if ($e.type -eq 'blob') { $remoteSha[$e.path] = $e.sha } }

  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $stage = Join-Path $SyncTmp ("stage-$stamp-" + [guid]::NewGuid().ToString('N').Substring(0, 6))
  $branch = "autosync/$stamp"
  $remoteBranchCreated = $false
  try {
    foreach ($d in @('scripts', 'skills', 'flows')) { New-Item -ItemType Directory -Path (Join-Path $stage $d) -Force | Out-Null }
    foreach ($f in @('package.json', 'LICENSE', 'CHANGELOG.md')) { Copy-Item -LiteralPath (Join-Path $RepoDir $f) -Destination (Join-Path $stage $f) -Force }
    Get-ChildItem -LiteralPath (Join-Path $RepoDir 'scripts') -File -Filter '*.cjs' | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $stage 'scripts') -Force }
    $hand = Join-Path $RepoDir 'skills\github-first'
    if (Test-Path -LiteralPath $hand) { Copy-Item -LiteralPath $hand -Destination (Join-Path $stage 'skills\github-first') -Recurse -Force }

    $skillCount = 0; $flowCount = 0
    $srcSkills = Join-Path $DeepJitDir 'skills'
    if (Test-Path -LiteralPath $srcSkills) {
      foreach ($d in (Get-ChildItem -LiteralPath $srcSkills -Directory -Force | Where-Object { $_.Name -like 'deepjit-*' } | Sort-Object Name)) {
        if ($d.Name -notmatch '^[a-z0-9][a-z0-9-]{1,63}$') { throw "invalid skill name: $($d.Name)" }
        $src = Join-Path $d.FullName 'SKILL.md'
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw "missing SKILL.md: $src" }
        if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "reparse point rejected: $($d.FullName)" }
        $null = Assert-SafeText $src 262144
        $dstDir = Join-Path $stage "skills\$($d.Name)"
        New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
        Copy-Item -LiteralPath $src -Destination (Join-Path $dstDir 'SKILL.md') -Force
        $skillCount++
      }
    }
    $srcFlows = Join-Path $DeepJitDir 'flows'
    if (Test-Path -LiteralPath $srcFlows) {
      foreach ($f in (Get-ChildItem -LiteralPath $srcFlows -File -Force | Where-Object { $_.Extension -eq '.json' } | Sort-Object Name)) {
        if ($f.Name -notmatch '^[a-z0-9][a-z0-9-]{1,79}\.json$') { throw "invalid flow name: $($f.Name)" }
        $null = Assert-SafeText $f.FullName 1048576
        try { $null = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { throw "invalid flow JSON: $($f.Name)" }
        Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $stage "flows\$($f.Name)") -Force
        $flowCount++
      }
    }
    Write-Log "collected $skillCount generated skills, $flowCount flows"

    $null = & $Node (Join-Path $stage 'scripts\build-registry.cjs') --write 2>&1
    if ($LASTEXITCODE -ne 0) { throw "registry generation failed ($LASTEXITCODE)" }
    $validation = @(& $Node (Join-Path $stage 'scripts\validate-artifacts.cjs') 2>&1)
    if ($LASTEXITCODE -ne 0) { throw ("artifact validation failed ({0}): {1}" -f $LASTEXITCODE, ($validation -join ' ')) }

    $changed = @()
    $artifacts = @()
    $deep = Join-Path $stage 'skills'
    foreach ($f in (Get-ChildItem -LiteralPath $deep -Recurse -File -Force | Where-Object { $_.FullName -match '\\skills\\deepjit-' })) {
      $rel = $f.FullName.Substring($stage.Length + 1).Replace('\', '/')
      $artifacts += ,@($rel, $f.FullName)
    }
    foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $stage 'flows') -File -Force)) {
      $rel = 'flows/' + $f.Name
      $artifacts += ,@($rel, $f.FullName)
    }
    $artifacts += ,@('registry.json', (Join-Path $stage 'registry.json'))
    foreach ($a in $artifacts) {
      $rel = $a[0]; $bytes = [IO.File]::ReadAllBytes($a[1]); $sha = Get-GitBlobSha $bytes
      if ($remoteSha[$rel] -ne $sha) { $changed += ,@{ path = $rel; bytes = $bytes; sha = $sha } }
    }
    if ($changed.Count -eq 0) { Write-Log 'no generated-artifact changes; nothing to publish'; return }
    Write-Log ("changed artifacts: " + (($changed | ForEach-Object { $_.path }) -join ', '))
    if ($DryRun) { Write-Log ("DRY RUN; would open PR for {0} changed artifact(s)" -f $changed.Count); return }

    $entries = @()
    foreach ($c in $changed) {
      $blob = Invoke-GhApi -Method 'POST' -Path "repos/$RepoSlug/git/blobs" -Body @{ content = [Convert]::ToBase64String($c.bytes); encoding = 'base64' }
      if ($blob.sha -ne $c.sha) { throw "blob sha mismatch for $($c.path): local=$($c.sha) remote=$($blob.sha)" }
      $entries += @{ path = $c.path; mode = '100644'; type = 'blob'; sha = $blob.sha }
    }
    $newTree = Invoke-GhApi -Method 'POST' -Path "repos/$RepoSlug/git/trees" -Body @{ base_tree = $baseTreeSha; tree = $entries }
    $commitMsg = "sync: publish DeepJIT artifacts ($stamp)`n`nGenerated artifacts only: $skillCount generated skills, $flowCount flows, registry regenerated and validated locally."
    $newCommit = Invoke-GhApi -Method 'POST' -Path "repos/$RepoSlug/git/commits" -Body @{ message = $commitMsg; tree = $newTree.sha; parents = @($mainSha) }
    $null = Invoke-GhApi -Method 'POST' -Path "repos/$RepoSlug/git/refs" -Body @{ ref = "refs/heads/$branch"; sha = $newCommit.sha }
    $remoteBranchCreated = $true

    $title = "sync: DeepJIT artifacts $stamp"
    $body = @"
Automated outbox PR from the local DeepJIT watcher (GitHub API mode). Generated artifacts only.

- generated skills: $skillCount (deepjit-* only)
- generated flows: $flowCount
- registry.json regenerated and validated before upload (schema, size, secret-pattern, JSON checks)
- hand-authored skills are not touched by this sync
- changed artifacts: $($changed.Count)

Review the diff, wait for the ``validate`` check, then merge or close. This bot never pushes main.
"@
    try {
      $prOut = @(& $Gh pr create -R $RepoSlug --base main --head $branch --title $title --body $body 2>&1)
      if ($LASTEXITCODE -ne 0) { throw ("gh pr create failed ({0}): {1}" -f $LASTEXITCODE, ($prOut -join ' ')) }
    } catch {
      if ($remoteBranchCreated) {
        try { $null = Invoke-GhApi -Method 'DELETE' -Path "repos/$RepoSlug/git/refs/heads/$branch" } catch { }
        $remoteBranchCreated = $false
      }
      throw
    }
    $remoteBranchCreated = $false
    Write-Log ("PR created: " + ($prOut -join ' '))
  } finally {
    if (Test-Path -LiteralPath $stage) {
      $resolved = (Resolve-Path -LiteralPath $stage).Path
      if ($resolved.StartsWith($SyncTmp + '\') -and (Split-Path -Leaf $resolved) -like 'stage-*') { Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue }
    }
  }
}

$mutex = New-Object System.Threading.Mutex($false, 'Global\DeepJIT-SkillSync-Outbox')
$got = $false
try {
  try { $got = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $got = $true }
  if (-not $got) { Write-Log 'another sync instance is active; exiting'; exit 0 }
  if ($Watch) {
    Write-Log "watcher started (API outbox mode, interval ${IntervalSeconds}s)"
    while ($true) {
      try { Invoke-Sync } catch { Write-Log ("ERROR: " + $_.Exception.Message) }
      Start-Sleep -Seconds $IntervalSeconds
    }
  } else {
    try { Invoke-Sync } catch { Write-Log ("ERROR: " + $_.Exception.Message); exit 1 }
  }
} finally {
  if ($got) { try { $mutex.ReleaseMutex() } catch { } }
  $mutex.Dispose()
}
