---
title: Choose a command and migrate from 2.4.0
post_title: Choose a command and migrate from 2.4.0
author1: OpenAI Codex
post_slug: Command-Guide
microsoft_alias: n/a
featured_image: n/a
categories: []
tags: [PowerShell, DLLPickle, troubleshooting, migration]
ai_note: Prepared with OpenAI Codex for maintainer review.
summary: Compare DLLs, inspect loaded assemblies and migrate scripts from 2.4.0.
post_date: 2026-12-23
---

**Using the [#343 workaround](Troubleshooting.md#troubleshooting-assembly-conflicts)?**
Start `pwsh -NoProfile` and skip DLLPickle entirely in that process, including
module import. The reporter connected without preload. Windows checks covered
assembly loading only. Keep inspection separate.

**Gallery 2.4.0** users can follow
[Inspect installed copies](index.md#inspect-installed-copies).
The examples below assume **unreleased main** is already imported. Neither
inventory nor preload establishes that sign-in will work.

## Before importing service modules

In a separate process, compare Az.Accounts and ExchangeOnlineManagement.
Start with PowerShell's inventory, then narrow it to likely imports.

```powershell
$names = 'Az.Accounts', 'ExchangeOnlineManagement'
$dll = 'Microsoft.Identity.Client.dll'
Get-Module -ListAvailable -Name $names | Format-List Name, Version, Path
Get-ModuleImportCandidate -Name $names -ErrorAction Stop |
    Format-List Name, Version, Scope, Path
Get-DPModuleDll -ModuleName $names -FileName $dll -ErrorAction Stop
```

[Get-ModuleImportCandidate](DLLPickle/Get-ModuleImportCandidate.md) estimates
the highest version **in the first eligible search root** for each name.
Check the path, especially for a custom root with `Unknown` scope. In 2.4.0
selection can cross root boundaries and a missing name produces a warning.
Main reports a nonterminating error by default and emits no placeholder.

[Get-DPModuleDll](DLLPickle/Get-DPModuleDll.md) shows each distinct matching
file in those candidates. Versions and paths below are **illustrative**.

```text
ModuleName               ModuleVersion FileVersion RelativePath
----------               ------------- ----------- ------------
Az.Accounts              1.0.0         6.10.0.0    lib/Microsoft.Identity.Client.dll
Az.Accounts              1.0.0         6.9.0.0     legacy/Microsoft.Identity.Client.dll
ExchangeOnlineManagement 2.0.0         6.9.0.0     netCore/Microsoft.Identity.Client.dll
```

Two rows for Az.Accounts mean two copies in one installation. Compare paths
before choosing a file to investigate. A blank file version means it was
unavailable or unparseable. Module, file, product and assembly versions can
all differ. The highest file version cannot tell you a safe import order.

To include older installations, pipe the actual module objects. Filter those
objects by `Path` first to inspect just one installation.

```powershell
Get-Module -ListAvailable -Name $names |
    Get-DPModuleDll -FileName $dll -ErrorAction Stop | Format-List *
```

### Look beyond the candidates

```powershell
Find-DLLInPSModulePath -FileName $dll
Find-DPPackageFileEntry -FileName $dll -Verbose -ErrorAction Stop
```

- [Find-DLLInPSModulePath](DLLPickle/Find-DLLInPSModulePath.md) searches disk.
  Main drops the implicit product filter when you supply a filename. Add
  `-ProductName 'Microsoft Identity'` to retain the 2.4.0 filter.
  With `-NewestVersion`, 2.4.0 picks one winner per `OriginalFilename`.
  Main keeps **all numeric ties** for the highest file version per actual
  filename across roots, ignoring case. It warns and omits groups without a
  usable version. Omit the switch to see those files.
- [Find-DPPackageFileEntry](DLLPickle/Find-DPPackageFileEntry.md) accepts exact
  leaf names as an array or pipeline strings. It returns each distinct recorded
  path per installation, including stale entries. Missing or empty PSResourceGet
  lists trigger one coverage warning. A listing proves neither file presence nor
  a dependency.
  [Verify the installation directory](DLLPickle/Find-DPPackageFileEntry.md#check-one-installation)
  before searching it.

## After imports

In the affected process, if the development commands are already available,
compare loaded module paths with your estimates.

```powershell
Get-Module -Name Az.Accounts, ExchangeOnlineManagement |
    Select-Object Name, Version, Path
Get-DPLoadedAssembly -Name Microsoft.Identity.Client | Format-List *
Find-DPModuleConflict -ErrorAction Stop |
    Format-List Modules, Assembly, Workaround
```

[Get-DPLoadedAssembly](DLLPickle/Get-DPLoadedAssembly.md) returns one row per
loaded instance. Compare `AssemblyVersion`, `Location` and `IsDefault`. Two
contexts can contain the same assembly name. The snapshot cannot identify
which instance a command used.

[Find-DPModuleConflict](DLLPickle/Find-DPModuleConflict.md) returns one object
per matching rule ID. Multiple rules can match the same loaded module names.
Read the full `Workaround` above. For rules requiring process isolation,
the default table shows only “Separate processes” as the recommendation.
The bundled [#174 rule](https://github.com/SamErde/DLLPickle/issues/174)
covers Az.Storage and ExchangeOnlineManagement with Microsoft.OData.Core.
It cannot diagnose this Az.Accounts/MSAL example or #343. A successful empty
result means only that no rule matched.

### Three deprecated commands on main

All three remain available throughout the first major release containing
their replacements. Removal could be considered in a later major release.

- [Get-ModulesWithVersionSortedIdentityClient](DLLPickle/Get-ModulesWithVersionSortedIdentityClient.md)
  takes a `-Name` array or objects piped by `Name`. Piped strings do not bind.
  Main resolves names again and reports the highest usable numeric MSAL
  `DLLVersion` per matching candidate. A missing candidate or a candidate with
  only unusable versions produces an error. When switching to `Get-DPModuleDll`,
  avoid importing once per file. **On 2.4.0**, pass one array only after
  verifying every candidate folder. Mixing missing and valid names can search
  the current directory, and text sorting can pick 6.9 over 6.10.
- [Get-ModulesWithDependency](DLLPickle/Get-ModulesWithDependency.md) in 2.4.0
  can match `OtherFoo.dll` for `Foo.dll` by substring. Its regex can miss the
  first entry and leave the resource without dependency fields. Main accepts
  one `-FileName` or pipeline strings and checks only the first exact leaf per
  resource per request. Expect fewer matches. Missing lists are silently
  skipped. Each resource gets `DependencyPath` and `DependencyVersion`, with
  an error and null version if verification fails. Use `Find-DPPackageFileEntry`
  for all recorded paths.
- [Test-DPLibraryConflict](DLLPickle/Test-DPLibraryConflict.md) warns before
  returning rule objects on each call. Both manual commands accept
  `-KnownConflictsPath`. The finder is quiet unless you add `-Warn`.
  Missing or malformed catalogs can look empty in 2.4.0. Main reports errors.
  Use `-ErrorAction Stop` to distinguish them from a successful empty result.

## Optional preload in a fresh process

Preload can introduce a conflict. Use it only for a workload you have verified
benefits from it with those exact versions. Start `pwsh -NoProfile`, load the
development module and leave service modules unloaded.

### Check preferences first

Gallery 2.4.0 can check for updates on import. Main defaults to off, but a
saved `true` still applies. To inspect and then **save an opt-out**, run the
following, stopping on any error.

```powershell
Get-DPConfig -ErrorAction Stop
Set-DPConfig -CheckForUpdates $false -PassThru -ErrorAction Stop
```

In 2.4.0 a bare setter is allowed and `-WhatIf -PassThru` can show unsaved
values. Main requires a preference or `-Reset`. Preview returns no row.
`-PassThru` returns settings after a successful save. Reset replaces the
whole file, including unknown keys, with defaults plus supplied preferences.
The defaults disable update checks, show the logo and skip no libraries.
Check [settings locations and macOS fallback](DLLPickle/Get-DPConfig.md#notes)
and [configuration recovery](Troubleshooting.md#configuration-recovery)
before [changing preferences](DLLPickle/Set-DPConfig.md).

### Choose one operation

Preview either option with `-WhatIf -Verbose`. Preview checks the runtime and
bundle and returns no rows. It cannot tell you whether the service modules
will import. Neither preview nor refusal consumes a check.
The first approved preload with checks enabled attempts an update lookup
after loading, once per module instance, even if the lookup fails.
Automatic conflict warnings share one attempt per rule ID until DLLPickle
reloads. Run the finder explicitly after later imports.

#### Dependencies only

[Import-DPLibrary](DLLPickle/Import-DPLibrary.md)
leaves service imports to you. Review the preview before running the next block.

```powershell
Import-DPLibrary -WhatIf -Verbose
```

```powershell
$rows = @(Import-DPLibrary -ErrorAction Stop)
$ok = 'Imported', 'Already Loaded', 'Runtime Provided'
$unexpected = @($rows | Where-Object { $_.Status -notin $ok })
if (!$rows.Count -or $unexpected.Count) {
    $unexpected | Select-Object DLLName, Status, Error, ErrorId
    throw 'Stop before importing service modules. Start a fresh process.'
}
```

Setup errors terminate. Even with `-ErrorAction Stop`, individual files can
still return `Failed` rows.
In 2.4.0, `Already Loaded` could reflect another context or a compatible
runtime file without an observed load. Main distinguishes three outcomes.

| Status | What it establishes |
| --- | --- |
| `Already Loaded` | The default context had a compatible assembly at entry. |
| `Imported` | It appeared there during this call, possibly indirectly. |
| `Runtime Provided` | Compatible runtime file without an observed load. |

#### Dependencies and ordered global imports

In 2.4.0, `Import-DPBaseProfile`
can continue to service imports after a failed preload summary. Call
`Import-DPLibrary` directly and inspect its rows first if you need control.
On main, replace the old name with
[Import-DPModuleProfile](DLLPickle/Import-DPModuleProfile.md).
There is no alias. The profile runs preload itself.

```powershell
$names = 'Az.Accounts', 'ExchangeOnlineManagement'
Import-DPModuleProfile -ModuleName $names -WhatIf -Verbose
```

If you accept the preview, inspect each row as it arrives so a terminating
error cannot interrupt an assignment and hide earlier results.

```powershell
Import-DPModuleProfile -ModuleName $names -ErrorAction Stop |
    ForEach-Object {
        $_ | Format-List Kind, Name, Status, Path, Error, ErrorId
        $_.PreloadResults | Format-List DLLName, Status, Error, ErrorId
        $_.CommandConflicts | ForEach-Object { "Hidden command $_" }
    }
```

- Setup can throw before a summary. The `DependencyPreload` summary now reports
  `Succeeded` instead of `Imported`. Failed, empty or invalid preload results
  produce a failed summary and terminate before service imports.
- Each attempted module gets a row. `ImportedWithConflicts` means some exports
  are hidden. Inspect `CommandConflicts` before using those names. Imports
  continue. `-Force` preserves `-NoClobber`.
- A failed import or detected command displacement stops later imports.
  Earlier changes can remain. After any failure, start a fresh process.
