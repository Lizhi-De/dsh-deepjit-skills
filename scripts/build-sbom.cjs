#!/usr/bin/env node
'use strict';
// Build a small deterministic CycloneDX 1.5 inventory for a release directory.
// usage: node scripts/build-sbom.cjs <out.json> [package.json of installed app optional]
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const root = path.resolve(__dirname, '..');
const out = path.resolve(process.argv[2] || path.join(root, 'dist', 'sbom.cdx.json'));
const pkg = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8'));
const registry = fs.existsSync(path.join(root, 'registry.json')) ? JSON.parse(fs.readFileSync(path.join(root, 'registry.json'), 'utf8')) : { artifacts: [] };
const cryptoObj = { type: 'application', 'bom-ref': `${pkg.name}@${pkg.version}`, name: pkg.name, version: pkg.version, licenses: pkg.license ? [{ license: { id: pkg.license } }] : [] };
const comps = [];
for (const a of registry.artifacts) {
  const file = path.join(root, a.path);
  if (!fs.existsSync(file)) throw new Error(`missing artifact ${a.path}`);
  const hash = crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
  if (hash !== a.sha256) throw new Error(`hash mismatch at build time: ${a.path}`);
  comps.push({ type: 'file', 'bom-ref': `${a.type}:${a.name}@${pkg.version}`, name: a.name, version: pkg.version, hashes: [{ alg: 'SHA-256', content: hash }], properties: [{ name: 'path', value: a.path }, { name: 'kind', value: a.type }] });
}
for (const f of ['package.json', 'CHANGELOG.md', 'LICENSE', 'scripts/build-registry.cjs', 'scripts/validate-artifacts.cjs']) {
  if (!fs.existsSync(path.join(root, f))) continue;
  const hash = crypto.createHash('sha256').update(fs.readFileSync(path.join(root, f))).digest('hex');
  comps.push({ type: 'file', 'bom-ref': f, name: path.basename(f), hashes: [{ alg: 'SHA-256', content: hash }], properties: [{ name: 'path', value: f }] });
}
const bom = { bomFormat: 'CycloneDX', specVersion: '1.5', version: 1, metadata: { component: cryptoObj, tools: [{ vendor: 'Lizhi-De', name: 'build-sbom.cjs' }] }, components: comps };
fs.mkdirSync(path.dirname(out), { recursive: true });
fs.writeFileSync(out, JSON.stringify(bom, null, 2) + '\n', 'utf8');
console.log(`sbom written: ${out} (${comps.length} components)`);
