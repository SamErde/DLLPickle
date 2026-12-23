---
external help file: DLLPickle-help.xml
Module Name: DLLPickle
online version:
schema: 2.0.0
title: Import-DPBaseProfile
---

## Synopsis

Imports DLLPickle libraries and the validated base Microsoft service modules.

## Syntax

```powershell
Import-DPBaseProfile [[-ModuleName] <String[]>] [-Force] [-ShowLoaderExceptions] [-SuppressLogo]
```

## Description

On unreleased main, `Import-DPBaseProfile` checks known combinations again after all requested imports succeed.
Automatic checks share one warning attempt per rule ID until DLLPickle reloads. Use Find-DPModuleConflict after later imports.

**Breaking change for the next major version.** Gallery 2.4.0 can continue importing
modules after a failed preload row. On unreleased `main`, a setup error stops the
profile unchanged, without a summary. Failed, empty or malformed results emit one
failed `DependencyPreload` summary and terminate before any service import.
To make your own decision about partial results, call [Import-DPLibrary](Import-DPLibrary.md)
directly and inspect each row, including the new `Runtime Provided` status.

A terminating error can interrupt assignment. Inspect the failed row in `catch`.
Start a fresh process before retrying. Assemblies, native search path changes and
earlier module imports can remain in the current process.

```powershell
try {
    Import-DPBaseProfile -SuppressLogo
} catch {
    if ($_.FullyQualifiedErrorId -like 'DPBaseProfilePreloadFailed,*') {
        $_.TargetObject.PreloadResults
    } elseif ($_.FullyQualifiedErrorId -like 'DPBaseProfileModuleImportFailed,*') {
        $_.Exception.Data['DLLPickle.FailedResult']
    }
    throw
}
```

`Import-DPBaseProfile` runs `Import-DPLibrary`, then imports the Microsoft
service modules used in the validated base profile:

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
Import-DPBaseProfile
```

Imports DLLPickle's dependency libraries and the validated base profile modules.

### Example 2

```powershell
Import-DPBaseProfile -Force -SuppressLogo
```

Re-imports the base profile modules and suppresses the DLLPickle logo.

## Parameters

### -ModuleName

The modules to import after DLLPickle preloads its dependency libraries.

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

## Outputs

### PSCustomObject

On unreleased `main`, the summary carries individual `PreloadResults`.
A successful summary is followed by one row per attempted service module.
A failed module row terminates the sequence. The error targets the module name.

## Related Links

- [Import-DPLibrary](Import-DPLibrary.md)
