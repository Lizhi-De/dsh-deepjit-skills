---
name: deepjit-deepjit-config-tune-verify
description: Procedure for tuning DeepJIT mining thresholds in cordis.patch.yml, restarting the sync watcher, and verifying via headless sessions, deepjit.log deltas, and read-only SQLite inspection.
---
# Tune DeepJIT config and verify pattern compilation

Use when you need to force DeepJIT to mine/compile an artifact quickly (e.g. reproduce `flow-seq` compilation) and confirm the headless profile actually loaded the new values.

## Observed tool sequence
`apply_patch` (edit config) > `pwsh` (stop watcher + run headless probe + read log) > `pwsh` (dump effective config + query deepjit.db)

## 1. Patch the profile config
File: `C:\Users\<user>\.dsh\profiles\headless\cordis.patch.yml`

Use `apply_patch` with `*** Update File:` and loosen the thresholds, for example:

```
*** Begin Patch
*** Update File: C:\Users\ZhuanZ1\.dsh\profiles\headless\cordis.patch.yml
@@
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
*** End Patch
```

Keys that matter: `summarizeIntervalMs`, `minIntervalMs`, `minRepeat`, `compileCandidates`, `minPatternValue`, `llmProvider`, `llmModel`.

## 2. Stop the watcher before testing
A running sync watcher will keep the old config and pollute timings. In `pwsh`:

```powershell
try { Stop-ScheduledTask -TaskName "DeepJIT-Sync-Watch" -EA Stop } catch { "stop task: $_" }
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
  Where-Object { $_.CommandLine -match "sync\.ps1" -and $_.CommandLine -match "-Watch" } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -EA 0; "killed watcher $($_.ProcessId)" }
```

## 3. Run a probe session and diff deepjit.log
Record the log length before, run a headless session whose only job is one cheap `pwsh` tool call, wait past `summarizeIntervalMs`, then read only the new bytes.

```powershell
$before=(Get-Item "$env:USERPROFILE\.dsh\deepjit\deepjit.log").Length
$t0=Get-Date
$out = & dsh --profile headless "请用 pwsh 工具执行：Start-Sleep -Seconds 45; Get-ChildItem D:\Codex\dsh-deepjit-skills -Name | Select-Object -First 3。等命令返回后只回复：完成。" 2>&1 | Out-String
"elapsed=$([int]((Get-Date)-$t0).TotalSeconds)s"
Start-Sleep -Seconds 8      # let the summarizer flush
# seek to $before and print only new lines
```

Notes:
- `summarizeIntervalMs: 5000` still needs a few seconds of slack; 5-8s after the session is usually enough.
- Sessions take ~50s with `Start-Sleep -Seconds 45`; set `timeoutMs` generously (e.g. 240000).
- Garbled Chinese output (`ϵͳҲָ·`) is just console codepage noise, not a failure.
- `(no new log lines)` combined with unchanged artifact dirs means summarization did not fire yet (often `sessions_seen` still below `minSessions` or too few repeats), not necessarily a broken config.
- To bump `sessions_seen`, run the same probe session a second time.

## 4. Verify effective config and inspect the DB
The packaged dist lives at `%USERPROFILE%\.dsh\profiles\headless\node_modules\@fly3366\deepjit\dist`. Confirm the running config:

```powershell
$dc = & dsh --profile headless --dump-config 2>&1 | Out-String
(($dc -split "`r?`n") | Select-String -Pattern "summarizeIntervalMs|minIntervalMs|minRepeat|minPatternValue|llmProvider|llmModel" | ForEach-Object { $_.Line.Trim() }) -join " ; "
```

Then query `C:/Users/<user>/.dsh/deepjit/deepjit.db` read-only through Node (use the full `node.exe` path from the WinGet NodeJS LTS package; `node:sqlite` is built in). Save the script to `D:\Codex\tmp\dbq2.cjs` and run it:

```js
const { DatabaseSync } = require('node:sqlite');
const db = new DatabaseSync('C:/Users/ZhuanZ1/.dsh/deepjit/deepjit.db', { readOnly: true });
console.log('kinds', JSON.stringify(db.prepare("select kind,count(*) c from patterns group by kind").all()));
console.log(JSON.stringify(db.prepare("select id,kind,key,count,compiled,last_seen_ms from patterns where kind='flow-seq' order by last_seen_ms desc limit 6").all()));
const maxSeen = db.prepare("select max(last_seen_ms) m from patterns").get();
console.log('maxSeen', new Date(maxSeen.m).toISOString(), 'now', new Date().toISOString());
console.log('traces', db.prepare("select count(*) c from traces").get().c);
console.log(JSON.stringify(db.prepare('select name,llm_provider,llm_model,updated_ms from artifacts').all()));
```

## 5. Reality checks when nothing compiles
- `getHotPatterns` (store.js) filters `compiled = 0 AND count >= minCount AND sessions_seen >= minSessions` — a pattern with `count: 1` and one session will not be picked.
- Compilation is triggered by the summarizer timer, so the interval change only helps if the plugin is actually reloaded (kill the watcher, start a fresh `dsh --profile headless` run).
- `compiled: 1` on a row plus a matching file in `.dsh\deepjit\skills` / `.dsh\deepjit\flows` is the only proof an artifact was produced.
- Remember to restore the production thresholds (e.g. `summarizeIntervalMs: 3600000`, `minIntervalMs: 1800000`, `minRepeat: 5`) and remove `minPatternValue: 0` when done, then restart the watcher via its scheduled task.