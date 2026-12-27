#!/usr/bin/env node
'use strict';
// Deterministic registry for installable DeepJIT artifacts. No third-party deps.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const root = path.resolve(__dirname, '..');
const sha256 = (buf) => crypto.createHash('sha256').update(buf).digest('hex');

function build() {
  const pkg = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8'));
  if (!/^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/.test(pkg.version || '')) throw new Error('package.json: invalid semver version');
  const artifacts = [];
  const skillsRoot = path.join(root, 'skills');
  for (const name of fs.readdirSync(skillsRoot, { withFileTypes: true }).filter(d => d.isDirectory()).map(d => d.name).sort()) {
    const rel = `skills/${name}/SKILL.md`;
    const abs = path.join(root, rel);
    if (!fs.existsSync(abs)) continue;
    const buf = fs.readFileSync(abs);
    artifacts.push({ type: 'skill', name, path: rel, bytes: buf.length, sha256: sha256(buf) });
  }
  const flowsRoot = path.join(root, 'flows');
  if (fs.existsSync(flowsRoot)) {
    for (const name of fs.readdirSync(flowsRoot, { withFileTypes: true }).filter(d => d.isFile() && d.name.endsWith('.json')).map(d => d.name).sort()) {
      const rel = `flows/${name}`;
      const buf = fs.readFileSync(path.join(root, rel));
      let meta;
      try { meta = JSON.parse(buf.toString('utf8')); } catch (_) { throw new Error(`${rel}: invalid JSON`); }
      artifacts.push({ type: 'flow', name: meta.name || name.replace(/\.json$/, ''), path: rel, bytes: buf.length, sha256: sha256(buf) });
    }
  }
  artifacts.sort((a, b) => (a.type + '\0' + a.name).localeCompare(b.type + '\0' + b.name));
  return { schemaVersion: 1, packageVersion: pkg.version, artifacts };
}

function render() { return JSON.stringify(build(), null, 2) + '\n'; }

if (require.main === module) {
  const arg = process.argv[2] || '--check';
  const out = path.join(root, 'registry.json');
  const text = render();
  if (arg === '--write') {
    fs.writeFileSync(out, text, 'utf8');
    console.log(`registry written: ${build().artifacts.length} artifacts`);
  } else if (arg === '--check') {
    if (!fs.existsSync(out)) { console.error('registry.json missing; run node scripts/build-registry.cjs --write'); process.exit(1); }
    const cur = fs.readFileSync(out, 'utf8').replace(/\r\n/g, '\n');
    if (cur !== text) { console.error('registry.json is stale or differs from files; run node scripts/build-registry.cjs --write'); process.exit(1); }
    console.log(`registry ok: ${build().artifacts.length} artifacts, package ${JSON.parse(text).packageVersion}`);
  } else { console.error('usage: build-registry.cjs [--write|--check]'); process.exit(2); }
}
module.exports = { build, render, sha256 };
