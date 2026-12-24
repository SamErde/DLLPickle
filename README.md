<!-- markdownlint-configure-file { "MD033": false } -->
# 🥒 DLL Pickle

A PowerShell module that helps you get un-stuck from dependency version conflicts that can occur when connecting to multiple Microsoft online services.

<!-- badges-start -->
![GitHub top language](https://img.shields.io/github/languages/top/SamErde/DLLPickle)
[![Codacy Badge](https://app.codacy.com/project/badge/Grade/ae92f0d929de494690e712b68fb3b52c)](https://app.codacy.com/gh/SamErde/DLLPickle/dashboard?utm_source=gh&utm_medium=referral&utm_content=&utm_campaign=Badge_grade)
[![PRs Welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg?style=flat-square)](http://makeapullrequest.com)
[![PowerShell Gallery Version](https://img.shields.io/powershellgallery/v/DLLPickle?include_prereleases)](https://powershellgallery.com/packages/DLLPickle)
[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/11450/badge)](https://www.bestpractices.dev/projects/11450)
<!-- badges-end -->

<img src="https://raw.githubusercontent.com/SamErde/DLLPickle/main/assets/dllpickle.png" alt="A stressed pickle trying to explain the problem in their code to a rubber duck." width="400" />

## 🧑‍💻 Getting Started

**After preload, Graph connects but `Connect-ExchangeOnline` fails with `0x80131040` for `Microsoft.Identity.Client`?** On Windows with DLLPickle 2.4.0, Microsoft.Graph.Authentication 2.41.2 and ExchangeOnlineManagement 3.11.1, try the [#343 workaround](https://github.com/SamErde/DLLPickle/issues/343#issuecomment-7922670409).

1. Start a new process with `pwsh -NoProfile`, even if you already removed the modules.
2. Skip DLLPickle entirely in that process, including `Import-Module DLLPickle`,
   `Import-DPLibrary`, `Import-DPBaseProfile`, its unreleased replacement
   `Import-DPModuleProfile` and any script that calls them.
3. In that same process, run `Connect-MgGraph` and then `Connect-ExchangeOnline` with your usual parameters.

The reporter connected to both services this way. The Windows checks covered assembly loading only. We haven't independently verified live sign-in or a fixed release. Keep any inspection in a different process.

| What you see | What to do next |
| --- | --- |
| `WithBroker` method missing | Compare the Graph and Exchange versions and import order with [#156](https://github.com/SamErde/DLLPickle/issues/156#issuecomment-4180311015). This was an earlier broker error. |
| `Microsoft.OData.Core` errors with Az.Storage and Exchange `Get-EXO*` commands | Run the two workloads in separate PowerShell processes for [#174](https://github.com/SamErde/DLLPickle/issues/174). Two runspaces in one process share the same default load context. |
| Different versions, another import order or an unfamiliar error | Record the failing command, exact error, PowerShell and module versions, and load order. Leave that session intact and inspect installed copies separately. |

### Which command should I run?

Start with the [command guide and migration from 2.4.0](docs/Command-Guide.md).
The examples there use **unreleased main**. For Gallery 2.4.0, use
[Inspect installed copies](#inspect-installed-copies) below.

| Question | First check on main |
| --- | --- |
| Which installation might PowerShell import? | Compare `Get-Module -ListAvailable` with `Get-ModuleImportCandidate`. |
| Which copies of a DLL exist? | Use `Get-DPModuleDll` for selected installations or `Find-DLLInPSModulePath` for a wider search. |
| Which files does the package list? | Use `Find-DPPackageFileEntry` and verify the files on disk. |
| What loaded in this process? | Inspect `Get-Module` and `Get-DPLoadedAssembly`, then check rules with `Find-DPModuleConflict`. |
| Do I need preload? | Skip it for inspection. Check `Get-DPConfig` before previewing either preload option in a fresh process. |

### Prerequisites

Use PowerShell **Core 7.4 or later** to import DLLPickle. Import makes the commands available. Gallery 2.4.0 can check for updates on import. Unreleased main does not. Preloading is optional.

- [Gallery 2.4.0](https://www.powershellgallery.com/packages/DLLPickle/2.4.0) uses only `bin/net8.0`. A newer host does not add another bundle.
- Unreleased `main` selects 7.4 / .NET 8, 7.5 / .NET 9 or 7.6 / .NET 10. Preload rejects unknown lines (including 7.7) and CLR mismatches. See the [development matrix](docs/generated/Support-Matrix.md) and [dated lifecycle assessment](docs/Architecture.md) before selecting a runtime.
- The proposed 3.0.0 transition still needs qualification and release approval.

### Installation

```powershell
Install-Module DLLPickle -RequiredVersion 2.4.0 -Scope CurrentUser
```

Or, with **Microsoft.PowerShell.PSResourceGet**:

```powershell
Install-PSResource -Name DLLPickle -Version 2.4.0 -Scope CurrentUser
```

**Unreleased main** defaults to no update checks. A saved `true` stays enabled,
even if an earlier version saved its default. To inspect and disable checks
before either `Import-DPLibrary` or `Import-DPModuleProfile`, run these commands
with the development module loaded. Stop on error.

```powershell
Get-DPConfig -ErrorAction Stop
Set-DPConfig -CheckForUpdates $false -ErrorAction Stop
```

To opt in, use `Set-DPConfig -CheckForUpdates $true -ErrorAction Stop`.
Only the first approved preload with checks enabled attempts a lookup per
module instance. Preview and refusal leave that opportunity available.

### Inspect installed copies

Start a separate `pwsh -NoProfile` process on PowerShell Core 7.4 or later.
Gallery 2.4.0 can check for updates on import. With Gallery 2.4.0 installed,
substitute your module names below. Stop if import fails.

```powershell
Import-Module DLLPickle -RequiredVersion 2.4.0 -ErrorAction Stop
$names = 'Microsoft.Graph.Authentication', 'ExchangeOnlineManagement'
'Available copies'
Get-Module -ListAvailable -Name $names | Format-List Name, Version, Path
'Estimated import candidates'
Get-ModuleImportCandidate -Name $names | Format-List Name, Version, Scope, Path, ModuleBase
```

**In 2.4.0, stop if any name lacks a candidate with a valid module folder.** Check `$env:PSModulePath` and the installed folders. Mixing found and missing modules in the next command can search your current directory and report an unrelated DLL. Pass the confirmed names together in an array to avoid duplicate or incomplete pipeline results.

Once you've confirmed every candidate, compare the packaged files in the same inspection process.

```powershell
Get-ModulesWithVersionSortedIdentityClient -Name $names -Verbose |
    Format-List Name, ModuleVersion, ModuleBase, DLLVersion
```

`ModuleVersion` identifies the module. `DLLVersion` is the file version of a packaged `Microsoft.Identity.Client.dll` (MSAL). When several copies exist, 2.4.0 can select 6.9 ahead of 6.10. Check the files under `ModuleBase`. A command may use a private copy. The order cannot establish which DLL loads, a safe import order or whether sign-in will work.

**Unreleased main** selects the highest available module version in the first eligible search root. Custom roots can show `Unknown` scope.
With the deprecated MSAL summary, an array or objects piped by `Name` produce
one row per matching candidate with its highest usable numeric file version.
For a missing row, check errors for unresolved names or unusable versions. Use `-Verbose` to see missing files and files skipped for unusable versions.
Use `-ErrorAction Stop` if you need to stop at the first error.

**Next release (unreleased).** To compare individual files, use
[Get-DPModuleDll](docs/DLLPickle/Get-DPModuleDll.md) in a separate session with
the development module imported. Gallery 2.4.0 does not include it.

```powershell
$names = 'Az.Accounts', 'ExchangeOnlineManagement'
Get-DPModuleDll -ModuleName $names -FileName Microsoft.Identity.Client.dll
Get-Module -ListAvailable -Name Az.Accounts |
    Get-DPModuleDll -FileName Azure.Core.dll |
    Format-List *
```

The search skips linked files and directory links. Names select estimated
candidates. Piped module objects preserve the exact installations you selected.
Compare `RelativePath` and `FileVersion` for each copy. A blank version means
the version was unavailable or could not be parsed.

### Inspect assemblies after imports

If the development command [Get-DPLoadedAssembly](docs/DLLPickle/Get-DPLoadedAssembly.md)
is already available, run it **in the affected process**. Gallery 2.4.0 does
not include it. Keep the separate #343 service retry free of DLLPickle.

```powershell
Get-DPLoadedAssembly -Name Microsoft.Identity.Client | Format-List *
```

Each row represents one loaded instance. Compare `AssemblyVersion` and
`LoadContext`. Check `IsDefault` because context names can repeat. No rows
means no match at snapshot time. A match does not identify the command that
used the assembly. Compare files separately in a clean process with
`Get-DPModuleDll`.

### Commands

- `Get-ModuleImportCandidate` estimates which installed module PowerShell might select.
- `Get-DPModuleDll` (unreleased) lists non-linked copies of a named DLL in
  selected installations.
- `Get-DPLoadedAssembly` (unreleased) lists assembly instances in this process.
- `Get-ModulesWithVersionSortedIdentityClient` summarizes MSAL by candidate. It
  is deprecated in the next release.
- [Find-DLLInPSModulePath](docs/DLLPickle/Find-DLLInPSModulePath.md) searches module directories.
  Use `-Path` for a root outside `PSModulePath`. On unreleased main, `-FileName` works
  without product metadata. Add `-ProductName 'Microsoft Identity'` to keep the earlier
  filter. `-NewestVersion` can return several paths tied for the highest file version.
- [Find-DPPackageFileEntry](docs/DLLPickle/Find-DPPackageFileEntry.md) (unreleased)
  lists each distinct recorded path per installation. Missing lists trigger
  one warning. The recorded location can be a shared root.
  [Verify the version directory](docs/DLLPickle/Find-DPPackageFileEntry.md#check-one-installation)
  before searching with `Find-DLLInPSModulePath -Path` and `-FileName`.
- `Get-ModulesWithDependency` (deprecated in the next release) keeps one
  summary per matching resource per request. It checks only the first listed match.
- [Find-DPModuleConflict](docs/DLLPickle/Find-DPModuleConflict.md) (unreleased) returns one rule per matching combination of loaded names. Use `-Warn` for advice or `-ErrorAction Stop` to require a valid catalog. Gallery 2.4.0 uses `Test-DPLibraryConflict -Verbose`. It becomes a deprecated warning-enabled wrapper in the next release. The shipped list covers only #174. An empty report cannot rule out #343 or prove compatibility.
- `Get-DPConfig` and `Set-DPConfig` read and change DLLPickle settings.

See [session checks](docs/Troubleshooting.md#check-module-locations), the [docs index](docs/index.md) and the [command reference](docs/DLLPickle.md).

### Optional preload commands

Skip both commands for the [#343 workaround](https://github.com/SamErde/DLLPickle/issues/343#issuecomment-7922670409). Preload can introduce a conflict. Reserve it for a workload that fails without preload, succeeds with it and passes the other checks for those exact versions. In a fresh `pwsh -NoProfile` process, before any service modules, import DLLPickle with `Import-Module DLLPickle -RequiredVersion 2.4.0 -ErrorAction Stop`. If import succeeds, choose one option.

- `Import-DPLibrary` attempts to load the bundled dependencies. Add `-ShowLoaderExceptions -Verbose` for details. Check the rows before importing service modules.
- `Import-DPBaseProfile` calls `Import-DPLibrary` itself. By default it then imports ExchangeOnlineManagement, MicrosoftTeams, Microsoft.Graph.Authentication and Az.Accounts in that order. **Version 2.4.0 can continue importing modules after a failed preload row.**

**Breaking change on unreleased `main` for the next major version.**
[Import-DPModuleProfile](docs/DLLPickle/Import-DPModuleProfile.md#description)
replaces `Import-DPBaseProfile` without an alias. Preview with
`Import-DPModuleProfile -WhatIf`. Execution imports globally, even from a module.
The profile uses `-NoClobber` for PowerShell commands. Module code can still change
the session. The profile stops if it detects a displaced command or unexpected PATH
shadowing. Start a fresh process after failure. Inspect `CommandConflicts` on
`ImportedWithConflicts` rows. Live compatibility remains unverified.

The profile stops before service imports on failed, empty or invalid preload
results. Catch the terminating error and inspect the failed summary in
`$_.TargetObject` for `DPBaseProfilePreloadFailed`. Setup exceptions pass through
unchanged. To decide whether to accept partial results yourself, call
`Import-DPLibrary` alone. Include `Runtime Provided` in success checks. It means an
eligible runtime file was selected without an observed load.

Check every result before connecting. On an error or any `Failed` row, stop and start a new process before retrying. Removing modules won't reset the loaded assemblies.

## 🥒 How It Works

Microsoft service modules often ship their own versions of the same library. The default assembly load context can hold only one version per simple name. Preloading attempts to load DLLPickle's copies there before service modules load. A later request may fail if it needs a different version. Modules with private load contexts can use other copies.

For the [Az.Storage and Exchange OData conflict](docs/Troubleshooting.md#issue-174-azstorage-and-exchangeonlinemanagement-odata), keep the workloads in separate PowerShell processes.

For the full explanation (and the real-world issues that motivated it), read the [Deep Dive](docs/Deep-Dive.md).

Compatibility, versioning, and dependency details live in [DEPENDENCIES.md](docs/DEPENDENCIES.md).

## 📚 Documentation Map

- User guide and overview: [docs/index.md](docs/index.md)
- Deep technical explanation: [docs/Deep-Dive.md](docs/Deep-Dive.md)
- Troubleshooting and issue reproduction: [docs/Troubleshooting.md](docs/Troubleshooting.md)
- Full command reference: [docs/DLLPickle.md](docs/DLLPickle.md)
- Changelog and active work: [CHANGELOG.md](CHANGELOG.md)
- Architecture blueprint and planned enhancements: [docs/Architecture.md](docs/Architecture.md)
- Dependency, versioning, and supply-chain policy: [DEPENDENCIES.md](docs/DEPENDENCIES.md)
- Development profiles and lifecycle snapshot: [Support Matrix](docs/generated/Support-Matrix.md)
- Generated upstream evidence and explicit gaps: [Compatibility Evidence](docs/generated/Compatibility-Evidence.md)
- Contribution workflow: [.github/CONTRIBUTING.md](.github/CONTRIBUTING.md)
- Security vulnerability reporting: [SECURITY.md](SECURITY.md)
