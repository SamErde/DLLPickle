# Deep Dive

DLLPickle exists to solve a specific PowerShell assembly-loading problem:
different modules can ship different versions of the same dependency DLL, but a
single assembly load context binds one version per simple name. In
practice, this often shows up as authentication failures when connecting to
multiple Microsoft services in one session.

## Problem Model

Multiple service modules (for example, Graph, Exchange, Teams, Az) commonly
package identity-related assemblies such as `Microsoft.Identity.Client.dll`.
When one module loads an older copy first, another module that expects a newer
copy can fail with "an assembly with the same name is already loaded" or type
load errors.

DLLPickle addresses this by loading a compatible set of identity-related
assemblies before other modules attempt their own assembly loads.

## Related Issues

This class of conflict is widely reported across Microsoft's first-party
PowerShell modules:

- [Connect-MgGraph fails after Connect-ExchangeOnline](https://github.com/microsoftgraph/msgraph-sdk-powershell/issues/3394)
- [UUF Customer feedback: Get-EntraExtensionProperty error](https://github.com/microsoftgraph/entra-powershell/issues/1258) (Assembly with same name is already loaded)
- [Assembly with same name is already loaded](https://github.com/microsoftgraph/entra-powershell/issues/1083)
- [Design entra-powershell with ALC bridge pattern for more robust assembly load handling](https://github.com/microsoftgraph/entra-powershell/issues/1242)
- [Implement proper assembly isolation to play nice with vscode-powershell](https://github.com/microsoftgraph/msgraph-sdk-powershell/issues/2978)
- [Conflict with the .NET DLL of the Az module (vscode-powershell#3012)](https://github.com/PowerShell/vscode-powershell/issues/3012)
- [Unable to load Az modules — Assembly with same name is already loaded (vscode-powershell#4727)](https://github.com/PowerShell/vscode-powershell/issues/4727)

## How DLLPickle Works

Import exposes commands. Gallery 2.4.0 preloads only from `bin/net8.0` when
you run `Import-DPLibrary`. In unreleased `main`, that command selects a physically isolated DLL directory using both the
PowerShell minor and CLR major:

- `bin/net8.0` for PowerShell 7.4 / .NET 8
- `bin/net9.0` for PowerShell 7.5 / .NET 9
- `bin/net10.0` for PowerShell 7.6 / .NET 10

The [generated support matrix](generated/Support-Matrix.md) records historical
lifecycle values and exact CI pins. Check [release eligibility](Architecture.md)
separately. An unknown or mismatched pair
fails closed rather than rolling forward to another bundle.

To improve reliability, the loader:

1. Builds a dependency graph from local assembly metadata.
1. Applies dependency-first ordering where possible.
1. Appends unresolved nodes in deterministic alphabetical order.
1. Adds packaged native runtime directories for the current process RID to
   `PATH` so broker/MSAL native dependencies can be found without loading native
   DLLs as managed assemblies.
1. Retries failed loads and reports unresolved failures.

This approach reduces transient first-pass load failures while keeping behavior
predictable and diagnosable.

## The inspection helpers (and Windows PowerShell 5.1)

Use PowerShell Core 7.4 or later. Windows PowerShell 5.1 installations can
be inspected from Core without importing DLLPickle into Windows PowerShell.

- `Find-DLLInPSModulePath` searches valid `PSModulePath` directories by default.
  Supply `-Path` for other module roots. Known roots help classify scope.
  On unreleased main, [filename searches](DLLPickle/Find-DLLInPSModulePath.md)
  work independently of product metadata. Newest results keep ties by actual
  filename across all searched roots.
- [Find-DPPackageFileEntry](DLLPickle/Find-DPPackageFileEntry.md) (unreleased)
  reports distinct paths from PSResourceGet file lists. It retains stale
  entries and warns once for missing lists. Neither presence on disk nor a
  runtime dependency follows from a listing.
- `Get-ModulesWithDependency` (deprecated in the next release) checks the
  first matching entry in list order per resource per request. An unreadable
  file produces a diagnostic and a null version, even if another copy exists.
- `Get-ModuleImportCandidate` estimates which named module would import.
- [Get-DPModuleDll](DLLPickle/Get-DPModuleDll.md) (unreleased) compares
  individual copies of a named DLL within estimated candidates or exact
  installations supplied through the pipeline.
- `Get-ModulesWithVersionSortedIdentityClient` (deprecated in the next release)
  compares MSAL versions in
  candidates. Its pipeline resolves names again.
- [Get-DPLoadedAssembly](DLLPickle/Get-DPLoadedAssembly.md) (unreleased) shows
  assembly instances after imports in the affected process. Two modules can
  isolate identical versions in different contexts. Use `IsDefault` to identify
  the runtime default even if another context has the same name. A loaded
  instance does not identify the command that used it.
- [Find-DPModuleConflict](DLLPickle/Find-DPModuleConflict.md) (unreleased) returns known rules matching loaded names.
  Add `-Warn` for the warnings emitted by the deprecated `Test-DPLibraryConflict` wrapper.

See [Troubleshooting](Troubleshooting.md) for named and explicit-path examples.

## Dependency Maintenance Automation

DLLPickle's preload set must track both NuGet package releases and the DLLs that
upstream Microsoft PowerShell modules bundle in PSGallery releases. A package
can be current on NuGet and still be the wrong preload candidate if Graph,
Teams, Exchange, or Az modules reference a different strong-named assembly in
their module folders.

The repository therefore includes an upstream compatibility policy and scheduled
workflow:

- `build/dependency-policy.json` declares monitored PSGallery modules, tracked
  assembly families, per-assembly version policies, and blocked preload families.
- `tools/Get-DLLPickleUpstreamInventory.ps1` downloads and inventories the
  newest release compatible with the exact tested PowerShell profile, then
  records only the assets actually selected in that stock host.
- `tools/Update-DLLPickleDependencyPins.ps1` compares the inventory with the
  policy and applies safe candidate pin updates (major-locked floating `N.*`, or an exact pin when a `maximumPackageVersion` cap applies).
- `.github/workflows/Upstream-Compatibility.yml` runs the inventory and
  candidate update flow on a schedule or on demand.

The monitored module set currently includes:

- `Microsoft.Graph.Authentication`
- `ExchangeOnlineManagement`
- `Az.Storage`
- `Az.Accounts`
- `MicrosoftTeams`
- `Az.Resources`

`Az.Resources` is monitored explicitly because it is the observed trigger for
the #193 `Microsoft.Extensions.*` collision family.

The workflow is fail-closed. It may propose a candidate when a policy-supported
identity pin changes. It does not merge or publish changed preload behavior unless
the candidate passes locked restore, all-TFM build, the exact nine-cell runtime
matrix, profile/platform conflict baselines, artifact composition, size, and issue
reproduction validation.

Some dependency families are deliberately report-only. For example, OData
assemblies are tracked because ExchangeOnlineManagement and Az.Storage can
require incompatible versions in one process, but OData is not added to the
default preload set unless a future isolation strategy makes that safe.

`Azure.Core` is also report-only. It is intentionally not preloaded on the
supported ALC-capable profiles: both `Az.Accounts` (`AzSharedAssemblyLoadContext`) and
`Microsoft.Graph.Authentication` (`msgraph-load-context`) isolate their Azure SDK
stack in private `AssemblyLoadContext`s — they even run different `Azure.Core`
versions side-by-side without conflict. Preloading `Azure.Core` into the default
load context splits the identity of `Azure.Core.TokenRequestContext` across that
boundary and breaks `Connect-AzAccount`. Because the modules self-manage it, the
preload is unnecessary on the supported .NET runtimes.

> **Windows PowerShell 5.1 caveat:** this module self-isolation relies on
> `AssemblyLoadContext`, which only exists on .NET (Core) 5+. Windows PowerShell
> 5.1 (.NET Framework 4.8) has no ALC, so modules cannot self-isolate there —
> which is exactly why DLLPickle's automated preloader does not support 5.1 (use
> the inspection helpers above for the manual path). Re-adding net48 is **out of
> scope for the current major version**; if it were ever revisited, the Azure SDK
> stack would have to be preloaded again, net48-only. The maintainer-facing
> re-introduction checklist lives in [Architecture.md](Architecture.md) §10.

## Module profile on unreleased main

The next major version keeps this default import order. Live compatibility remains unverified.

1. `ExchangeOnlineManagement`
1. `MicrosoftTeams`
1. `Microsoft.Graph.Authentication`
1. `Az.Accounts`

Preview the operation with `Import-DPModuleProfile -WhatIf`. The profile shares the
standalone preload plan and imports each module globally with `-NoClobber`.
Module code can change commands, and imports can hide executables on PATH.
The profile stops on detected displacement without rolling back the import. An
`ImportedWithConflicts` row lists hidden exports in `CommandConflicts`.
Check the winners with `Get-Command -ListImported`. If `Az.Accounts` is imported
first, it can load an older Azure
identity stack before Microsoft Graph and recreate
the `UserProvidedTokenCredential.GetTokenAsync` type identity failure.

`Import-DPModuleProfile` intentionally does not authenticate to any service. It
only prepares the process and imports modules so connection commands such as
`Connect-ExchangeOnline`, `Connect-MicrosoftTeams`, `Connect-MgGraph`, and
`Connect-AzAccount` can run afterward using credentials and tenant choices from
the caller's environment.

Historical authenticated testing confirmed the full base profile on the earlier
`net8.0` bundle. Current deterministic CI covers every declared PowerShell/OS
profile, but authenticated read-only checks remain explicit release gates until
approved credentials produce fresh artifacts. See
[Compatibility Evidence](generated/Compatibility-Evidence.md) for the exact
unexecuted commands. DLLPickle does not preload `Azure.Core`, so Az.Accounts'
private `AssemblyLoadContext` can resolve a consistent copy.

## Why This Helps

- Preloads a coherent identity stack early in the session.
- Reduces module-to-module assembly contention.
- Preserves normal module workflows after one initial preloading step.

## Recommended Usage Pattern

Use preload only for a workload you have tested. Start a fresh process and choose one
of the following approaches. For [#343](Troubleshooting.md), skip both.

```powershell
Import-Module DLLPickle -ErrorAction Stop
$rows = @(Import-DPLibrary -ErrorAction Stop)
if (!$rows.Count -or $rows.Status -contains 'Failed') {
    $rows | Where-Object Status -EQ Failed
    throw 'Check preload failures before importing service modules.'
}
```

For ordered service imports on unreleased `main`, use the profile instead. It terminates
before importing services when preload fails or returns no usable rows. Gallery 2.4.0
can continue after failed rows. See
[profile error handling](DLLPickle/Import-DPModuleProfile.md#description).
Retry in a fresh process because loaded assemblies and native search path changes can remain.

```powershell
Import-Module DLLPickle
Import-DPModuleProfile
```

For diagnostics:

```powershell
Import-DPLibrary -SuppressLogo -ShowLoaderExceptions -Verbose
```

## Configuration

DLLPickle supports user-level configuration through:

- `Get-DPConfig`
- `Set-DPConfig`

You can use these commands to manage behaviors such as logo display and library
exclusion for environment-specific troubleshooting.

## More Reference Material

- [Import-DPLibrary command help](DLLPickle/Import-DPLibrary.md)
- [Module reference](DLLPickle.md)
- [Dependency policy and compatibility notes](DEPENDENCIES.md)

## Known limitation: Az.Storage + ExchangeOnlineManagement (issue #174)

In the June 2026 probe, `Az.Storage` 9.6.1 loaded `Microsoft.OData.Core` 7.6.4
and `ExchangeOnlineManagement` 3.9.2 needed 7.22.0. Both targeted the default
`AssemblyLoadContext`. Neither import order worked for those versions.

- Import `Az.Storage` first, then run `Get-EXO*` → fails (`Could not load … Microsoft.OData.Core,
  Version=7.22.0.0 … manifest definition does not match`).
- Import `ExchangeOnlineManagement`/`Connect-ExchangeOnline` first, then import `Az.Storage` → fails
  (`Microsoft.OData.Core, Version=7.6.4.0 … assembly with same name is already loaded`).

For those versions, **DLLPickle cannot fix the upstream incompatibility by preloading**
(preloading either version breaks the other module), which is why the OData assemblies are
classified `block`. On unreleased main, run `Import-DPLibrary -WhatIf -Verbose` to see planned native
PATH additions and DLL loads, exclusions and runtime provision. `-Confirm` prompts
once. Preview and refusal return no rows and do not load candidates or consume
warnings. Preview and refusal also leave the optional update check unused.

On main, `CheckForUpdates` defaults to false. The first approved preload
with checks enabled through either command checks PowerShell Gallery after
loading, with GitHub releases as fallback. A failed lookup consumes the
attempt for that module instance. A notice compares the highest discoverable
installed version, which can differ from the loaded copy. Nothing is installed.
Reference inspection uses metadata only. When metadata cannot be read, verbose
output identifies incomplete edges and ordering uses the remaining information.

On unreleased main, `Import-DPLibrary` checks at the end of preload and
`Import-DPModuleProfile` checks after successful imports. Automatic warnings share
one attempt per ID until reload. After later imports, run `Find-DPModuleConflict`
or, on Gallery 2.4.0, `Test-DPLibraryConflict -Verbose`. A name match alone cannot
diagnose the failure.

**Workaround:** use the two modules in **separate PowerShell processes** — for example, run `Get-EXO*`
work in one `pwsh` (or a `Start-Job` background job) and `Az.Storage` work in another. A separate
**runspace** in the *same* process does **not** help: the conflict is process-wide (one default
`AssemblyLoadContext` per process).

Any future attempt to reclassify OData as preloadable must be re-adjudicated
with fresh runtime evidence for both import orders in one process; static
package/version changes alone are not sufficient.

## Audio Discussion

[![Listen](https://raw.githubusercontent.com/SamErde/DLLPickle/main/assets/DLL_Pickle__A_Clever_Fix.png)](https://raw.githubusercontent.com/SamErde/DLLPickle/main/assets/DLL_Pickle__Interactive_Deep_Dive_audio.mp4)

> Ending PowerShell DLL Hell: How a Community Fix Uses "First-One-Wins" to Master Azure, Exchange, and Teams Connection Conflicts. An interactive audio deep-dive generated by NotebookLM.

## Video Explanation

[![Watch](https://raw.githubusercontent.com/SamErde/DLLPickle/main/assets/DLL_Pickle__A_Clever_Fix.png)](https://raw.githubusercontent.com/SamErde/DLLPickle/main/assets/DLL_Pickle__A_Clever_Fix.mp4)

> A high-level walkthrough of the dependency conflict model and how preloading
> reduces assembly contention in mixed-module sessions.
