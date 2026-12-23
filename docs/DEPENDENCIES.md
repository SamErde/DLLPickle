# External Dependencies

This document tracks the external NuGet packages used by DLLPickle and their
update policies.

## Runtime Baseline

Gallery 2.4.0 uses only `bin/net8.0`. Import requires Core 7.4 or later and exposes the commands. Run `Import-DPLibrary` to preload.

Unreleased `main` builds three physically isolated bundles for the exact profiles in the
[generated support matrix](generated/Support-Matrix.md): PowerShell 7.4 / .NET 8
(`net8.0`), PowerShell 7.5 / .NET 9 (`net9.0`), and PowerShell 7.6 / .NET 10
(`net10.0`). The loader checks both the PowerShell minor and CLR major and fails
closed on an undeclared or mismatched profile. Legacy Windows PowerShell 5.1 and
.NET Framework dependency paths are not supported by the automated preloader.

Use `Find-DLLInPSModulePath -Path` from Core for Windows PowerShell roots outside `PSModulePath`. Known roots classify scope. Candidate helpers search `PSModulePath`, [Find-DPPackageFileEntry](DLLPickle/Find-DPPackageFileEntry.md) (unreleased) and the deprecated `Get-ModulesWithDependency` require PSResourceGet for installed file lists, and [Find-DPModuleConflict](DLLPickle/Find-DPModuleConflict.md) (unreleased) checks loaded names. Gallery 2.4.0 uses `Test-DPLibraryConflict`. See [Troubleshooting](Troubleshooting.md).

## Purpose

DLLPickle deliberately maintains current Microsoft authentication and identity
libraries to resolve DLL version conflicts in mixed-module PowerShell sessions.
This is a core feature, not a bug: we want the newest compatible versions
loaded first.

