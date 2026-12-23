---
document type: cmdlet
external help file: DLLPickle-Help.xml
HelpUri: ''
Locale: en-US
Module Name: DLLPickle
ms.date: 02/13/2026
PlatyPS schema version: 2024-05-01
title: Import-DPLibrary
---

## Import-DPLibrary

## SYNOPSIS

Import DLLPickle dependency libraries.

## SYNTAX

### __AllParameterSets

```PowerShell
Import-DPLibrary [-ShowLoaderExceptions] [-SuppressLogo] [-WhatIf] [-Confirm] [<CommonParameters>]
```

## DESCRIPTION

On unreleased main, run `Import-DPLibrary -WhatIf -Verbose` to see planned native
PATH additions and DLL loads, exclusions and runtime provision. `-Confirm` prompts
once. Preview and refusal return no rows and do not load candidates or consume
warnings. Preview and refusal also leave the optional update check unused.

On main, `CheckForUpdates` defaults to false. With checks enabled, the first
approved preload through either command attempts one check after loading.
DLLPickle looks for the highest discoverable installed version, which can
differ from the loaded copy. If it can identify that version, it queries
PowerShell Gallery with GitHub releases as a fallback. Failed discovery or
lookup consumes the attempt for that module instance. Nothing is installed.
Reference inspection uses metadata only. When metadata cannot be read, verbose
output identifies incomplete edges and ordering uses the remaining information.

On unreleased main, `Import-DPLibrary` checks known combinations already loaded at the end of preload.
Automatic checks share one warning attempt per rule ID until DLLPickle reloads. Use Find-DPModuleConflict after later imports.

**Correction to `Get-Help Import-DPLibrary -Full` in Gallery and GitHub
2.4.0.** Despite the help text, preload does not fetch
the latest dependencies or guarantee backward compatibility or freedom from
version conflicts. It attempts only eligible files in the local bundle.

Importing DLLPickle exposes commands on PowerShell Core 7.4 or later.
Gallery 2.4.0 can check for updates on import. Unreleased main skips the
import-time check. Preload is a separate step. Run
`Import-DPLibrary` in a fresh process before importing service modules.

Gallery and GitHub 2.4.0 use only `bin/net8.0`. Unreleased `main` selects `net8.0`,
`net9.0` or `net10.0` for PowerShell 7.4 / CLR 8, 7.5 / CLR 9 or 7.6 / CLR 10
respectively. It rejects mismatches and unknown lines including 7.7. See
[recovery steps](../Troubleshooting.md) before reinstalling.

On unreleased main, a configuration read or validation failure stops preload
before loading any libraries. See [configuration recovery](../Troubleshooting.md#configuration-recovery).

The loader excludes native runtime files and configured `SkipLibraries`
from the managed DLL list. Main also filters files designated as host-provided
for the platform. Skipped files have no result row. The loader orders files
by local dependency metadata, appends unresolved entries alphabetically and
allows five total attempts for type load failures. If `SkipLibraries` excludes
every eligible file, adjust the setting before retrying.

## EXAMPLES

### EXAMPLE 1

```powershell
Get-DPConfig -ErrorAction Stop | ConvertTo-Json
```

Check the effective preferences first. Stop if you see an unexpected
exclusion or a configuration error.

### EXAMPLE 2

```powershell
$results = @(Import-DPLibrary -SuppressLogo -ShowLoaderExceptions -ErrorAction Stop)
$results | Select-Object DLLName, AssemblyVersion, Status, Error
```

Inspect the rows before importing service modules. A missing bundle or
excluding every DLL can cause an error before any rows appear. Even with
`-ErrorAction Stop`, a load failure can appear as a `Failed` row. Stop and
investigate errors, failed rows or missing expected results.

## PARAMETERS

### -ShowLoaderExceptions

Show additional loader exception details when available. Use `-Verbose`
to see initial retry diagnostics.

```yaml
Type: System.Management.Automation.SwitchParameter
DefaultValue: False
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: Named
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -SuppressLogo

Suppress the display of the module logo during execution.

```yaml
Type: System.Management.Automation.SwitchParameter
DefaultValue: False
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: Named
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### CommonParameters

This cmdlet supports the common parameters: -Debug, -ErrorAction, -ErrorVariable,
-InformationAction, -InformationVariable, -OutBuffer, -OutVariable, -PipelineVariable,
-ProgressAction, -Verbose, -WarningAction, and -WarningVariable. For more information, see
[about_CommonParameters](https://go.microsoft.com/fwlink/?LinkID=113216).

## INPUTS

None. You cannot pipe objects to this cmdlet.

## OUTPUTS

### System.Management.Automation.PSCustomObject

Preload result rows include the following fields.

- DLLName: The name of the DLL file
- AssemblyName: The assembly name
- AssemblyVersion: The reported assembly version, which can be null on failure
- Status: See the outcomes below
- Error: Failure message, if any

On unreleased `main`, `Path` is the selected bundle file. The loaded assembly may
come from another location. `LoadContext` reports the observed default context.
`AttemptCount` counts explicit loader calls. Inspect `ErrorId` and `LoaderExceptions`
on failed rows even when you omit `-ShowLoaderExceptions`.

| Status | Meaning on unreleased main |
| --- | --- |
| Already Loaded | A compatible assembly was in the default context at entry. |
| Imported | It appeared there during this call. An indirect load can have zero attempts. |
| Runtime Provided | DLLPickle selected a compatible runtime file without observing a load. |
| Failed | Preload failed for this file. Inspect the error and loader exceptions. |

For the next major version, add `Runtime Provided` to any list of accepted statuses.
Gallery 2.4.0 can report this case as `Already Loaded`. A successful result cannot
guarantee usable types or prevent a later conflict. See
[profile errors](Import-DPModuleProfile.md#description)
for the separate behavior of ordered service imports. Retry in a new process.

## NOTES

Use `Import-DPLibrary -SuppressLogo -ShowLoaderExceptions -Verbose` to view
dependency resolution details.

Keep DLLPickle updated so dependency ordering and local assembly resolution
improvements are available.

`SkipLibraries` applies only to bundled files during preload. It cannot remove
a loaded assembly or control other modules. See [Troubleshooting](../Troubleshooting.md).

## RELATED LINKS

[Get-DPConfig](Get-DPConfig.md)

[Set-DPConfig](Set-DPConfig.md)

[Find-DLLInPSModulePath](Find-DLLInPSModulePath.md)

[Get-ModulesWithDependency](Get-ModulesWithDependency.md)
