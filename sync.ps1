# sync.ps1 v2 (2026-12-27) - DeepJIT -> GitHub OUTBOX ONLY, via branch + Pull Request.
# Never pushes main, never copies hand-authored skills, never uses git add -A.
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
$env:GIT_TERMINAL_PROMPT = '0'
# gh shells out to git for repo/branch detection; Task Scheduler does not inherit our session PATH.
$env:PATH = (Split-Path -Parent $Git) + ';' + $env:PATH
foreach ($d in @($LogDir, $SyncTmp)) { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }

function Write-Log([string]$msg) {
  $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
  try { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 } catch { }
  Write-Output $line
}

$SecretPatterns = @(
  'gh[pousr]_[A-Za-z0-9]{20,}',
  'github_pat_[A-Za-z0-9_]{20,}',
  'sk-(ws-)?[A-Za-z0-9._-]{20,}',
  '-----BEGIN [A-Z ]*PRIVATE KEY-----',
  'Authorization\s*:\s*Bearer\s+[A-Za-z0-9._-]{12,}'
)

function Assert-SafeText([string]$path, [int]$maxBytes) {
  $item = Get-Item -LiteralPath $path -Force
  if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "reparse point rejected: $path" }
  if ($item.Length -lt 20 -or $item.Length -gt $maxBytes) { throw "size out of range ($($item.Length)): $path" }
  $text = [IO.File]::ReadAllText($item.FullName, [Text.Encoding]::UTF8)
  if ($text.IndexOf([char]0) -ge 0) { throw "NUL byte rejected: $path" }
  foreach ($pat in $SecretPatterns) {
    if ([regex]::IsMatch($text, $pat, [Text.RegularExpressions.RegexOptions]::IgnoreCase)) { throw "possible secret ($pat) in artifact: $path" }
  }
  return $text
}

function Invoke-Sync {
  # Refuse to create a second PR while an automated PR is already awaiting review.
  $open = @(& $Gh pr list -R $RepoSlug --state open --json headRefName --jq '.[].headRefName' 2>$null)
  if ($LASTEXITCODE -ne 0) { throw "gh auth/pr list failed (exit $LASTEXITCODE); check gh auth status" }
  if ($open | Where-Object { $_ -like 'autosync/*' }) { Write-Log 'skip: an autosync/* PR is already open'; return }

  & $Git -C $RepoDir fetch origin --prune --quiet
  if ($LASTEXITCODE -ne 0) { throw "git fetch failed ($LASTEXITCODE)" }

  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $branch = "autosync/$stamp"
  $wt = Join-Path $SyncTmp ("wt-$stamp-" + ([guid]::NewGuid().ToString('N').Substring(0, 6)))
  $created = $false
  try {
    & $Git -C $RepoDir worktree add -b $branch $wt origin/main --quiet
    if ($LASTEXITCODE -ne 0) { throw "git worktree add failed ($LASTEXITCODE)" }
    $created = $true
    $skillCount = 0; $flowCount = 0

    # Generated skills only: deepjit-* directories, one SKILL.md each. Hand-authored skills stay untouched.
    $srcSkills = Join-Path $DeepJitDir 'skills'
    if (Test-Path -LiteralPath $srcSkills) {
      foreach ($d in (Get-ChildItem -LiteralPath $srcSkills -Directory -Force | Where-Object { $_.Name -like 'deepjit-*' } | Sort-Object Name)) {
        if ($d.Name -notmatch '^[a-z0-9][a-z0-9-]{1,63}$') { throw "invalid skill name: $($d.Name)" }
        $src = Join-Path $d.FullName 'SKILL.md'
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw "missing SKILL.md: $src" }
        $null = Assert-SafeText $src 262144
        $dstDir = Join-Path $wt "skills\$($d.Name)"
        if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Path $dstDir -Force | Out-Null }
        Copy-Item -LiteralPath $src -Destination (Join-Path $dstDir 'SKILL.md') -Force
        $skillCount++
      }
    }
    # Generated flows: every *.json from the DeepJIT flows directory.
    $srcFlows = Join-Path $DeepJitDir 'flows'
    if (Test-Path -LiteralPath $srcFlows) {
      foreach ($f in (Get-ChildItem -LiteralPath $srcFlows -File -Force | Where-Object { $_.Extension -eq '.json' } | Sort-Object Name)) {
        if ($f.Name -notmatch '^[a-z0-9][a-z0-9-]{1,79}\.json$') { throw "invalid flow name: $($f.Name)" }
        $null = Assert-SafeText $f.FullName 1048576
        try { $null = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { throw "invalid flow JSON: $($f.Name)" }
        Copy-Item -LiteralPath $f.FullName -Destination (Join-Path (Join-Path $wt 'flows') $f.Name) -Force
        $flowCount++
      }
    }
    Write-Log "collected $skillCount generated skills, $flowCount flows"

    & $Node (Join-Path $wt 'scripts\build-registry.cjs') --write | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "registry generation failed ($LASTEXITCODE)" }
    & $Node (Join-Path $wt 'scripts\validate-artifacts.cjs')
    if ($LASTEXITCODE -ne 0) { throw "artifact validation failed ($LASTEXITCODE)" }

    & $Git -C $wt add -- skills flows registry.json
    if ($LASTEXITCODE -ne 0) { throw "git add failed ($LASTEXITCODE)" }
    $status = @(& $Git -C $wt status --porcelain)
    if ($LASTEXITCODE -ne 0) { throw "git status failed ($LASTEXITCODE)" }
    if ($status.Count -eq 0) { Write-Log 'no generated-artifact changes; nothing to publish'; return }
    if ($DryRun) { Write-Log ("DRY RUN; would commit:`n" + ($status -join "`n")); return }

    & $Git -C $wt commit -m "sync: publish DeepJIT artifacts ($stamp)" --quiet
    if ($LASTEXITCODE -ne 0) { throw "git commit failed ($LASTEXITCODE)" }
    & $Git -C $wt push -u origin $branch --quiet
    if ($LASTEXITCODE -ne 0) { throw "git push branch failed ($LASTEXITCODE)" }

    $title = "sync: DeepJIT artifacts $stamp"
    $body = @"
Automated outbox PR from the local DeepJIT watcher. Generated artifacts only.

- generated skills: $skillCount (deepjit-* only)
- generated flows: $flowCount
- registry.json regenerated and validated before commit (schema, size, secret-pattern, JSON checks)
- hand-authored skills are not touched by this sync

Review the diff, wait for the ``validate`` check, then merge or close. This bot never pushes main.
"@
    $prUrl = & $Gh pr create -R $RepoSlug --base main --head $branch --title $title --body $body 2>&1
    if ($LASTEXITCODE -ne 0) { throw "gh pr create failed ($LASTEXITCODE): $($prUrl -join ' ')" }
    Write-Log ("PR created: " + ($prUrl -join ' '))
  } finally {
    if ($created) {
      try { & $Git -C $RepoDir worktree remove --force $wt 2>$null | Out-Null } catch { }
      try { & $Git -C $RepoDir branch -D $branch 2>$null | Out-Null } catch { }
      try { & $Git -C $RepoDir worktree prune 2>$null | Out-Null } catch { }
    }
  }
}

$mutex = New-Object System.Threading.Mutex($false, 'Global\DeepJIT-SkillSync-Outbox')
$got = $false
try {
  try { $got = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $got = $true }
  if (-not $got) { Write-Log 'another sync instance is active; exiting'; exit 0 }
  if ($Watch) {
    Write-Log "watcher started (interval ${IntervalSeconds}s, outbox PR mode)"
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
