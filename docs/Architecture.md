<!-- markdownlint-disable MD013 MD024 -->
# DLLPickle Architecture Blueprint

> **Audience:** maintainers and **agentic workstreams**. This is the durable, living source of truth for how DLLPickle is built and why. Read it before changing the preload contract; update it after. For the point-in-time design rationale, see [the needs-analysis design spec](superpowers/specs/2026-05-31-dll-needs-analysis-design.md). For user-facing guidance, see [Deep-Dive.md](Deep-Dive.md) and [DEPENDENCIES.md](DEPENDENCIES.md). Open maintenance traps and follow-ups are tracked in the [gap register](gaps/README.md).

## 1. What DLLPickle does

A single assembly load context can load only one version per simple assembly name. When several Microsoft service modules each bundle a different version of the same dependency DLL, the first one loaded "wins" and the others can fail with type-load or missing-method errors. DLLPickle **preloads a curated set of identity-stack assemblies into the default `AssemblyLoadContext` (ALC) before those modules load**, so default-ALC consumers share one coherent version.

### 1.1 Two tiers of functionality (and two different scopes)

This blueprint describes **unreleased main**. [Gallery 2.4.0](https://www.powershellgallery.com/packages/DLLPickle/2.4.0) uses only `bin/net8.0`. Both manifests require Core 7.4 or later. Import exposes commands. On main, only a confirmed preload with `CheckForUpdates` enabled can contact update services, once per module instance after conflict checks. Preload requires a separate call. Proposed 3.0.0 changes remain unqualified.

| Tier | Functions | Runtime requirement | What it does |
| --- | --- | --- | --- |
| **Preloader (automated fix)** | `Import-DPLibrary`, `Import-DPModuleProfile` | The exact declared profiles in the [generated support matrix](generated/Support-Matrix.md): PowerShell 7.4 / `net8.0`, 7.5 / `net9.0`, and 7.6 / `net10.0`. Depends on `AssemblyLoadContext`; lifecycle and any hosted-service holdover are explicit matrix data. | Selects the isolated bundle using both the PowerShell minor and CLR major, then attempts to preload eligible assemblies into the default ALC (§3). |
| **Inspection / diagnostics (manual aid)** | `Find-DLLInPSModulePath`, `Get-ModuleImportCandidate`, [Find-DPPackageFileEntry](DLLPickle/Find-DPPackageFileEntry.md) (unreleased), `Get-ModulesWithDependency` (deprecated in the next release), [Get-DPModuleDll](DLLPickle/Get-DPModuleDll.md) (unreleased), [Get-DPLoadedAssembly](DLLPickle/Get-DPLoadedAssembly.md) (unreleased), `Get-ModulesWithVersionSortedIdentityClient` (deprecated in the next release), [Find-DPModuleConflict](DLLPickle/Find-DPModuleConflict.md) (unreleased), `Test-DPLibraryConflict` (deprecated in the next release) (plus `Get-DPConfig`/`Set-DPConfig`) | PowerShell Core. See [Troubleshooting](Troubleshooting.md) for examples. | Inspect files, resource metadata or session state and manage configuration independently of preload. |

### 1.2 Platform-support contract (decisions 1 & 2)

**Assessment on 19 December 2026 UTC.** The [Microsoft lifecycle table](https://learn.microsoft.com/en-us/lifecycle/products/powershell) and [stable releases](https://github.com/PowerShell/PowerShell/releases) yielded the following results. The October snapshot exceeds the general 30-day freshness window. Run discovery again before making a release decision.

| Line | Live assessment | Consequence |
| --- | --- | --- |
| 7.4 | CompatibilityHoldover | Microsoft support ended after 10 November Pacific. The separate 90-day hosted evidence window for Azure Functions Linux Consumption and Azure Automation runs through 2027-01-16 03:03:34 UTC unless earlier review is triggered. |
| 7.5 | Expired | The same November end date passed without a holdover. Release is blocked. |
| 7.6 | Supported | New servicing patches were available on all three declared lines. The matrix needs review. |
| 7.7 | GA without lifecycle row | End date unknown. No loader mapping or exception. |

- **The automated preloader supports exactly the declared PowerShell/CLR profiles, not a floating “7.4 or later” range.** `src/DLLPickle/SupportedRuntimeProfiles.json` is the shipped behavior map; `build/powershell-test-matrix.json` supplies exact servicing patches and lifecycle evidence for CI. The project targets `net8.0;net9.0;net10.0`, and `Get-DPRuntimeProfile` requires the PowerShell minor, CLR major, and target framework to agree before `Import-DPLibrary` loads the matching `bin/<tfm>` directory. Unknown, duplicate, malformed, or mismatched profiles fail closed.
- **Discovery starts a review.** The [lifecycle workflow](https://github.com/SamErde/DLLPickle/blob/main/.github/workflows/PowerShell-Support-Lifecycle.yml) compares published stable [PowerShell releases](https://github.com/PowerShell/PowerShell/releases) with the [Microsoft lifecycle table](https://learn.microsoft.com/en-us/lifecycle/products/powershell) by major and minor. A missing lifecycle row leaves the end date unknown. A stable tag alone grants no support. Review the schema 2 report's findings, including missing pins, date disagreements and incomplete inputs. Reconcile them against fresh official sources before acting. Fixture replays and historical reports cannot authorize a release.
- **Servicing stays within declared lines.** A clean update requires official archive checksums and matching runtime records for every cell, including unchanged profiles. Only a schedule or an explicitly publishing run on current main can open a fingerprinted draft or update the review issue. Other runs produce evidence only. Approve refreshed compatibility evidence separately. A tested patch is distinct from a required minimum.
- **Retirement review starts 90 days before the published end.** The last Pacific lifecycle day is inclusive. Unreviewed retirements, expired lines and stale hosted-service evidence block publication. A time-bounded hosted holdover requires current official evidence and remains distinct from Microsoft support. General evidence freshness and the hosted-service review window are independent. No discovery job changes the shipped support map.
- **Windows PowerShell 5.1 / .NET Framework 4.8 is not a supported runtime for the preloader, by design.** The whole self-isolation reasoning in §2 depends on `AssemblyLoadContext`, which does not exist on .NET Framework 4.8. The module manifest is `Core`-only, so DLLPickle is not intended to be *imported and run* under Windows PowerShell 5.1.
- **Runtime inventory.** `Get-DPLoadedAssembly` takes one process snapshot and retains each matching instance, even across identically named contexts. It identifies the default context by object identity. It requires no repository policy and does not produce the hashes or provenance of the tracked compatibility probe. Presence cannot establish which command used an assembly.
- **Inspection scope.** `Find-DLLInPSModulePath` enumerates valid `PSModulePath` directories or explicit `-Path` values. Known Windows PowerShell roots help classify scope. Candidate helpers search `PSModulePath`. `Find-DPPackageFileEntry` searches one PSResourceGet snapshot and preserves distinct recorded paths without disk checks. `Get-ModulesWithDependency` shares the filename matcher and checks only the first match per resource per request. On unreleased main both conflict commands and automatic checks share one matcher over ordinary `Get-Module` names. Explicit checks report invalid catalogs as errors. Automatic checks use verbose diagnostics and share one warning attempt per rule ID per loaded DLLPickle instance, at the end of preload and after successful profile imports.
- **Development builds isolate bundles.** `net8.0`, `net9.0`, and `net10.0` have separate physical payload directories even when individual files currently hash identically. The package-composition gate rejects missing or extra profile directories and verifies that optional CI provisioning tooling is absent.

## 2. The runtime model that drives every decision (read this first)

There are two kinds of assembly load context in play:

- **Default ALC** — the shared session context. Assemblies here have one identity for everyone.
- **Module-private ALCs** — some modules ship a bootstrap that loads *their* bundled dependencies into a **private** context so their versions never collide with the rest of the session.

**Key finding (runtime-measured, 2026-05-31):** the two heaviest Azure-SDK consumers now **self-isolate**:

| Module | Private ALC | Azure-SDK assemblies observed in it |
| --- | --- | --- |
| `Az.Accounts` (5.x) | `AzSharedAssemblyLoadContext` | `Azure.Core`, `Azure.Identity`, `Microsoft.Identity.Client.Extensions.Msal` |
| `Microsoft.Graph.Authentication` | `msgraph-load-context` | `Azure.Core`, `System.ClientModel` |

They even run **different `Azure.Core` versions side-by-side** (Az `1.50`, Graph `1.51.1`) in the same process without conflict — which is only possible *because* each is isolated.

**Consequences:**

1. DLLPickle must **not** preload the Azure SDK stack. Preloading `Azure.Core` into the default ALC splits the identity of `Azure.Core.TokenRequestContext` across the module's private ALC boundary and breaks `Connect-AzAccount` with a `MissingMethodException` (shipped fix: 2.0.1).
2. As more modules self-isolate, **DLLPickle's necessary scope shrinks** on the supported ALC-capable profiles. Its remaining value is the **MSAL + IdentityModel** stack, which default-ALC consumers (Exchange Online, Teams) still share.

> **Windows PowerShell 5.1 caveat — no ALC.** Everything above depends on `AssemblyLoadContext`, which exists only on .NET (Core) 5+. **Windows PowerShell 5.1 runs on .NET Framework 4.8, which has no ALC**, so modules **cannot** self-isolate there — every dependency lands in one shared load context. This is *why* the preloader does not support 5.1 (§1.2): the "modules manage the Azure SDK themselves" premise does not hold. If net48 / WinPS 5.1 support is ever re-added, the Azure SDK stack (`Azure.Core`, `Azure.Identity`, `Azure.Identity.Broker`, `System.ClientModel`) would need to be **preloaded again — conditionally, per-TFM (net48 only)** — exactly as #183 originally did before the 2.0 refactor over-generalized it. In other words: the `block` verdicts in §3 are correct **because** the runtime is ALC-capable; they are not universal. See §10 for the full re-introduction checklist.

## 3. The preload decision model

On unreleased `main`, `Import-DPLibrary` snapshots the default load context before inspection.
A compatible assembly there at entry is `Already Loaded`. A new one observed there during
preload is `Imported`, including indirect loads. A private copy cannot satisfy that check.
`Runtime Provided` records an eligible trusted platform file without an observed load.
The runtime selection retains its major-version rule. Explicit loads must finish without
error and produce a compatible default-context assembly. Type load errors allow five total
attempts per selected file, even if a failed attempt registered an assembly.

On unreleased main both imports use one metadata-only plan per invocation.
PEReader and MetadataLoadContext inspect local references. If neither reader can
inspect a candidate, verbose output identifies the incomplete dependency graph.
Ordering uses known edges and breaks unresolved ties deterministically. A single
approval covers the planned native paths, loads and any global module imports.
Previews and declined confirmations leave the automatic warning history alone.

For the next major version, `Import-DPModuleProfile` requires a nonempty set of successful
rows before service imports. A setup exception propagates unchanged. Failed or unusable
results produce a failed summary followed by a terminating error. See the
[profile migration guidance](DLLPickle/Import-DPModuleProfile.md#description).

Every tracked assembly is classified into exactly one of:

| Class | Meaning | What earns it |
| --- | --- | --- |
| **preload** | Bundled in DLLPickle; loaded early into the default ALC | Shared by ≥2 default-ALC consumers at diverging versions, **and** preloading one coherent version is observed to help without breaking a self-isolating module. |
| **block** | Never preloaded on the policy scope; normally excluded from the bundle | Preloading conflicts with a consumer or duplicates a host-provided assembly. A platform-scoped runtime dependency may remain in the single universal artifact for other operating systems, but the loader must filter it on the blocked platform. |
| **ignore** | No action | No cross-module divergence, not harmful. |

**Static narrows, runtime decides.** ALC ownership (from the runtime probe) flags *candidates*; the with/without runtime differential makes the *call*. This distinction is load-bearing: `Microsoft.Identity.Client.Extensions.Msal` is owned by Az's private ALC (a block *candidate*), yet preloading the MSAL/IdentityModel stack helped in the 2.0.1 four-module connect test, so it is `preload`. The Azure SDK stack illustrates blocking for private ownership.

**Current classification (all three ALC-capable profiles):**

| Assemblies | Class | Basis |
| --- | --- | --- |
| `Microsoft.Identity.Client` (+ `.Broker`, `.Extensions.Msal`, `.NativeInterop`); `Microsoft.IdentityModel.*`; `System.IdentityModel.Tokens.Jwt` | **preload** | Default-ALC consumers (EXO/Teams) + the #156 broker fix; 2.0.1-validated. |
| `Azure.Core`, `Azure.Identity`, `Azure.Identity.Broker`, `System.ClientModel` | **block** | Az + Graph self-isolate these privately; preloading splits type identity (the `Connect-AzAccount` break). **ALC-capable runtimes only** — would flip to `preload` on net48 (see §2 caveat / §10). |
| `Microsoft.OData.Core`, `Microsoft.OData.Edm`, `Microsoft.Spatial` | **block** (report-only) | #174 — preloading breaks Az.Storage. Any future change requires runtime re-adjudication in both import orders, not static package updates alone. |
| `Microsoft.Extensions.DependencyInjection.Abstractions`, `Microsoft.Extensions.Logging.Abstractions` | **block** | #193 — incidental `Microsoft.IdentityModel.Tokens` transitives, not host-provided. Preloading DLLPickle's own copies into the default ALC collided with the copies `Az.Resources` bundles (`assembly with same name is already loaded`). Excluded via `ExcludeAssets="runtime"` (shipped 2.0.2); `Microsoft.IdentityModel.Tokens` still loads without them. `Az.Resources` is now explicitly monitored so drift inventory sees that collision source directly. |
| `System.Diagnostics.DiagnosticSource` | **block** | The hosts provide it. Exclude the 10.x runtime asset from all three payloads to avoid failures on older hosts. |
| `System.Security.Cryptography.ProtectedData` | **block on Windows** | `universalArtifactRequired` keeps it in every TFM for Linux and macOS. Windows supplies its own copy. |

## 4. Component map (authoritative paths)

| Component | Path | Responsibility |
| --- | --- | --- |
| Module source | `src/DLLPickle/` | The shipped PowerShell module (public/private functions, manifest). |
| Runtime policy and loader | `src/DLLPickle/SupportedRuntimeProfiles.json`, `src/DLLPickle/Private/Get-DPRuntimeProfile.ps1`, `src/DLLPickle/Public/Import-DPLibrary.ps1` | Maps the running PowerShell/CLR pair to one exact TFM and loads that isolated bundle with dependency-ordered, retrying loads. |
| Build project | `src/DLLPickle.Build/DLLPickle.csproj` | **Realizes** the policy — preload packages are direct runtime references; blocked transitives that must never ship use `ExcludeAssets="runtime"`; platform-scoped host assemblies needed elsewhere remain in the universal payload and are filtered by `SupportedRuntimeProfiles.json`. `packages.lock.json` pins resolved versions. |
| Dependency policy | `build/dependency-policy.json` | **Decision source of truth** — per-profile and per-platform classifications, monitored modules, import orders, validation tiers, and conflict baselines. |
| Profile evidence | `build/profile-evidence/` | Durable normalized snapshots for each accepted PowerShell/TFM/OS/architecture cell. Policy baselines bind the committed snapshot path and content fingerprint. |
| Analysis tools | `tools/Get-DLLPickleLoadedTrackedAssembly.ps1`, `New-DLLPickleConflictMatrix.ps1`, `Compare-DLLPickleConflictMatrix.ps1`, `Get-DLLPickleRuntimeAssemblySnapshot.ps1`, `Get-DLLPickleUpstreamInventory.ps1`, `New-DLLPickleNormalizedProfileEvidence.ps1`, `Update-DLLPickleDependencyPins.ps1` | Inventory upstream modules, build the conflict matrix, normalize durable evidence, probe runtime ALC ownership (filter sourced from `trackedAssemblies`), detect drift, and apply policy pins. |
| Build script | `build/DLLPickle.Build.ps1` | Invoke-Build tasks: Analyze, AnalyzeTests, AnalyzeTools, Test, RestoreDependencies, PrepareModuleOutput, IntegrationTest. |
| Release scripts | `.github/ci-scripts/Get-VersionBump.ps1` | Decides the semantic-version bump (and whether to release at all) from Conventional Commit prefixes since the last tag. The publish-decision logic behind §8.1. |
| CI | `.github/workflows/` | Build/test matrix, Upstream-Compatibility (inventory + drift), Dependabot auto-approve, path+commit-gated `Release-and-Publish`. |
| Build output | `module/DLLPickle/` | **Generated** (gitignored). Rebuilt by `PrepareModuleOutput`; never hand-edited. |
| Gap register | `docs/gaps/` | Repo-local status tracking for maintenance traps, automation gaps, deferred follow-ups, and agent-resolvable work items. |

## 5. Source-of-truth map

| Question | Authoritative source |
| --- | --- |
| Which assemblies are preloaded/blocked, and why? | `build/dependency-policy.json` (classification + evidence) |
| What is actually bundled? | Inspect the built `bin/<tfm>` files and composition report against `src/DLLPickle.Build/DLLPickle.csproj`, `packages.lock.json` and §6 |
| How does the loader behave? | `src/DLLPickle/Public/Import-DPLibrary.ps1` |
| Which runtime/edition is supported? | §1.2 (platform-support contract) + `src/DLLPickle/DLLPickle.psd1` |
| What are the current exact patches and lifecycle dates? | `build/powershell-test-matrix.json` + [generated support matrix](generated/Support-Matrix.md) |
| When does a merged PR publish a new version? | §8.1 + `.github/workflows/Release-and-Publish.yml` + `.github/ci-scripts/Get-VersionBump.ps1` |
| How is a dependency update adjudicated and shipped? | §8.2 + `build/dependency-policy.json` + `.github/workflows/Dependabot-Auto-Approve.yml` |
| What maintenance traps and follow-up gaps remain? | `docs/gaps/README.md` and the individual `docs/gaps/GAP-*.md` files |
| User guidance | `docs/Deep-Dive.md` |
| Dependency/update policy | `docs/DEPENDENCIES.md`, `.github/dependabot.yml` |
| Design rationale (point-in-time) | `docs/superpowers/specs/2026-05-31-dll-needs-analysis-design.md` |
| Architecture (living) | this file |

## 6. Invariants (and the gate that enforces each)

- **Public commands agree across the checkout.** Each `*.ps1` under `src/DLLPickle/Public/`, including subdirectories, defines one top-level function named after the file. Nested helpers are ignored. The script basenames, explicit `FunctionsToExport` entries and functions exported by the imported checkout must match exactly, including case, in any order. Names must be unique under case-insensitive lookup. See `tests/Unit/PublicExports.Tests.ps1`.
- **Each TFM must contain the preload assemblies and required universal assets.** Exclude blocked assemblies unless policy requires them for the universal artifact. `tests/Integration/DependencyPolicyRealization.Tests.ps1` checks the current profile's top-level DLLs, including the universal exception and unexpected assemblies.
- **No preloaded assembly is loaded into two ALCs at once** in the four-module scenario. Maintainers must inspect the real-module snapshots in both import orders. The profile gate checks for drift from accepted evidence. The synthetic #34 integration test checks one default-context copy each of `Microsoft.Identity.Client` and `Microsoft.IdentityModel.Abstractions`.
- **Apply blocks within their platform scope.** `Import-DPLibrary` filters host-provided names from `SupportedRuntimeProfiles.json` before loading. The universal artifact includes `System.Security.Cryptography.ProtectedData.dll` in all three TFMs. It is eligible on Linux and macOS and filtered on Windows. `System.Diagnostics.DiagnosticSource.dll` stays out of all three. See §3 and the exact-runtime integration tests.
- **Analysis tooling is correct.** → `tests/Unit/ConflictMatrix.Tests.ps1`, `tests/Unit/ConflictMatrixDrift.Tests.ps1`.
- **Only the three declared TFM directories ship, and multi-pwsh never ships.** → `tools/Test-DLLPicklePackageArtifact.ps1` + `tests/Unit/ArtifactPolicy.Tests.ps1`.
- **Material artifact growth requires review.** → `tools/New-DLLPickleArtifactSizeReport.ps1` against `build/artifact-size-baseline.json`. A captured baseline also fails strict validation until a maintainer sets `approvalStatus` to `accepted` with an approval timestamp; capture time is not approval.
- **`tests/` and `tools/` stay analyzer-clean.** → `AnalyzeTests` / `AnalyzeTools` build tasks (throw on any finding; `tests/` excludes only `PSUseDeclaredVarsMoreThanAssignments`).

## 7. Validation gates

- **Unit + analyzer:** `pwsh -NoProfile -NonInteractive -File ./tools/Invoke-DLLPickleBuild.ps1 -Task TestLocal` imports the exact pinned tool versions in a fresh no-profile process. Must be green.
- **Issue reproduction.** `pwsh -NoProfile -NonInteractive -File ./tools/Invoke-DLLPickleBuild.ps1 -Task IssueReproTest` prepares the module and runs integration tests. Live repros are excluded by default.
- **Package composition.** After successful preparation, run `pwsh -NoProfile -NonInteractive -File ./tools/Test-DLLPicklePackageArtifact.ps1 -Strict` separately.
- **Runtime adjudication — deterministic no-auth tier:** nine exact stock-host cells (three PowerShell/.NET/TFM profiles × Windows/Linux/macOS), strict per-module ALC snapshots, both relevant import orders, structured runtime identity, and fail-closed profile/platform baselines.
- **Runtime adjudication — authenticated read-only tier:** maintainer-approved credentials only. The exact unexecuted commands and status are generated in [Compatibility-Evidence.md](generated/Compatibility-Evidence.md); they are release gates and are never inferred from deterministic results. See §8.1 for the two evidence routes.
- **Release trigger:** Publication is on hold for all versions during the 3.0.0 transition (§8).
- **Dependency PRs (Dependabot):** the bumped *bundle* is validated by **Build Module** (locked restore, all TFMs, exact runtime matrix, composition, size, and issue-repro guards). On relevant paths, Upstream Compatibility jobs collect profile-aware selected assets, hashes, ALCs, import orders, deterministic probes, and conflict fingerprints. Maintainers must review conditional TFM pins, policy/classification edits and material size increases.

## 8. Release & dependency-update contract

### 8.1 Release sequence

**All versions are on hold during the 3.0.0 transition ([#373](https://github.com/SamErde/DLLPickle/issues/373)).** Keep the [legacy publisher](https://github.com/SamErde/DLLPickle/blob/main/.github/workflows/Release-and-Publish.yml) disabled. If this revision runs on an eligible merge or dispatch, it fails before checkout. It cannot tag, release, publish or run rollback. A skipped gate did not evaluate a candidate. See §8.3 for older runs.

Before any bundle merge, verify the hold on both main and the proposed merge tree, including other workflows that could publish. Verify both suspended workflows (§8.2) remain disabled, with no outstanding runs, auto-merge requests or queue entries. Stop on uncertainty. Require real-environment authenticated sign-off **before merging bundle changes** (§9).

Keep the hold until a separately reviewed replacement enforces release evidence on the actual main candidate and explicit human authorization for each exact RC and stable version before any public tag, GitHub Release or Gallery upload. The legacy publisher has no RC path. The following sequence describes its dormant logic.

1. **Trigger.** The closed-PR event targets `main` and filters on `src/DLLPickle/**`, `src/DLLPickle.Build/DLLPickle.csproj` or `src/DLLPickle.Build/packages.lock.json`. Release jobs require a merged PR or manual dispatch in the owner repository. Build scripts, policy, workflows, docs, tests and tools alone do not match. Dispatch bypasses the path filter.
2. **Authenticate the candidate.** The gate checks out `main` and fixes the candidate SHA at checkout. If `Authenticated-Compatibility.yml` exists it requires a successful run for that SHA with exactly one unexpired `authenticated-compatibility-evidence` artifact. The release gate checks run and artifact metadata only. It blocks analysis if that match is missing. The protected workflow must validate the contents before upload. Only when the workflow file is absent can the [manual transition record](https://github.com/SamErde/DLLPickle/blob/main/build/authenticated-evidence/README.md) qualify. The manual validator checks the contents for maintainer acceptance, exact bundle fingerprint, all fixed read-only scenarios on the three pinned Windows profiles, zero writes, no credential material and a 14-day window from capture start. It permits only stable `3.0.0`.
3. **Check release configuration and lifecycle.** Live `Get-DLLPicklePowerShellSupportUpdate.ps1 -RequireCurrent` precedes `Test-DLLPickleRuntimeProfilePolicy.ps1 -Mode Release` against the resulting report. New patches, expired lines or unresolved findings can stop the run before version selection. Inspect `artifacts/lifecycle/powershell-support-update.json` in `release-lifecycle-evidence` (upload attempted even on failure when available). Resolve findings before a future release assessment.
4. **Select the version.** In `auto`, [Get-VersionBump.ps1](https://github.com/SamErde/DLLPickle/blob/main/.github/ci-scripts/Get-VersionBump.ps1) scans non-merge subjects since the highest matching version tag. The highest applicable bump wins across the range. A `docs:` subject alone contributes none. No qualifying change means no automatic release. An explicit dispatch bump overrides inference. The manual evidence version restriction applies either way.
5. **Tag and build.** The workflow attempts to tag the selected SHA with an annotated tag. Verify the remote peeled commit independently (§8.3). The next steps run Build Module, stamp the built manifest and revalidate the artifact. There is no version-bump commit to revert on `main`.
6. **Publish.** Create the stable GitHub Release and upload its ZIP if the release is absent. The `psgallery` environment comes later. A version match from `Find-Module` skips publication. The query does not restrict the repository to PSGallery. A lookup error can still lead to an upload attempt. Verify both destinations independently.

Automatic bump rules for step 4 follow. Minor and patch types also accept a parenthesized scope. The `major-release` marker can occur anywhere in a subject.

| Bump | Subject patterns |
| --- | --- |
| **major** | `BREAKING CHANGE:`, `breaking:`, `major-release` |
| **minor** | `feat:`, `minor:`, **`deps:`** (Dependabot's NuGet bumps — see §8.2) |
| **patch** | `fix:`, `perf:`, `refactor:`, `security:`, `chore:` |

### 8.2 Tracked-dependency release lifecycle (decision 4)

A "tracked dependency" is one of the NuGet packages bundled into the preload set (the MSAL + IdentityModel families in `DLLPickle.csproj`; see §3). When a new release of one is detected — by Dependabot or the scheduled Upstream-Compatibility candidate flow — it is adjudicated by the **severity of the version jump**.

**Step 0 — TFM-alignment check (precondition for both paths).** Before any merge, confirm the new release aligns with the supported target framework moniker(s). "TFM-aligned" means **both**:

- **(a) Build-gate proof** — the project still restores under `--locked-mode`, builds all three target frameworks, and passes Pester plus every exact runtime/OS cell (the stable `Build gate` required check); **and**
- **(b) Explicit TFM inspection** — NuGet's restored `project.assets.json` selects a managed asset for every preload package on `net8.0`, `net9.0`, and `net10.0`. Enforced by `tools/Test-DLLPickleTfmAlignment.ps1`; the report names each resolved graph and selected asset rather than approximating compatibility with a handwritten regex.

A release that fails either half is not TFM-aligned and must not be merged on the automated path.

**While held**, keep the Dependabot NuGet auto-approval workflow disabled. Dependabot PR creation and ordinary CI continue. Maintainers must handle major updates as drafts manually and prevent unattended bundle merges.

**Patch or minor.** When enabled, Dependabot automation can approve eligible NuGet changes (project edits must be version-only) and register `gh pr merge --auto --squash` before required checks finish. The condition excludes the reported major type and can match missing update-type metadata. Branch rules govern completion. Registration does not supply the sign-off in §9. Verify the file set, alignment and conflict impact and keep unauthorized changes from merging. `deps:` contributes a minor bump.

**Major.** Review the draft, TFM graphs, assets, classification, assembly and size changes, conflict surface and scenario results before maintainer promotion. `breaking:` contributes a major bump. Both paths remain subject to §8.1.

### 8.3 Manual dispatch and recovery

**Do not enable, dispatch or rerun the legacy publisher, even for a packaging fix or recovery.** A dispatch can use an older branch or tag whose workflow checks out current main without the hold. Disabling a workflow leaves existing runs intact.

**On failure, stop promotion.** In older runs, rollback runs only for failures in manifest synchronization, GitHub Release creation or Gallery publication. It targets the tag and GitHub Release by version, regardless of which run created them. A Gallery failure can therefore trigger deletion of an existing release and its ZIP even if the creation step was skipped. Deletions can also fail. A failed build after tagging can leave the tag, and cancellation can leave partial state. Rollback cannot undo a Gallery upload.

For a prior attempt, inspect the workflow logs, remote tag and peeled commit, GitHub Release and ZIP contents, and the exact Gallery version and package. An existing GitHub Release can skip ZIP creation. A missing tag does not prove the version is unused. Reconcile partial results with the maintainer, obtain explicit approval for destructive cleanup and use a new qualified version for a published correction. Recover only through a separately reviewed and authorized path. **Re-run failed jobs** can reuse successful evidence and tagging jobs even after evidence expires or the tag disappears. A leftover `v3.0.0` tag can leave `auto` with no qualifying commits or put an explicit bump outside the manual record's authority.

## 9. Agent workstream conventions

When changing the preload contract, follow this loop:

1. **Inventory** the monitored modules (`Get-DLLPickleUpstreamInventory.ps1`).
2. **Build and compare the conflict matrix in every exact runtime profile** (`New-DLLPickleConflictMatrix.ps1`, then `Compare-DLLPickleConflictMatrix.ps1`) to find candidates and structured new/removed conflict, version, contributor, and ALC-owner changes. The matrix emits a profile-keyed `Fingerprint`; `Test-DLLPickleProfileConflictBaseline.ps1` compares it only with the matching PowerShell line, TFM, platform, module-set, and import-order baseline under `runtimeProfiles[].baselines`. Missing, unaccepted, or changed profile evidence fails closed. The top-level `baseline` and each `legacyUnscopedBaseline` are retained only as historical #239/#273 evidence and are not authoritative for a supported profile.
3. **Probe runtime ALC ownership** (`Get-DLLPickleRuntimeAssemblySnapshot.ps1`) — private-ALC ownership is a `block` *candidate*, not an automatic verdict.
4. **Adjudicate** with the runtime differential (does preloading help without breaking?). Record the verdict + evidence in `build/dependency-policy.json`.
5. **Realize** in `DLLPickle.csproj` (preload = bundled reference; ordinary block = excluded; a platform-scoped block needed by another OS remains bundled and is filtered by the shipped runtime policy), regenerate `packages.lock.json`.
6. **Validate** (non-auth gates always; auth tier for any bundled-set change).
7. **Update this blueprint** if the contract or invariants changed.
8. **Update the gap register** if the work opens, advances, resolves, blocks, supersedes, or intentionally accepts a tracked gap.

Each accepted profile baseline is a reproducible snapshot, not just a hash. `New-DLLPickleNormalizedProfileEvidence.ps1` converts runner-specific paths to stable `upstream:`, `dllpickle:`, or exact-host `runtime:` asset identifiers and writes the selected module version, assembly name/version/hash/path, contributor, import order, operating system, architecture, and AssemblyLoadContext. Volatile run ID, URL, commit, timestamp, and observed OS description remain reviewable provenance but are excluded from the content fingerprint. Each `runtimeProfiles[].baselines` entry names the committed snapshot under `build/profile-evidence/` and its content fingerprint; the baseline gate recomputes that snapshot and requires current evidence to match it. Baseline refreshes resolve all monitored versions before downloading any module, then prove that the stored rows recompute to the recorded fingerprint. Version-only, contributor, selected-asset, or ALC-owner moves are material drift and require adjudication; they do not pass silently. `New-DLLPickleProfileEvidenceSummary.ps1` combines the nine comparisons into one stable finding marker so unchanged scheduled results can be deduplicated without falling back to the legacy global hash.

Issue #239 was adjudicated on 2026-06-20 against Microsoft.Graph.Authentication 2.38.0, ExchangeOnlineManagement 3.10.0, Az.Storage 9.7.0, Az.Accounts 5.5.0, and MicrosoftTeams 7.8.0. That snapshot remains useful historical context, but it predates the nine-profile evidence contract and cannot be carried forward as a current net8/net9/net10 or cross-platform verdict.

**Hard gates (non-negotiable):**

- A design must be approved before implementation (see the spec/plan workflow under `docs/superpowers/`).
- Changes to the **bundled set** are behavior-changing and require the auth-tier real-environment sign-off before merge (the 2.0.1 precedent). Maintainers must prevent auto-merge of bundled-set changes. The automation in §8.2 does not enforce this policy.
- Commit/push only when the maintainer asks.
- Never hand-edit `module/` (generated). Never weaken analyzer settings to silence a finding — fix the code or scope a justified suppression.
- Do not mark a `docs/gaps/GAP-*.md` item `resolved` unless the implementation, tests or explicit test rationale, and documentation updates are complete and linked.
- Do not resolve a pull-request review thread as a substitute for code, test, or documentation changes (see §9.1).

### 9.1 Review-thread maintenance workflow

The `Protect Main` ruleset expects review-thread resolution before merge (this is the conversation-resolution half of GAP-007's required-status posture). That gate is only meaningful if threads are resolved because the underlying concern was addressed — not to clear a merge blocker. This workflow is intentionally kept **separate** from GAP-007: GAP-007 audits the *ruleset configuration*; this section governs *human/agent behavior* on threads.

**Who may resolve a thread.** Prefer the reviewer who opened it. An author (human or agent) may resolve a thread only when the change that addresses it is committed and linked, or when the thread is non-actionable (answered question, acknowledged nit, or out-of-scope item tracked elsewhere).

**Resolve a thread only when one of these is true:**

1. The requested change is implemented and the resolving commit is referenced in a reply, **or**
2. The concern is answered with a substantive reply and the reviewer agrees (or explicitly deferred to author discretion), **or**
3. The item is out of scope and is captured as a `docs/gaps/GAP-*.md` entry or a linked issue, referenced in the reply.

**Do not:**

- Resolve a thread without a reply explaining how it was addressed.
- Bulk-resolve threads to unblock a merge.
- Resolve a thread by deleting or weakening the code, test, or doc it asked about.
- Treat thread resolution as equivalent to closing the work — if a thread maps to deferred work, open or update a gap and link it.

**Stale threads.** If a thread is stale because the surrounding code changed, reply with the superseding commit/PR and resolve. If it is stale because of an unmade decision, leave it open and request maintainer review rather than resolving silently.

**Agent guidance.** Agents must never resolve review threads autonomously to make a PR mergeable. An agent may *reply* to a thread describing the change it made and may resolve only under rule (1) above with the commit linked; otherwise it leaves the thread for maintainer action.

## 10. Known gaps / follow-ups

Detailed status for open and in-progress maintenance traps is tracked in the [gap register](gaps/README.md). Keep this section focused on architecture context; keep item state, checklists, and resolution links in the individual gap files.

| Gap | Status | Architecture note |
| --- | --- | --- |
| [GAP-002](gaps/GAP-002-az-resources-monitoring.md) | resolved | `Az.Resources` is now included in `monitoredModules`; policy tracking scope and dependency docs were updated with structural test coverage. |
| [GAP-003](gaps/GAP-003-exo-teams-probe-commands.md) | in-progress | Nine accepted deterministic profile baselines include EXO/Teams evidence. They do not establish fresh candidate results or authenticated sign-off. |
| [GAP-004](gaps/GAP-004-vscode-powershelleditorservices-host.md) | open | VS Code / PowerShellEditorServices host behavior is not yet modeled for issue #169. |
| [GAP-005](gaps/GAP-005-odata-conflict-expectation-management.md) | resolved | OData/#174 expectation management is explicit in known-conflict data, docs, and policy tests; changes require runtime re-adjudication. |
| [GAP-006](gaps/GAP-006-release-dispatch-process-trap.md) | resolved | The manual release dispatch runbook (§8.3) documents dispatch and partial-failure recovery; guarded by `tests/Unit/WorkflowGuardrails.Tests.ps1`. |
| [GAP-007](gaps/GAP-007-required-status-check-ruleset-audit.md) | open | Required status-check ruleset configuration lives partly outside the repository and needs an auditable repo-local snapshot or procedure. |
| [GAP-008](gaps/GAP-008-manifest-export-drift.md) | resolved | `tests/Unit/PublicExports.Tests.ps1` checks the public command invariant in §6. |
| [GAP-010](gaps/GAP-010-unresolved-review-thread-maintenance.md) | resolved | Review-thread maintenance workflow is documented in §9.1; kept separate from GAP-007 (configuration audit) by design. |
| [GAP-011](gaps/GAP-011-docs-implementation-drift.md) | resolved | Gap register status/index/resolution drift is guarded by `tests/Unit/GapRegister.Tests.ps1`; related-docs updates remain review-only. |

Historical/resolved notes remain below when they explain the current architecture or release contract.

- **Dependency version inference.** `deps:` contributes a minor bump to automatic analysis (§8.1). Covered by `tests/Unit/GetVersionBump.Tests.ps1`.
- **Major-dependency draft-PR flow.** *Resolved.* `Dependabot-Auto-Approve.yml` converts a `version-update:semver-major` PR to a **draft** (`gh pr ready --undo`) and posts structured notes (version delta, NuGet package link, TFM-alignment references, Build gate / CI links, conflict-surface / `dependency-policy.json` impact, and a maintainer checklist) instead of the former generic comment. Majors remain excluded from `gh pr merge --auto`. Guarded by `tests/Unit/WorkflowGuardrails.Tests.ps1`.
- **Explicit TFM-alignment inspection (Step 0b).** *Resolved.* `tools/Test-DLLPickleTfmAlignment.ps1` reads NuGet's restored `project.assets.json` and verifies the selected compile/runtime assets for every preload package on `net8.0`, `net9.0`, and `net10.0`, complementing the exact-runtime `Build gate` (Step 0a). Covered by `tests/Unit/TfmAlignment.Tests.ps1`.
- **Manifest edition.** Use Core 7.4 or later and explicitly pass Windows PowerShell module roots outside `PSModulePath` to `Find-DLLInPSModulePath` (§1.2).
- **Multi-TFM support:** implemented. The build emits physically isolated `net8.0`, `net9.0`, and `net10.0` payloads; the loader selects them fail-closed from the PowerShell/CLR pair; dependency decisions use `targetFrameworks`; NuGet compatibility comes from `project.assets.json`; and the pin updater preserves common versions unless reviewed evidence introduces an existing conditional reference. The exact nine-cell runtime matrix remains the acceptance authority rather than roll-forward behavior.
- **Re-introducing Windows PowerShell 5.1 / net48 (no ALC) — checklist if attempted:** because net48 has no `AssemblyLoadContext`, modules cannot self-isolate and the §3 `block` verdicts for the Azure SDK stack **invert**. Re-support would require: (1) multi-targeting the build to `net48` alongside `net8.0`; (2) **conditionally preloading the Azure SDK stack** (`Azure.Core` + `Azure.Identity`/`Broker` + `System.ClientModel`) for net48 only — pinned to the highest version the WinPS-supported module set agrees on, as #183 did; (3) restoring net48-specific dependency conditions in `DLLPickle.csproj` (e.g. `Condition="'$(TargetFramework)' == 'net48'"`); (4) restoring `CompatiblePSEditions = @('Core','Desktop')` and lowering the manifest `PowerShellVersion`, plus per-edition guards in `Import-DPLibrary`; (5) adding WinPS 5.1 to the CI test matrix and re-validating the #156/#165-class scenarios. The 2.0 refactor's mistake was applying the net48-era Azure.Core preload to net8 unconditionally — any re-introduction must keep it **strictly TFM-conditional**.
- **Planned feature enhancements (backlog).** Forward-looking ideas consolidated from the former root `Roadmap.md`; not yet scheduled, order is not guaranteed, and large dependency/platform shifts may change priority. (Released and in-progress work lives in [CHANGELOG.md](https://github.com/SamErde/DLLPickle/blob/main/CHANGELOG.md) — for example the `Microsoft.PowerShell.PlatyPS` help-generation migration is already tracked there, and the broader supported-profile compatibility and supply-chain hardening work is the ongoing subject of §3, §8, and §9.)
  - Import a specific version of MSAL (`Microsoft.Identity.Client`) on demand, rather than only the bundled pin.
  - Verify a package's hash/signature against the original source (e.g. NuGet) metadata before preload — a supply-chain integrity check extending the dependency-update work in §8.
  - Option to preload additional common (non-identity) assemblies beyond the default identity stack.
  - Option to inspect and preload only the newest version of relevant assemblies already present among the modules installed on the current system. The inspection side already exists (`Get-ModuleImportCandidate`, `Get-DPModuleDll` on unreleased main, `Find-DLLInPSModulePath`); this would add the preload-from-installed mode.
  - A function to import a specific named set of assemblies — a targeted alternative to the full `Import-DPLibrary` set or `Import-DPModuleProfile`.
  - A function to clean up older installed DLLPickle module versions.
