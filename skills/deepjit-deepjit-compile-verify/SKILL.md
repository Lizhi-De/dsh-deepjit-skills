---
name: deepjit-deepjit-compile-verify
description: Procedure for verifying that DeepJIT mines a pwsh>pwsh pattern and compiles/publishes a skill or flow artifact: stop the sync watcher, generate matching headless traces, read deepjit.log delta, and query deepjit.db for patterns/artifacts.
---
# DeepJIT Compile Verification Loop

## 1. Stop background interference first
Kill the scheduled task and any watchdog that could restart the watcher:

```powershell
try { Stop-ScheduledTask -TaskName "DeepJIT-Sync-Watch" -EA Stop } catch { "stop task: $_" }
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
  Where-Object { $_.CommandLine -match "sync\.ps1" -and $_.CommandLine -match "-Watch" } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -EA 0; "killed watcher $($_.ProcessId)" }
```

## 2. Confirm effective config
Run `dsh --profile headless --dump-config` and keep only the keys that gate compilation:
`summarizeIntervalMs`, `minIntervalMs`, `minRepeat`, `minPatternValue`, `llmProvider`, `llmModel`.
Note that `compiled` only flips when the miner/summarizer fires with the configured `summarizeIntervalMs`; a low `minRepeat` (e.g. 1) surfaces candidates early.

## 3. Generate a matching headless session
Run a headless dsh session whose agent replies with a pwsh call, so a trace with the target sequence is recorded. Measure elapsed time and always sleep past `summarizeIntervalMs` before reading the log.

```powershell
$t0=Get-Date
$out = & dsh --profile headless "请用 pwsh 工具执行：Start-Sleep -Seconds 45; Get-ChildItem D:\Codex\dsh-deepjit-skills -Name | Select-Object -First 3。等命令返回后只回复：完成。" 2>&1 | Out-String
"elapsed=$([int]((Get-Date)-$t0).TotalSeconds)s"
Start-Sleep -Seconds 5
```

Capture `Get-Item ~\.dsh\deepjit\deepjit.log` length BEFORE the session, then seek to that offset afterwards to print only new lines (open with FileShare ReadWrite so the writer is not blocked).

## 4. Snapshot artifacts before/after
```powershell
$artsBefore=(Get-ChildItem "$env:USERPROFILE\.dsh\deepjit\skills","$env:USERPROFILE\.dsh\deepjit\flows" -EA 0 | Select-Object -ExpandProperty Name) -join '|'
```
Compare with the same listing taken after the summarizer tick to see whether a new skill/flow was published.

## 5. Query the pattern DB directly
The DB `%USERPROFILE%\.dsh\deepjit\deepjit.db` is SQLite; read it with Node's built-in `node:sqlite` (`DatabaseSync`, `{ readOnly: true }`) via a script written to `D:\Codex\tmp\*.cjs` and run with the WinGet Node LTS binary.

Useful checks:
- `select kind,count(*) c from patterns group by kind` — expect `flow-seq` and `intent`.
- `select id,kind,key,count,compiled,last_seen_ms from patterns where kind='flow-seq' order by last_seen_ms desc limit 6`
- `select max(last_seen_ms) m from patterns` — confirm mining is current versus `now`.
- `select count(*) c from traces` — confirm the session produced traces.
- `select name,llm_provider,llm_model,updated_ms from artifacts`
- `select id,last_seq,last_summarized_seq from sessions order by id desc limit 5`

## 6. Know the selection gate
`getHotPatterns(kind, minCount, minSessions, limit)` selects only:
`kind = ? AND count >= ? AND sessions_seen >= ? AND compiled = 0 ORDER BY count DESC, last_seen_ms DESC LIMIT ?`
So a `flow-seq` row with `compiled = 0` will never be compiled if `sessions_seen < minSessions` — you must run the pattern in a SECOND distinct session, not merely repeat it in the same one. Repeating within one session raises `count` but not `sessions_seen`.

## 7. Inspect the plugin source when behavior is unclear
Source lives at `%USERPROFILE%\.dsh\profiles\headless\node_modules\@fly3366\deepjit\dist`.
- `index.js` shows the summarizer wiring (`minRepeat`, `topK`, `minFlowSteps`, `minPatternValue`, `dryRun`), the `feedback.publish` callback, and that dry-run publishes artifacts as `disabled`.
- `store.js` holds `getHotPatterns`, `markPatternCompiled`, `insertArtifact`, `listArtifacts`.
- `grep`/`Select-String` for `getHotPatterns` across `*.js` to find `status-routes.js`, `summarizer.js`.

## 8. Interpretation checklist
- New DB rows appear but no log lines: the watcher/plugin was not the writer, or nothing was published; check artifacts table.
- `compiled=1` with no artifact: publication failed, or dry-run disabled it.
- No decision yet: `sessions_seen` still below threshold — run one more separate headless session.
- Garbled non-ASCII output like `系统找不到指定的路径` in results is harmless path-listing noise from the nested command.