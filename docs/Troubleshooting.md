---
post_title: Troubleshooting DLLPickle assembly conflicts
author1: Sam Erde
post_slug: troubleshooting-dllpickle-assembly-conflicts
microsoft_alias: n/a
featured_image: n/a
categories: [documentation]
tags: [powershell, troubleshooting, testing]
ai_note: AI-assisted draft
summary: How to collect DLLPickle issue reproduction diagnostics for assembly conflict reports.
post_date: 2026-05-06
---

## Troubleshooting assembly conflicts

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
| `Connect-PnPOnline -Interactive` ends PowerShell with `Stack overflow.` after DLLPickle preload with PnP.PowerShell 3.4.x | Skip DLLPickle preload for that combination. [PnP.PowerShell 3.5.0](https://github.com/pnp/powershell/releases/tag/v3.5.0) addresses a resolver loop when an older `Microsoft.Identity.Client` is already loaded. The interactive outcome in [#312](https://github.com/SamErde/DLLPickle/issues/312) remains unconfirmed on 3.5.0. |
| “Assembly with same name is already loaded” when importing `Microsoft.Graph.Authentication` in VS Code | [Identify the session that failed](#graph-import-errors-in-vs-code). |
| Different versions, another import order or an unfamiliar error | Record the failing command, exact error, PowerShell and module versions, and load order. Leave that session intact and inspect installed copies separately. |

DLLPickle includes an issue reproduction test harness for collecting
repeatable diagnostics when Microsoft service modules load conflicting
assemblies. The default tests use synthetic modules and do not require service
credentials, VS Code, Azure Automation, or PSGallery module installation.

## Configuration recovery

On unreleased main, `DPConfigReadFailed` stops a partial update and prevents
preload. The source module skips its automatic update lookup and keeps
configuration commands available. Use `Get-DPConfig -ErrorAction Stop` to
avoid mistaking fallback defaults for saved preferences.

Back up `DLLPickle/config.json` under your roaming ApplicationData folder
on Windows. On Linux and macOS the base directory is an absolute
`$XDG_CONFIG_HOME`, or `$HOME/.config` for an unset, empty or relative value.
Use an absolute path without backslashes on Unix. PowerShell can interpret a
literal backslash as a separator and select a different profile. DLLPickle
reports a read error and refuses to save through an ambiguous path.

On macOS, Gallery 2.4.0 uses `~/Library/Application Support/DLLPickle/config.json`
on .NET 8 and later. Without a valid override, unreleased main reads that
file only if the new file is missing. A partial save writes the new file
and leaves the old one intact. Repair an invalid file at the path reported
by the read error, or use `-Reset` to start over at the new path.

**Before importing on macOS with an absolute override**, check
`$XDG_CONFIG_HOME/DLLPickle/config.json`. That profile ignores the legacy
file, including its update opt-out and exclusions. To retain those settings,
create the destination directories privately (mode `0700` for new directories)
and copy the legacy file there with its permissions before the first import.
If a destination file exists, back it up and reconcile the settings instead
of overwriting it. Verify the saved preferences before preload.

Use a trusted per-user directory that other users cannot modify or redirect.
If a Windows audit policy applies explicit rules to this file, ask your
administrator to handle changes. The setter can lose those rules on replacement.
On Windows, check for named streams, attributes other than Normal or Archive,
or ownership and access rules that the temporary file cannot match. To start
over, first verify that a new file will meet your security requirements and
move the original to a secure backup location that preserves its metadata.
On Linux, replacing a file requires GNU `cp` at `/usr/bin/cp` or `/bin/cp`.
If the file is unreadable, restore read access or move it to a secure backup
location before retrying `-Reset`. On macOS, check for extended access rules
on the file or inherited from the directory. The setter refuses to discard them.

For example, preview a reset, then save it with both flags disabled.

```powershell
Set-DPConfig -Reset -ShowLogo $false -CheckForUpdates $false -WhatIf
Set-DPConfig -Reset -ShowLogo $false -CheckForUpdates $false -PassThru
Get-DPConfig -ErrorAction Stop | ConvertTo-Json
```

Reapply any required exclusions before preload. Use literal DLL filenames.
See [Set-DPConfig](DLLPickle/Set-DPConfig.md) for the differences in 2.4.0.

## Supported runtime (and Windows PowerShell 5.1)

Gallery 2.4.0 and the development module require PowerShell Core 7.4 or later.
Gallery 2.4.0 can check for updates on import. Unreleased main exposes commands
without an update check. It doesn't preload the bundle.

Outside the #343 retry, compare installed DLLPickle paths with any copy already loaded in the session you're investigating. The loaded list is empty if DLLPickle isn't imported.

```powershell
'Available copies'
Get-Module DLLPickle -ListAvailable | Format-List Version, Path
'Loaded copies'
Get-Module DLLPickle | Format-List Version, Path, ModuleBase
$PSVersionTable.PSVersion
[Environment]::Version
```

- Gallery 2.4.0 always uses `bin/net8.0`. Missing `net9.0` and `net10.0` directories are expected.
- On unreleased `main`, preload requires an exact PowerShell minor and CLR major from the [development matrix](generated/Support-Matrix.md). Its lifecycle column is historical. See [Architecture](Architecture.md) §1.2 for release constraints.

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

### Check module locations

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

To check other directories with the **unreleased development module**, use
[Find-DLLInPSModulePath](DLLPickle/Find-DLLInPSModulePath.md). Compare each
`FullName` and `FileVersion`. A filename-only search no longer assumes a
Microsoft Identity product. Pass `-ProductName 'Microsoft Identity'` as well
to keep the earlier combined filter. With `-NewestVersion`, inspect every
path tied for the highest numeric version.

For a Windows PowerShell installation outside `PSModulePath`, supply an existing root directly. For example, on Windows check the current user's Documents folder.

```powershell
$root = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell/Modules'
if (Test-Path -LiteralPath $root -PathType Container) {
    Find-DLLInPSModulePath -Path $root -FileName Microsoft.Identity.Client.dll
}
```

On unreleased main, use
[Find-DPPackageFileEntry](DLLPickle/Find-DPPackageFileEntry.md)
with `-FileName Microsoft.Identity.Client.dll -Verbose` to see recorded
paths and identify missing lists. A retrieval error stops the search.
An empty result cannot rule out a file on disk. A shared `Modules` root
can contain other versions. [Verify the version directory](DLLPickle/Find-DPPackageFileEntry.md#check-one-installation)
and search it with `Find-DLLInPSModulePath -Path $moduleBase -FileName Microsoft.Identity.Client.dll`
using its actual path for `$moduleBase`. Alternatively, pipe a matching
`PSModuleInfo` to `Get-DPModuleDll -FileName Microsoft.Identity.Client.dll`. An import candidate may be elsewhere.
The deprecated `Get-ModulesWithDependency` checks only the first listed
match. A missing file or missing numeric file version produces an error and a null version.

**In the affected session**, outside the #343 retry, see what's already loaded. Substitute your module names as needed.

```powershell
Get-Module -Name Microsoft.Graph.Authentication, ExchangeOnlineManagement, Az.Storage |
    Format-List Name, Version, Path
```

Compare these paths with the candidates. They identify loaded modules but cannot tell you which DLL a command used. If DLLPickle is already loaded, use `Test-DPLibraryConflict -Verbose` on Gallery 2.4.0 or [Find-DPModuleConflict](DLLPickle/Find-DPModuleConflict.md) on unreleased main. Add `-Warn` to the new command for advice. Don't import anything just to trigger a warning.

The default list in 2.4.0 and unreleased `main` covers only #174. It cannot rule out #343.

- **A #174 conflict warning** means both Az.Storage and ExchangeOnlineManagement appear in the loaded module list. The check doesn't compare versions or reproduce the failure. For the documented OData error, separate the workloads.
- **If the command returns no entries, compatibility is still unknown.** A module may be absent or the list may omit your case. In 2.4.0 a missing or malformed file can also leave no entries. Check verbose messages. On unreleased main both manual commands report invalid catalogs as errors. Use `-ErrorAction Stop` to distinguish failure from a valid empty report. Keep the original error for diagnosis.

### Optional preload commands

Skip both commands for the [#343 workaround](https://github.com/SamErde/DLLPickle/issues/343#issuecomment-7922670409). Preload can introduce a conflict. Reserve it for a workload that fails without preload, succeeds with it and passes the other checks for those exact versions. In a fresh `pwsh -NoProfile` process, before any service modules, import DLLPickle with `Import-Module DLLPickle -RequiredVersion 2.4.0 -ErrorAction Stop`. If import succeeds, choose one option.

- `Import-DPLibrary` attempts to load the bundled dependencies. Add `-ShowLoaderExceptions -Verbose` for details. Check the rows before importing service modules.
- `Import-DPBaseProfile` calls `Import-DPLibrary` itself. By default it then imports ExchangeOnlineManagement, MicrosoftTeams, Microsoft.Graph.Authentication and Az.Accounts in that order. **Version 2.4.0 can continue importing modules after a failed preload row.**

**Breaking change on unreleased `main` for the next major version.**
[Import-DPModuleProfile](DLLPickle/Import-DPModuleProfile.md#description) replaces
`Import-DPBaseProfile` without an alias. Preview with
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

## Run the safe issue repro tests

The safe repro task prepares the built module output and runs integration tests
while excluding tests tagged `LiveRepro`.

```powershell
pwsh -NoProfile -NonInteractive -File ./tools/Invoke-DLLPickleBuild.ps1 -Task IssueReproTest
```

The tests write Pester output under `artifacts\testOutput`. Individual
scenario tests also return structured JSON in temporary paths while they run.

## Run live repro tests

Live repro tests are skipped unless the `DLLPICKLE_RUN_LIVE_REPRO` environment
variable is set to `1`.

```powershell
$env:DLLPICKLE_RUN_LIVE_REPRO = '1'
pwsh -NoProfile -NonInteractive -File ./tools/Invoke-DLLPickleBuild.ps1 -Task IssueReproTest
Remove-Item Env:\DLLPICKLE_RUN_LIVE_REPRO -ErrorAction SilentlyContinue
```

Live tests may import installed copies of modules such as
ExchangeOnlineManagement, Microsoft.Graph.Authentication, Az.Storage, and
PowerShellEditorServices.Commands. They are intended for maintainer-controlled
diagnostics because they depend on the local host, installed module versions,
and optional service authentication.

## Graph import errors in VS Code

For [#169](https://github.com/SamErde/DLLPickle/issues/169), distinguish a
PowerShell session in VS Code’s ordinary integrated terminal, the PowerShell
extension’s console and a standalone shell such as PowerShell in Windows
Terminal. If you already know, note which session failed, whether it was new
or reused, which startup profiles ran, exact PowerShell and module versions,
and the import order. Mention any explicit preload separately. No need to reproduce
the error or sign in. Keep logs, paths, account details and secrets private.

**For maintainers**

The `IssueReproTest-Live` shell task enables live tests in the integration
suite. The #169 probe starts a fresh `pwsh -NoProfile` process. It imports
`PowerShellEditorServices.Commands` only if it finds the module. It then
imports the development build of DLLPickle, explicitly calls
`Import-DPLibrary` and imports `Microsoft.Graph.Authentication`.

A pass means no step threw an error. The probe can pass without
the editor module or with a failed preload result. It doesn’t compare
sessions, exercise extension startup, identify the source of the conflicting
assembly or test Graph sign-in.

## Compare two scenario results

When evaluating a fix, capture a baseline JSON result and a candidate JSON
result, then compare them with:

```powershell
. .\tests\Integration\Compare-DLLPickleScenarioResult.ps1
Compare-DLLPickleScenarioResult -BaselinePath .\before.json -CandidatePath .\after.json
```

The comparison shows changed step outcomes and final loaded assembly
differences by name, version, and location.

## Common loader errors

### `Unsupported PowerShell runtime` or `CLR mismatch`

On unreleased `main`, preload rejects undeclared lines (including 7.7) and CLR mismatches before loading the bundle. Check `$PSHOME` and `[Environment]::ProcessPath` alongside the versions above. Use a matching stock runtime within its support lifetime. Never copy or rename another framework directory to bypass this check.

### Missing binary directory

If Gallery 2.4.0 is missing `bin/net8.0`, reinstall that exact version from a fresh session and verify the loaded path again. Reinstalling 2.4.0 cannot supply a multitarget build.

```powershell
Install-PSResource -Name DLLPickle -Version 2.4.0 -Scope CurrentUser -Reinstall
```

For a development checkout, `Binary directory not found for target framework` indicates a missing selected payload. Follow the [build prerequisites](https://github.com/SamErde/DLLPickle/blob/main/.github/CONTRIBUTING.md), then run from the repository root in a fresh session. Import the prepared output only after the build succeeds.

```powershell
pwsh -NoProfile -NonInteractive -File ./tools/Invoke-DLLPickleBuild.ps1 -Task PrepareModuleOutput
if ($LASTEXITCODE -eq 0) {
    Import-Module ./module/DLLPickle/DLLPickle.psd1 -PassThru
}
```

## Current issue-specific findings

### Issue #156: Graph Authentication and ExchangeOnlineManagement

**After preload, Graph connects but `Connect-ExchangeOnline` fails with `0x80131040` for `Microsoft.Identity.Client`?** On Windows with DLLPickle 2.4.0, Microsoft.Graph.Authentication 2.41.2 and ExchangeOnlineManagement 3.11.1, try the [#343 workaround](https://github.com/SamErde/DLLPickle/issues/343#issuecomment-7922670409).

1. Start a new process with `pwsh -NoProfile`, even if you already removed the modules.
2. Skip DLLPickle entirely in that process, including `Import-Module DLLPickle`,
   `Import-DPLibrary`, `Import-DPBaseProfile`, its unreleased replacement
   `Import-DPModuleProfile` and any script that calls them.
3. In that same process, run `Connect-MgGraph` and then `Connect-ExchangeOnline` with your usual parameters.

The reporter connected to both services this way. The Windows checks covered assembly loading only. We haven't independently verified live sign-in or a fixed release. Keep any inspection in a different process.

The earlier [#156 report](https://github.com/SamErde/DLLPickle/issues/156#issuecomment-4180311015) included `Method not found` for `WithBroker` on Windows PowerShell. For that symptom, record the host, module paths, versions and import order. Use PowerShell Core 7.4 or later for [inspection](#check-module-locations).

In #343 the error names `Microsoft.Identity.Client`. DLLPickle 2.4.0 preloads MSAL 4.84.1 while ExchangeOnlineManagement 3.11.1 requests 4.90.0. The [optional base profile](#optional-preload-commands) also preloads and would change the retry.

### Connect-AzAccount and the Azure.Core load context

Earlier 2.0 builds preloaded `Azure.Core` into the default load context, which
broke `Connect-AzAccount` with:

```text
Method not found: 'System.Threading.Tasks.Task`1<Azure.Identity.AuthenticationRecord>
Azure.Identity.InteractiveBrowserCredential.AuthenticateAsync(Azure.Core.TokenRequestContext,
System.Threading.CancellationToken)'.
```

Az.Accounts 5.x isolates its Azure SDK stack in a private
`AssemblyLoadContext` (`AzSharedAssemblyLoadContext`). A preloaded `Azure.Core`
in the default context splits the identity of `Azure.Core.TokenRequestContext`
across the two load contexts, so Az's `InteractiveBrowserCredential` method
signature no longer matches its caller.

Gallery 2.4.0 and the development build exclude `Azure.Core` from the
preload bundle. This avoids that specific collision. Authentication can still
fail if other modules load conflicting Azure SDK assemblies. Reproduce in
`pwsh -NoProfile`, check import order and isolate Az authentication in a
separate process if needed. `SkipLibraries` cannot control another module's
assemblies or unload a resident copy.

### Issue #174: Az.Storage and ExchangeOnlineManagement OData

For [#174](https://github.com/SamErde/DLLPickle/issues/174), **run Az.Storage and ExchangeOnlineManagement (`Get-EXO*`) in separate PowerShell processes**. A separate runspace in the same process still shares the default assembly load context.

The June 2026 probe found that Az.Storage 9.6.1 loaded `Microsoft.OData.Core` 7.6.4 and ExchangeOnlineManagement 3.9.2 needed 7.22.0 in that context. Both import orders failed. OData remains excluded from preload. Check the assembly name as well as the error code. This case can also produce `0x80131040`.

`Import-DPLibrary` can warn about a pair already present when it finishes. It doesn't watch later imports. After imports, [check the session](#check-module-locations) for a name match. The #174 warning alone can't tell you whether your versions will fail.