For usage guidance, see [README.md](https://github.com/SamErde/DLLPickle/blob/main/README.md) and [docs/index.md](index.md).

## Dependency Management Strategy

Every tracked-dependency release is first checked for **target-framework
alignment**: it must restore under `--locked-mode`, build and pass tests for all
three TFMs, and have NuGet select a managed asset for every preload package in
each restored `project.assets.json` target graph. `tools/Test-DLLPickleTfmAlignment.ps1`
records those selected assets rather than approximating compatibility from folder
names. See [Architecture](Architecture.md) §8 for the release gates and recovery procedure.

| Update | Review path |
| --- | --- |
| Patch or minor | NuGet auto-approval is suspended during the release hold. Review PRs manually and prevent auto-merge. Verify alignment, file scope, size and conflict evidence. |
| Major | Manually mark the PR as a draft while automation is suspended. Review TFM, asset, assembly, size and conflict deltas. |
| Upstream PowerShell module drift | Candidate PR or issue after scheduled inventory and comparison. |

Require real-environment authenticated sign-off before merging bundle changes. Keep Dependabot PR creation and CI running. Verify the [release hold](Architecture.md#81-release-sequence) before merging.

## Versioning

**All versions are on hold.** Keep the legacy publisher disabled. This revision stops both eligible merges and manual dispatches before checkout. Do not dispatch or rerun it. Each exact RC and stable release requires separate human authorization before public tagging, GitHub Release creation or Gallery publication.

In older runs, tagging can precede the build and the GitHub Release can precede Gallery publication. On failure stop promotion and follow [Architecture §8.3](Architecture.md#83-manual-dispatch-and-recovery) for independent verification and fresh authorization. Cleanup is selective and cannot reverse a Gallery upload.

## Upstream Compatibility Automation

Dependabot tracks NuGet package releases, but DLLPickle also tracks the DLLs
bundled by upstream PowerShell modules. The scheduled **Upstream Compatibility**
workflow uses `build/dependency-policy.json` and tools under `tools/` to
inventory the newest compatible PSGallery release independently in each exact
PowerShell profile. It records the umbrella and constituent module, selected
asset path, hash, ALC, OS, architecture, import order, and deterministic probe.
The generated status is [Compatibility Evidence](generated/Compatibility-Evidence.md).

Monitored modules:

- `Microsoft.Graph.Authentication`
- `ExchangeOnlineManagement`
- `Az.Storage`
- `Az.Accounts`
- `MicrosoftTeams`
- `Az.Resources`

`Az.Resources` is monitored explicitly because it is the observed collision
source for the #193 `Microsoft.Extensions.*` transitive-assembly conflict.

The workflow is fail-closed: it only opens a candidate PR after inventory,
candidate generation, restore, build, and issue reproduction tests pass.

## NuGet Package Dependencies

The preload package strategy in `DLLPickle.csproj` is **major-locked floating** (`N.*`); the
lock file pins the concrete resolved version for all three TFMs. Common versions
are preserved across TFMs unless profile evidence requires a reviewed conditional
pin.

| Package | Version Strategy | Notes |
| ------- | ---------------- | ----- |
| `Microsoft.Identity.Client` | `4.*` (major-locked float) | Aligns base profile MSAL line |
| `Microsoft.Identity.Client.Broker` | `4.*` (major-locked float) | Kept aligned with MSAL |
| `Microsoft.Identity.Client.Extensions.Msal` | `4.*` (major-locked float) | Kept aligned with MSAL cache helper line |
| `Microsoft.Identity.Client.NativeInterop` | `0.*` (major-locked float) | Includes native runtime files; tracks the broker requirement |
| `Microsoft.IdentityModel.Abstractions` | `8.*` | Identity model support |
| `Microsoft.IdentityModel.Logging` | `8.*` | Identity diagnostics/logging |
| `Microsoft.IdentityModel.JsonWebTokens` | `8.*` | JWT handling |
| `Microsoft.IdentityModel.Tokens` | `8.*` | Token validation/processing |
| `System.IdentityModel.Tokens.Jwt` | `8.*` | JWT handlers |

The universal bundle also requires `System.Security.Cryptography.ProtectedData` (minimum `4.7.0`, currently locked to `4.7.0`) for non-Windows hosts. Windows filters the bundled copy. The two Extensions abstractions and `System.Diagnostics.DiagnosticSource` have `10.*` references with runtime assets excluded. See [Architecture §3](Architecture.md#3-the-preload-decision-model).

### Upstream package documentation

The libraries DLLPickle tracks for preloading are maintained and documented by
their own code owners:

- [Microsoft.Identity.Client](https://www.nuget.org/packages/Microsoft.Identity.Client)
- [Microsoft.IdentityModel.Abstractions](https://www.nuget.org/packages/Microsoft.IdentityModel.Abstractions)
- [Microsoft.IdentityModel.JsonWebTokens](https://www.nuget.org/packages/Microsoft.IdentityModel.JsonWebTokens)
- [Microsoft.IdentityModel.Logging](https://www.nuget.org/packages/Microsoft.IdentityModel.Logging)
- [Microsoft.IdentityModel.Tokens](https://www.nuget.org/packages/Microsoft.IdentityModel.Tokens)
- [System.IdentityModel.Tokens.Jwt](https://www.nuget.org/packages/System.IdentityModel.Tokens.Jwt)

## Version Pinning Rationale

- The MSAL managed family (`Microsoft.Identity.Client` and friends) and the
  IdentityModel family use **major-locked floating** references (`4.*`, `0.*`,
  `8.*`) in `DLLPickle.csproj`: Dependabot can move the minor/patch within the
  major, but a major jump is a deliberate, reviewed change.
  `packages.lock.json` pins the **concrete resolved version**, so every build and
  restore (`--locked-mode`) is reproducible. This matters because mixed-module
  sessions can fail when one module binds to a lower, incompatible assembly.
- Candidate pin updates are generated from upstream module inventories and still
  require full validation before publication.
- `Azure.Core` is intentionally **not** preloaded on any supported ALC-capable
  profile. Az.Accounts 5.x isolates its Azure SDK stack in a private
  `AssemblyLoadContext`; preloading `Azure.Core` into the default load context
  splits the identity of `Azure.Core.TokenRequestContext` across load contexts
  and breaks `Connect-AzAccount` with a `MissingMethodException` on
  `InteractiveBrowserCredential.AuthenticateAsync`. Graph, Exchange, and Teams
  resolve a compatible `Azure.Core` themselves, so the preload is
  unnecessary. `Azure.Core` remains report-only in policy for monitoring. The
  original net48-only `Azure.Core` preload (#183) does not apply to these profiles.
- OData families remain report-only in policy because preloading them by
  default can break compatibility when upstream modules require different OData
  identities.

## Lock File Workflow

- Restore in CI and local build runs in `--locked-mode`.
- When package references change in `src/DLLPickle.Build/DLLPickle.csproj`,
  refresh the lock file:

```powershell
dotnet restore src/DLLPickle.Build/DLLPickle.csproj --force-evaluate
```

- Commit the updated `src/DLLPickle.Build/packages.lock.json` in the same
  change.
- Validate lock consistency:

```powershell
dotnet restore src/DLLPickle.Build/DLLPickle.csproj --locked-mode
```

## Supply Chain Security

Protections in place:

1. Dependabot monitoring and update PRs
1. Dependency Review checks
1. OSSF Scorecard monitoring
1. Package lock file for reproducible restore
1. Automated build and test validation
1. CODEOWNERS review routing
1. Upstream compatibility inventory + candidate PR workflow

For `main`, the ruleset requires an up-to-date branch, resolved review conversations, code quality at the error threshold and four checks (`Build gate`, `Detect tooling/policy changes`, `Validate upstream compatibility implementation` and `dependency-review`). The two upstream checks must come from GitHub Actions. It requires zero approvals and does not require code-owner approval. At zero, the extra approval setting for [unattributed Copilot PRs](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets#additional-approval-for-unattributed-copilot-pull-requests) has no effect. Maintain the separate sign-off and publication controls in [Architecture §8](Architecture.md#81-release-sequence).

The Build gate aggregates path-dependent build jobs. Upstream change detection runs for PRs to `main`. Implementation validation runs for relevant changes and is skipped only when detection explicitly finds no relevant paths. Ordinary documentation changes can skip build, runtime, scanner and upstream implementation and live validation jobs. Project or lock changes trigger those jobs and the separate **Validate .NET Packages** workflow, which also runs for root `global.json`, other `src/DLLPickle.Build/**` changes and edits to its own workflow. Inspect the jobs and artifacts for the current revision.

Under the [temporary policy in #404](https://github.com/SamErde/DLLPickle/issues/404), the `Validate upstream compatibility tooling` aggregate continues running and reporting its actual result as an advisory check. Verify the detector, routing and applicable implementation result on the exact current PR run. When live upstream validation applies, verify complete current profile evidence and comparisons against the reviewed reference. Hold new or changed drift, missing, ambiguous or unverifiable evidence, and compatibility-sensitive dependency, runtime, loader or policy changes for reviewed maintainer disposition before merge. Passing implementation validation establishes deterministic coverage only. Previously observed drift remains unresolved. Keep accepted baselines and release holds intact. Restore the aggregate as a required check through the reviewed #404 follow-up when [#273](https://github.com/SamErde/DLLPickle/issues/273) has a meaningful, independently verified qualification path.

Maintainer policy requires manual review in the following cases.

- Major version upgrades
- New package additions
- Changes to version strategy
- A new conditional per-TFM package pin or preload/block classification change
- A material breach of `build/artifact-size-baseline.json`

## References

- [Dependabot Configuration](https://github.com/SamErde/DLLPickle/blob/main/.github/dependabot.yml)
- [Auto-Approve Workflow](https://github.com/SamErde/DLLPickle/blob/main/.github/workflows/Dependabot-Auto-Approve.yml)
- [Dependency Review Workflow](https://github.com/SamErde/DLLPickle/blob/main/.github/workflows/Dependency-Review.yml)
- [Package Validation Workflow](https://github.com/SamErde/DLLPickle/blob/main/.github/workflows/Validate-Packages.yml)
- [CODEOWNERS](https://github.com/SamErde/DLLPickle/blob/main/.github/CODEOWNERS)
- [Security Policy](https://github.com/SamErde/DLLPickle/blob/main/SECURITY.md)
- [Contributing Guide](https://github.com/SamErde/DLLPickle/blob/main/.github/CONTRIBUTING.md)
