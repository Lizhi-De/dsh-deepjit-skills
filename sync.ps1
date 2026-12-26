# DeepJIT Skill Sync — watches ~/.dsh/deepjit/skills/ and pushes to GitHub
param([switch]$Watch, [int]$IntervalSeconds = 60)

$skillDir = "$env:USERPROFILE\.dsh\deepjit\skills"
$repoDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ghExe = "C:\Program Files\GitHub CLI\gh.exe"

function Sync-Skills {
    if (-not (Test-Path $skillDir)) { return }
    $changed = $false
    Get-ChildItem $skillDir -Directory | ForEach-Object {
        $dest = Join-Path $repoDir "skills\$($_.Name)"
        if (-not (Test-Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }
        robocopy $_.FullName $dest /MIR /NFL /NDL /NJH /NJS | Out-Null
        if ($LASTEXITCODE -lt 8) { $changed = $true }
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