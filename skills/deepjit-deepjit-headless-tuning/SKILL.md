---
name: deepjit-deepjit-headless-tuning
description: Tune DeepJIT mining/compile thresholds in a dsh headless profile, then verify the settings are actually loaded and that new flow-seq patterns get compiled into artifacts.
whenToUse: Use when flow-seq patterns (e.g. pwsh>apply_patch) accumulate in deepjit.db but no new flow artifacts appear in ~/.dsh/deepjit/flows, or when the timing/count gates (summarizeIntervalMs, minIntervalMs, minRepeat, minPatternValue) must be lowered for a test run.
---
# DeepJIT headless threshold tuning

## Layout facts
- Config to patch: `%USERPROFILE%\.dsh\profiles\headless\cordis.patch.yml`
- DeepJIT dist (read-only reference): `%USERPROFILE%\.dsh\profiles\headless\node_modules\@fly3366\deepjit\dist`
- Runtime data: `%USERPROFILE%\.dsh\deepjit\` with `deepjit.db`, `deepjit.log`, `skills\`, `flows\`

## Step 1 - inspect current state with pwsh (before changing anything)
1. Confirm the patch file values and what the profile actually loads:
   `dsh --profile headless --dump-config | Select-String -Pattern "summarizeIntervalMs|minIntervalMs|minRepeat|minPatternValue|compileCandidates|dryRun|llmProvider|llmModel"`
2. Query the DB with `node:sqlite` (write a temp `.cjs` to `D:\Codex\tmp\`, run it with the node.exe from the WinGet NodeJS.LTS package):
   - `select kind,count(*) c from patterns group by kind` (expect `flow-seq` and `intent`)
   - `select id,kind,key,count,sessions_seen,compiled,last_seen_ms from patterns where kind='flow-seq' order by last_seen_ms desc limit 6`
   - `select max(last_seen_ms) m from patterns` and `select count(*) c from traces` to confirm the miner is still receiving traces.
3. Skim the dist for the gates that matter: `config.js` (schema defaults, e.g. `dryRun: Schema.boolean().default(false)`), `index.js` (Summarizer options, dry-run disables published artifacts), `store.js` `getHotPatterns(kind, minCount, minSessions, limit)` which filters `count >= ? AND sessions_seen >= ? AND compiled = 0`.

## Step 2 - patch the thresholds with apply_patch
The known blocking gates are: long `summarizeIntervalMs` / `minIntervalMs`, high `minRepeat`, and `minPatternValue`. For a fast test run patch:
```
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
```
Keep `dryRun` false unless you explicitly want published artifacts to be immediately disabled.

## Step 3 - confirm the patched values load
Re-run `dsh --profile headless --dump-config` and check that every patched key appears with the new value. Do not assume the patch file is applied - verify via the dump.

## Step 4 - stop interfering watchers, then run an end-to-end probe
1. Record `Get-Item $env:USERPROFILE\.dsh\deepjit\deepjit.log` length and list `skills\`/`flows\` names so you can diff them.
2. Stop the scheduled task `DeepJIT-Sync-Watch` in a try/catch, and kill any `powershell.exe` whose CommandLine matches `sync\.ps1` and `-Watch`.
3. Drive one probe session: `dsh --profile headless "...pwsh tool: Start-Sleep -Seconds 45; <a cheap listing command>... reply 完成"`, measure elapsed seconds.
4. Sleep a few seconds, then read deepjit.log from the saved byte offset using a FileStream seek (do not re-read the whole file) and print the last lines; print the skills/flows listing again.

## Step 5 - interpret
- `(no new log lines)` with unchanged artifacts means the summarizer never fired: re-check `--dump-config`, `getHotPatterns` gates (`count`, `sessions_seen`, `compiled = 0`), and whether the profile actually loaded the patched bundle.
- New artifact names in `flows\` mean the gate is open; restore the production values in `cordis.patch.yml` with another `apply_patch` afterwards.
- Garbled console output from the probe is a code-page issue, not a DeepJIT failure - rely on the returned text and the log/DB diff.