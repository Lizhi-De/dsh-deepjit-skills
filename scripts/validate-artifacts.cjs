#!/usr/bin/env node
'use strict';
// Supply-chain guard for everything under skills/ and flows/. Node >= 18, no deps.
const fs = require('node:fs');
const path = require('node:path');
const { build, render } = require('./build-registry.cjs');
const root = path.resolve(__dirname, '..');
const errors = [];
const NAME = /^[a-z0-9][a-z0-9-]{1,63}$/;
const MAX_SKILL = 262144;
const MAX_FLOW = 1048576;
const SECRETS = [
  ['github-classic-token', /gh[pousr]_[A-Za-z0-9]{20,}/],
  ['github-fine-grained-pat', /github_pat_[A-Za-z0-9_]{20,}/],
  ['api-secret-key', /sk-(?:ws-)?[A-Za-z0-9._-]{20,}/],
  ['private-key', /-----BEGIN [A-Z ]*PRIVATE KEY-----/],
  ['bearer-token', /Authorization\s*:\s*Bearer\s+[A-Za-z0-9._-]{12,}/i],
];
function scanText(rel, text) {
  if (text.includes('\0')) errors.push(`${rel}: NUL byte / binary content rejected`);
  for (const [label, re] of SECRETS) if (re.test(text)) errors.push(`${rel}: possible secret (${label})`);
}
function checkPkg() {
  let pkg;
  try { pkg = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8')); } catch (e) { errors.push(`package.json: ${e.message}`); return; }
  if (!/^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/.test(pkg.version || '')) errors.push('package.json: invalid semver');
  if (pkg.name !== '@lizhi-de/dsh-deepjit-skills') errors.push('package.json: unexpected package name');
}
function checkSkills() {
  const base = path.join(root, 'skills');
  for (const ent of fs.readdirSync(base, { withFileTypes: true }).sort((a,b)=>a.name.localeCompare(b.name))) {
    if (ent.isSymbolicLink()) { errors.push(`skills/${ent.name}: symlink rejected`); continue; }
    if (!ent.isDirectory()) { if (ent.name !== '.gitkeep') errors.push(`skills/${ent.name}: unexpected top-level file`); continue; }
    if (!NAME.test(ent.name)) errors.push(`skills/${ent.name}: invalid name`);
    const dir = path.join(base, ent.name);
    const kids = fs.readdirSync(dir, { withFileTypes: true }).sort((a,b)=>a.name.localeCompare(b.name));
    if (kids.length !== 1 || kids[0].name !== 'SKILL.md' || !kids[0].isFile()) { errors.push(`skills/${ent.name}: exactly one regular file SKILL.md allowed`); continue; }
    const abs = path.join(dir, 'SKILL.md');
    if (fs.lstatSync(abs).isSymbolicLink()) { errors.push(`skills/${ent.name}/SKILL.md: symlink rejected`); continue; }
    const buf = fs.readFileSync(abs);
    if (buf.length < 20 || buf.length > MAX_SKILL) errors.push(`skills/${ent.name}/SKILL.md: size out of range`);
    const text = buf.toString('utf8');
    if (text.trim().length < 20) errors.push(`skills/${ent.name}/SKILL.md: empty content`);
    scanText(`skills/${ent.name}/SKILL.md`, text);
  }
}
function checkFlows() {
  const base = path.join(root, 'flows');
  if (!fs.existsSync(base)) return;
  for (const ent of fs.readdirSync(base, { withFileTypes: true }).sort((a,b)=>a.name.localeCompare(b.name))) {
    if (ent.name === '.gitkeep') continue;
    if (ent.isSymbolicLink() || !ent.isFile() || !/^[a-z0-9][a-z0-9-]{1,79}\.json$/.test(ent.name)) { errors.push(`flows/${ent.name}: only lowercase *.json regular files allowed`); continue; }
    const abs = path.join(base, ent.name);
    const buf = fs.readFileSync(abs);
    if (buf.length < 20 || buf.length > MAX_FLOW) errors.push(`flows/${ent.name}: size out of range`);
    const text = buf.toString('utf8');
    scanText(`flows/${ent.name}`, text);
    let meta;
    try { meta = JSON.parse(text); } catch (e) { errors.push(`flows/${ent.name}: invalid JSON (${e.message})`); continue; }
    if (!meta || typeof meta.name !== 'string' || !NAME.test(meta.name)) errors.push(`flows/${ent.name}: missing/invalid name`);
    if (!Array.isArray(meta.steps) || meta.steps.length === 0) errors.push(`flows/${ent.name}: steps must be a non-empty array`);
    if (meta.name && `${meta.name}.json` !== ent.name) errors.push(`flows/${ent.name}: file name must equal flow name + .json`);
  }
}
try { build(); } catch (e) { errors.push(`registry build failed: ${e.message}`); }
checkPkg(); checkSkills(); checkFlows();
const reg = path.join(root, 'registry.json');
try { if (!fs.existsSync(reg) || fs.readFileSync(reg, 'utf8').replace(/\r\n/g, '\n') !== render()) errors.push('registry.json missing or stale; run node scripts/build-registry.cjs --write'); } catch (e) { errors.push(`registry check failed: ${e.message}`); }
if (!fs.existsSync(path.join(root, 'CHANGELOG.md'))) errors.push('CHANGELOG.md missing');
if (!fs.existsSync(path.join(root, 'LICENSE'))) errors.push('LICENSE missing');
if (errors.length) { for (const e of errors) console.error('ERROR: ' + e); process.exit(1); }
const r = build();
console.log(`validate ok: ${r.artifacts.length} artifacts, package ${r.packageVersion}`);
for (const a of r.artifacts) console.log(`  ${a.type.padEnd(5)} ${a.name} ${a.sha256.slice(0, 12)} ${a.bytes}B`);
