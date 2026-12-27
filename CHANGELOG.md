# Changelog

All notable changes to `dsh-deepjit-skills` are documented here.
Format follows Keep a Changelog; versions follow semver.

## [0.2.2] - 2026-12-27

### Fixed
- API outbox now builds its validation snapshot directly from immutable files at the same remote `main` SHA (package metadata, validator scripts and hand-authored skill) instead of reading the mutable local checkout. This removes git-network dependence from the runtime path and prevents local release edits from leaking into an autosync PR.
- API outbox now uses REST instead of GraphQL to check open PRs; idempotent GET calls retry transient TLS/timeouts with bounded backoff. Non-idempotent writes are never blindly retried.

## [0.2.1] - 2026-12-27

### Added
- `sync-api.ps1`: GitHub REST API outbox mode for unreliable/blocked `github.com:443` git transport. It stages generated artifacts in an isolated directory, regenerates and validates the registry locally, creates blobs/tree/commit via `gh api`, opens only an `autosync/*` Pull Request, skips while one is open, and deletes a just-created remote branch if PR creation fails.
- `scripts/inbound-deploy.ps1`: verify/stage a GitHub Release by default (download, provenance attestation for tarball and SBOM, SHA256SUMS, safe tar extraction, artifact validator). `-Apply -Destination` backs up an existing destination before switching; it never restarts DSH.

### Fixed
- Git outbox cleanup no longer treats `git worktree remove --quiet` as fatal, and `gh` receives Git for Windows on `PATH` under Task Scheduler.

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
