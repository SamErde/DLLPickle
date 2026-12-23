# How to Contribute

Contributions to DLLPickle are welcome. This guide explains the local workflow,
quality checks, and pull request expectations used in this repository.

## Getting Started

1. Create or find an issue describing the bug or enhancement.
1. Fork the repository.
1. Create a feature branch from `main`:

```powershell
git checkout -b feature/my-change main
```

Avoid working directly on `main`.

## Local Development Workflow

### Prerequisites

- Use a [declared PowerShell and CLR pair](../docs/generated/Support-Matrix.md), for example PowerShell 7.6 on .NET 10.
- Install the exact [SDK](../global.json) and [build modules](../build/build-tool-versions.json) on your path and `PSModulePath` respectively.

### Common Tasks

Run the pinned wrapper from the repository root. Clean resets generated outputs. Use a disposable checkout for builds that regenerate help under `docs/`.

- `ValidateRequirements`: verify local environment requirements.
- `TestLocal`: fast validation loop (`Clean`, `ImportModuleManifest`, `Analyze`, `Test`).
- `Test`: run full unit test pass with coverage output.
- `.` (default on invocation without `-Task`): full validation and packaging. The individual `Build` task assumes prior setup and skips the full checks.
- `BuildNoIntegration`: full build without integration tests.
- `BuildCrossPlatform`: full build without help generation or integration tests.

Example local loop:

```powershell
pwsh -NoProfile -NonInteractive -File ./tools/Invoke-DLLPickleBuild.ps1 -Task TestLocal
```

### Code Quality Gates

The build enforces:

- PSScriptAnalyzer checks for source and tests.
- OTBS formatting checks.
- Pester tests.
- Coverage threshold (currently 30%).

The `Test` and `IntegrationTest` tasks run pinned Pester in separate processes.
Each task requires its test directory, at least one discovered case per test
file, and at least one passing case in the suite. Discovery errors, failed
blocks or cases, inconclusive results and unexpected skips fail the build.
`IntegrationTest` excludes `LiveRepro` by default. The metadata-only fallback
probe can skip when its child process provides `MetadataLoadContext`. The Linux ACL
fixture can skip when its test filesystem does not support POSIX ACLs.

Check the process exit code and the matching summary and NUnit XML under
`artifacts/testOutput/`. The summary records the run ID, XML hash and failure
counts. NUnit alone can omit failed discovery. Save the reports before
running another task that calls `Clean`.

Before opening a PR, follow the Windows build in a clean checkout.

```powershell
pwsh -NoProfile -NonInteractive -File ./tools/Invoke-DLLPickleBuild.ps1
```

On Linux or macOS, use the cross-platform task. It skips help and integration tests.

```powershell
pwsh -NoProfile -NonInteractive -File ./tools/Invoke-DLLPickleBuild.ps1 -Task BuildCrossPlatform
```

## Documentation Contributions

Documentation updates are encouraged, especially when behavior or command surfaces change. Keep command reference pages in `docs/DLLPickle` aligned with the module manifest exports.

## Submitting Changes

1. Push your feature branch to your fork.
1. Open a pull request targeting `main`.
1. Include a concise description, test evidence, and any relevant docs updates.
1. Address review feedback and keep CI green.

## Additional Resources

- [Project README](../README.md)
- [Dependency policy](../docs/DEPENDENCIES.md)
- [Security policy](../SECURITY.md)
