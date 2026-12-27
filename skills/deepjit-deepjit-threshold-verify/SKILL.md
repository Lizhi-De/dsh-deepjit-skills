---
name: deepjit-deepjit-threshold-verify
description: Tune DeepJIT headless profile thresholds via apply_patch, then restart the sync watcher and verify end-to-end that mined flow patterns get compiled into skills/flows.
---
# DeepJIT headless config tuning + compile verification

Use when patterns are mined in `deepjit.db` but nothing compiles into skills/flows, or when you need to
prove a threshold change takes effect in the `headless` profile.

## Layout (Windows)
- Patch file to edit: `%USERPROFILE%\.dsh\profiles\headless\cordis.patch.yml`
- Installed plugin dist: `%USERPROFILE%\.dsh\profiles\headless\node_modules\@fly3366\deepjit\dist`
- Data dir: `%USERPROFILE%\.dsh\deepjit\` -> `deepjit.db`, `deepjit.log`, `skills\`, `flows\`
- Scheduled watcher task: `DeepJIT-Sync-Watch`; watcher process cmdline matches `sync.ps1` and `-Watch`
- Node LTS exe (for `node:sqlite` scripts): under
  `%LOCALAPPDATA%\Microsoft\WinGet\Packages\OpenJS.NodeJS.LTS_*\node-v24.*\node.exe`

## Step 1 - patch the thresholds (apply_patch)
Edit `cordis.patch.yml` so thresholds allow fast re-mining. Observed working values:
```yaml
-    summarizeIntervalMs: 3600000
-    minIntervalMs: 1800000
+    summarizeIntervalMs: 5000
+    minIntervalMs: 0
@@
-    minRepeat: 5
+    minRepeat: 1
@@
     compileCandidates: 1
+    minPatternValue: 0
     llmProvider: a3
```
Keep existing `compileCandidates`, `llmProvider`, `llmModel` lines intact.

## Step 2 - restart the watcher (pwsh)
Stop the scheduled task and kill any stray watcher processes, ignoring errors:
```powershell
try { Stop-ScheduledTask -TaskName "DeepJIT-Sync-Watch" -EA Stop } catch { "stop task: $_" }
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
  Where-Object { $_.CommandLine -match "sync\.ps1" -and $_.CommandLine -match "-Watch" } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -EA 0; "killed watcher $($_.ProcessId)" }
```
A `killed watcher <pid>` line is expected; the scheduled task may not exist (that is fine).

## Step 3 - confirm the effective config
```powershell
$dc = & dsh --profile headless --dump-config 2>&1 | Out-String
(($dc -split "`r?`n") | Select-String -Pattern "summarizeIntervalMs|minIntervalMs|minRepeat|minPatternValue|llmProvider|llmModel" |
  ForEach-Object { $_.Line.Trim() }) -join " ; "
```
Expect a single line echoing your new values (e.g. `summarizeIntervalMs: 5000 ; minIntervalMs: 0 ; minRepeat: 1 ; minPatternValue: 0`).

## Step 4 - inspect mined patterns (node:sqlite, read-only)
Write a small `.cjs` under a temp dir and run it with the Node LTS exe. Queries that matter:
- `select kind,count(*) c from patterns group by kind` (kinds seen: `flow-seq`, `intent`)
- `select id,kind,key,count,compiled,last_seen_ms from patterns where kind='flow-seq' order by last_seen_ms desc limit 6`
- `select max(last_seen_ms) m from patterns` compared to `new Date()` (freshness)
- `select count(*) c from traces`
- `select name,llm_provider,llm_model,updated_ms from artifacts` and the `artifacts` status column

## Step 5 - drive two matching sessions (compile gate)
`store.getHotPatterns(kind, minCount, minSessions, limit)` only returns rows with
`count >= minCount AND sessions_seen >= minSessions AND compiled = 0`.
So a pattern with `count: 1` needs the SAME tool sequence repeated in a SECOND session before it
can be compiled, and rows with `compiled = 1` will never be selected again.
Repeat an identical short prompt, e.g.:
```powershell
& dsh --profile headless "请用 pwsh 工具执行：Start-Sleep -Seconds 45; Get-ChildItem D:\Codex\dsh-deepjit-skills -Name | Select-Object -First 3。等命令返回后只回复：完成。" 2>&1 | Out-String
```
`elapsed=5x s` plus a final `完成。` means the session ran and recorded its trace
(`系统找不到指定的路径` / mojibake lines are harmless noise).

## Step 6 - check for new artifacts and log output
Capture log length BEFORE a run and read only the appended bytes:
```powershell
$before=(Get-Item "$env:USERPROFILE\.dsh\deepjit\deepjit.log").Length
# ... run the session, then Start-Sleep -Seconds 5..8 ...
$fs=[System.IO.File]::Open("$env:USERPROFILE\.dsh\deepjit\deepjit.log",'Open','Read','ReadWrite')
$fs.Seek($before,'Begin')|Out-Null; $sr=New-Object IO.StreamReader($fs); $new=$sr.ReadToEnd(); $sr.Close(); $fs.Close()
if($new.Trim()){ ($new -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 16) -join "`n" } else { "(no new log lines)" }
"arts: " + ((Get-ChildItem "$env:USERPROFILE\.dsh\deepjit\skills","$env:USERPROFILE\.dsh\deepjit\flows" -EA 0 | Select-Object -ExpandProperty Name) -join '|')
```
Snapshot `skills`/`flows` names before and after and diff them.

## Gotchas learned
- `(no new log lines)` is NOT proof of failure - logging is best-effort (`// logging is best-effort` in
  `dist/index.js`); trust the DB (`patterns.compiled`, `artifacts` rows) and the skills/flows directories.
- Verify wiring by grep, not guesswork: `Select-String -Path "$dj\*.js" -Pattern "getHotPatterns"` found it in
  `status-routes.js:49`, `store.js:225`, `summarizer.js:73`.
- `summarizer.js:73` is the compile path; `index.js` shows `minRepeat`, `minPatternValue`,
  `compileCandidates`, `llmProvider`, `llmModel` are all passed through to `Summarizer`.
- `dryRun` publishes artifacts as `disabled` - enable via `deepjit_status` if artifacts appear inactive.
- Re-running the read-only DB query script is cheap; do it after every session to see whether
  `sessions_seen` / `compiled` actually moved before assuming the thresholds are wrong.