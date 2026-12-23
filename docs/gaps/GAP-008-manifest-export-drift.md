---
id: GAP-008
title: Guard manifest export drift
status: resolved
severity: low
area: module-manifest
owner: maintainer
created: 2026-06-23
updated: 2026-12-22
related_issues:
  - "393"
related_prs:
  - https://github.com/SamErde/DLLPickle/pull/394
related_docs:
  - docs/Architecture.md
  - src/DLLPickle/DLLPickle.psd1
  - src/DLLPickle/Public
related_tests:
  - tests/Unit/PublicExports.Tests.ps1
  - tests/Unit/ExportedFunctions.Tests.ps1
  - tests/Unit/GapRegister.Tests.ps1
resolution_pr: https://github.com/SamErde/DLLPickle/pull/394
resolved_on: 2026-12-22
---

# GAP-008 — Guard manifest export drift

## Status

**Current status:** Resolved.

## Problem

The source manifest has an explicit `FunctionsToExport` list, while development/build behavior can also rely on public function discovery and merged module output. Without a guard, the manifest export list can drift from the public functions that should be exported.

## Why this matters

A public function can be added but not exported, or a removed/renamed function can remain in the manifest. Either case causes user-visible behavior to diverge from source layout and documentation.

## Current evidence

- `docs/Architecture.md` identifies `src/DLLPickle/` as the module source and `src/DLLPickle/DLLPickle.psd1` as part of the platform-support contract.
- The source tree uses a `Public` folder convention, while the manifest export list remains an explicit contract.

## Desired end state

The repository has a test that keeps `FunctionsToExport` aligned with the intended public function set, or it documents an intentional exception model.

## Acceptance criteria

- [x] Decide whether `FunctionsToExport` should exactly match `src/DLLPickle/Public/*.ps1` function names.
- [x] Add a Pester test that compares the manifest export list to the intended public function list, or document any explicit exceptions.
- [x] Update docs if public export behavior is part of the supported contract.
- [x] Ensure the test runs in the regular unit/analyzer path.
- [x] Update `docs/gaps/README.md` and this file when resolved or superseded.

## Implementation notes for Codex

1. Read the source manifest and public function folder before editing.
2. Preserve intentional export decisions if any function is deliberately private despite location.
3. Prefer a deterministic Pester test over generated manifest mutation.
4. Keep the test compatible with PowerShell 7.4+ repository tooling.
5. Do not mark this gap `resolved` unless export drift is guarded or intentionally documented.

## Resolution notes

In [PR #394](https://github.com/SamErde/DLLPickle/pull/394), two fixed cases in `tests/Unit/PublicExports.Tests.ps1` guard the checkout contract documented in [Architecture §6](../Architecture.md#6-invariants-and-the-gate-that-enforces-each). The first checks each public script recursively for one matching top-level function and compares the names with `FunctionsToExport`. The second verifies the imported checkout path and its exported function names. Both run in the regular unit suite alongside the existing manifest-driven export and help checks. The guard covers the development checkout only.
