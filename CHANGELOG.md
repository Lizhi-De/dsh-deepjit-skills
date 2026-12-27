# Changelog

All notable changes to `dsh-deepjit-skills` are documented here.
Format follows Keep a Changelog; versions follow semver.

## [Unreleased]

## [0.2.0] - 2026-12-27

### Added
- Deterministic `registry.json` (name, path, bytes, SHA-256) generated from tracked artifacts.
- Validation script: artifact allowlist, size/type checks, secret-pattern scan, flow JSON schema, registry freshness.
- Release workflow: tag-triggered bundle, SHA-256 checksums, CycloneDX SBOM and GitHub build provenance attestation.
- Manual sync guard rails: generated-artifact allowlist, pre-push secret scan, isolated worktree, branch + Pull Request instead of pushing `main`.

### Changed
- Package metadata: version 0.2.0, license MIT, repository/homepage links.
- Validation workflow is read-only, action pinned by commit SHA; removed the `git push ... || true` registry commit.

## [0.1.0] - 2026-12-27

### Added
- Initial audited baseline: DeepJIT generated skill/flow artifacts plus hand-authored `github-first` skill.
