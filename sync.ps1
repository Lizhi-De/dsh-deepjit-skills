# DeepJIT Skill Sync — watches ~/.dsh/deepjit/{skills,flows}/ and pushes to GitHub
param([switch]$Watch, [int]$IntervalSeconds = 60)

$deepjitDir = "$env:USERPROFILE\.dsh\deepjit"
$repoDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ghExe = "C:\Program Files\GitHub CLI\gh.exe"

function Sync-Skills {
    $changed = $false
    foreach ($kind in @('skills', 'flows')) {
        $src = Join-Path $deepjitDir $kind
        if (-not (Test-Path $src)) { continue }
        $destRoot = Join-Path $repoDir $kind
        if (-not (Test-Path $destRoot)) { New-Item -ItemType Directory -Path $destRoot -Force | Out-Null }
        Get-ChildItem $src -File | ForEach-Object {
            robocopy $src $destRoot $_.Name /NFL /NDL /NJH /NJS | Out-Null
            if ($LASTEXITCODE -lt 8) { $changed = $true }
        }
    }
    if ($changed) {
        Set-Location $repoDir
        & $ghExe auth status 2>$null
        if ($LASTEXITCODE -eq 0) {
            git add -A
            git commit -m "sync: auto-publish compiled skills ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))"
            git push
            Write-Host "[DeepJIT Sync] Pushed skills to GitHub"
        }
    }
}

if ($Watch) {
    while ($true) { Sync-Skills; Start-Sleep -Seconds $IntervalSeconds }
} else {
    Sync-Skills
}