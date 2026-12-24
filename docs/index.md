# DLL Pickle

A PowerShell module that helps you get un-stuck from dependency version conflicts (aka DLL pickle) that often occur when trying to connect to multiple Microsoft services.

<!-- badges-start -->
![GitHub top language](https://img.shields.io/github/languages/top/SamErde/DLLPickle)
[![Codacy Badge](https://app.codacy.com/project/badge/Grade/ae92f0d929de494690e712b68fb3b52c)](https://app.codacy.com/gh/SamErde/DLLPickle/dashboard?utm_source=gh&utm_medium=referral&utm_content=&utm_campaign=Badge_grade)
[![PRs Welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg?style=flat-square)](http://makeapullrequest.com)
[![PowerShell Gallery Version](https://img.shields.io/powershellgallery/v/DLLPickle?include_prereleases)](https://powershellgallery.com/packages/DLLPickle)
<!-- badges-end -->

<!-- markdownlint-disable MD033 -->
<img src="https://raw.githubusercontent.com/SamErde/DLLPickle/main/assets/dllpickle.png" alt="A stressed pickle trying to explain the problem in their code to a rubber duck." width="400" />

## Getting started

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

### Choose a command

[Compare installed files, inspect a running session and migrate scripts from 2.4.0](Command-Guide.md).
The guide uses unreleased main and explains when to skip preload.

### Install Gallery 2.4.0

Use PowerShell Core 7.4 or later. [Version 2.4.0](https://www.powershellgallery.com/packages/DLLPickle/2.4.0) includes only `bin/net8.0`, even when run on a newer host.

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
[Get-DPModuleDll](DLLPickle/Get-DPModuleDll.md) in a separate session with the
development module imported. Gallery 2.4.0 does not include it.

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

To search more broadly on unreleased main, run
[Find-DLLInPSModulePath](DLLPickle/Find-DLLInPSModulePath.md) with
`-FileName Microsoft.Identity.Client.dll`. This searches by filename alone.
For the development contract, use the command reference or inline
`Get-Help Find-DLLInPSModulePath -Full` from the source module.
The older MAML and help downloads are historical.

Use [Check module locations](Troubleshooting.md#check-module-locations) to compare the affected session. On Gallery 2.4.0, `Test-DPLibraryConflict -Verbose` can return nothing when rules are unavailable. On unreleased main [Find-DPModuleConflict](DLLPickle/Find-DPModuleConflict.md) reports catalog errors and returns matching rules without warnings unless you use `-Warn`. The shipped list covers only #174. An empty result cannot rule out #343.

[Optional preload commands](Troubleshooting.md#optional-preload-commands) include
`Import-DPLibrary` and `Import-DPBaseProfile`. In 2.4.0 the profile can continue
importing modules after a failed preload row. On unreleased `main`,
`Import-DPModuleProfile` replaces the old profile without an alias. It stops on
failed preload, imports globally and reports hidden exports. Use `-WhatIf` on either
unreleased import to preview the operation. See the
[next major version migration guidance](DLLPickle/Import-DPModuleProfile.md#description).
A newer MSAL version starts review and testing. Publication depends on the
[release gates](Architecture.md).

### Development builds

Unreleased `main` matches the exact PowerShell minor and CLR major (7.4/8, 7.5/9, 7.6/10). Preload rejects mismatches and undeclared lines including 7.7. The proposed 3.0.0 changes still require qualification and release approval. Loader mappings and CI pins alone cannot establish current Microsoft support.

## Inspect assemblies after imports

If the development command [Get-DPLoadedAssembly](DLLPickle/Get-DPLoadedAssembly.md)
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

### Which files did the package list?

On unreleased main, run
[Find-DPPackageFileEntry](DLLPickle/Find-DPPackageFileEntry.md)
with `-FileName Microsoft.Identity.Client.dll` to list every recorded path.
A package can list multiple copies or omit its file list entirely.
The recorded location can be a shared root.
[Verify the version directory](DLLPickle/Find-DPPackageFileEntry.md#check-one-installation)
before searching with `Find-DLLInPSModulePath -Path` and `-FileName`.
The deprecated `Get-ModulesWithDependency` summarizes the first match per resource.

## Documentation

- [Getting started](index.md#getting-started)
- [Troubleshooting and recovery](Troubleshooting.md)
- [Command reference](DLLPickle.md)
- [Deep Dive](Deep-Dive.md)
- [Architecture and release procedure](Architecture.md)
- [Dependency policy](DEPENDENCIES.md)
- [Development profiles and lifecycle snapshot](generated/Support-Matrix.md)
- [Compatibility evidence](generated/Compatibility-Evidence.md)
- [Changelog](https://github.com/SamErde/DLLPickle/blob/main/CHANGELOG.md)
- [Contributing](https://github.com/SamErde/DLLPickle/blob/main/.github/CONTRIBUTING.md)
- [Security policy](https://github.com/SamErde/DLLPickle/blob/main/SECURITY.md)

## Tracked Libraries

MSAL Latest Version: [![NuGet](https://img.shields.io/nuget/v/microsoft.identity.client.svg?style=flat-square&label=nuget&colorB=00b200)](https://www.nuget.org/packages/Microsoft.Identity.Client/)
