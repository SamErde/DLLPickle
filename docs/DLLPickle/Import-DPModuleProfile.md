---
external help file: DLLPickle-help.xml
Module Name: DLLPickle
online version:
schema: 2.0.0
title: Import-DPModuleProfile
---

## Synopsis

Preloads dependencies and imports an ordered module list into the global session.

## Syntax

```powershell
Import-DPModuleProfile [[-ModuleName] <String[]>] [-Force] [-ShowLoaderExceptions] [-SuppressLogo] [-WhatIf] [-Confirm]
```

## Description

**Breaking change for the next major version.** Replace Gallery 2.4.0's
`Import-DPBaseProfile` explicitly. No alias or wrapper remains. Gallery 2.4.0
can continue after failed preload rows. On unreleased main, setup errors pass
through without a summary. Empty, failed or incomplete results stop the profile
before any module import.

Preview with `-WhatIf -Verbose` or approve the entire operation with `-Confirm`.
Preview validates the runtime and bundle and shows planned PATH additions, DLL
loads and ordered global imports. It does not run service module code or predict
dynamic exports. Preview and refusal return no rows. Neither operation
attempts an update check.

On main, `CheckForUpdates` defaults to false. With checks enabled, the first
approved preload through either command attempts one check after loading.
DLLPickle looks for the highest discoverable installed version, which can
differ from the loaded copy. If it can identify that version, it queries
PowerShell Gallery with GitHub releases as a fallback. Failed discovery or
lookup consumes the attempt for that module instance. Nothing is installed.

The profile uses global scope even when called from another module. Relative
paths are resolved before approval. A caller's local bindings may still shadow
global commands. To choose your own scope, collision handling or response to a
partial preload, use [Import-DPLibrary](Import-DPLibrary.md) independently.

`-NoClobber` preserves ordinary PowerShell bindings such as functions, cmdlets
and aliases. `-Force` requests a reload and keeps that protection. The module's
own initialization code still runs. It can change commands or PATH. PowerShell
can also hide executables and scripts on PATH during import.

After each import, the profile verifies the effective commands. It stops if an
existing winner changed unexpectedly or an incoming command hides a same-name
application or script found on PATH without a previous PowerShell winner.
Detection happens **after** import. There is no rollback. Start a fresh PowerShell
process after failure. Preview cannot predict module initialization effects.

Automatic catalog checks run after preload and after completing the import list.
They share one warning attempt per rule until DLLPickle reloads. These warnings
are independent of name collisions. Use [Find-DPModuleConflict](Find-DPModuleConflict.md)
to inspect loaded combinations later.

A terminating error can interrupt assignment. Inspect the failed row in `catch`.
Start a fresh process before retrying. Assemblies, native search path changes and
earlier module imports can remain in the current process.

```powershell
try {
    Import-DPModuleProfile -SuppressLogo
} catch {
    if ($_.FullyQualifiedErrorId -like 'DPBaseProfilePreloadFailed,*') {
        $_.TargetObject.PreloadResults
    } elseif ($_.FullyQualifiedErrorId -like 'DPBaseProfileModuleImportFailed,*') {
        $_.Exception.Data['DLLPickle.FailedResult']
    }
    throw
}
```

`Import-DPModuleProfile` uses the same preload operation as `Import-DPLibrary`. The
default order is unchanged. Live compatibility remains unverified.

1. `ExchangeOnlineManagement`
1. `MicrosoftTeams`
1. `Microsoft.Graph.Authentication`
1. `Az.Accounts`

`Az.Accounts` can load older Azure identity assemblies before Microsoft Graph
if imported first, which can reintroduce the
`UserProvidedTokenCredential.GetTokenAsync` type identity failure. The same
order is recommended for consistency.

`Connect-AzAccount` can still fail after Graph or Exchange has loaded its own
Azure.Identity assemblies. Isolate Az authentication in a separate process when
the full base profile must connect to all services.

## Examples

### Example 1

```powershell
Import-Module DLLPickle
Import-DPModuleProfile -WhatIf -Verbose
```

Review the planned operation without importing the requested modules.

### Example 2

```powershell
$rows = @(Import-DPModuleProfile -Force -SuppressLogo)
$rows[0].PreloadResults
$rows | Where-Object Kind -EQ Module | Select-Object Name, Version, Path, Status
$rows.CommandConflicts | ForEach-Object { Get-Command -Name $_ -ListImported }
```

Inspect the actual installations and the commands that won name collisions.

## Parameters

### -ModuleName

Supply ordered literal module names or paths. Blank entries, wildcards and
case-insensitive duplicates are rejected before preload.

```yaml
Type: String[]
Required: false
Position: 0
Default value: ExchangeOnlineManagement, MicrosoftTeams, Microsoft.Graph.Authentication, Az.Accounts
```

### -Force

Re-imports modules even if they are already loaded.

```yaml
Type: SwitchParameter
Required: false
Position: named
Default value: False
```

### -ShowLoaderExceptions

Displays detailed loader exception information from `Import-DPLibrary`.

```yaml
Type: SwitchParameter
Required: false
Position: named
Default value: False
```

### -SuppressLogo

Suppresses the DLLPickle logo during `Import-DPLibrary`.

```yaml
Type: SwitchParameter
Required: false
Position: named
Default value: False
```

### -WhatIf

Show the planned actions without performing them.

### -Confirm

Prompt once before making changes.

## Outputs

### PSCustomObject

The first row has `Kind` of `DependencyPreload`, `Name` of `DLLPickle`, a
`Succeeded` or `Failed` status and individual `PreloadResults`. Each attempted
module has a `Module` row with the requested name, version string and actual
path when known. `Scope` is the requested global scope. `Imported` means all
exports are available or there are no exports. `ImportedWithConflicts` lists
hidden names in the `CommandConflicts` string array, even if all are hidden.
The profile continues after collisions.

`Failed` stops the sequence. Inspect `Error` and `ErrorId`. Both terminating
profile errors provide the failed row in `$_.Exception.Data['DLLPickle.FailedResult']`.
The preload error targets the summary and the module error targets the requested
name. Earlier session changes are retained.

## Related Links

- [Import-DPLibrary](Import-DPLibrary.md)
