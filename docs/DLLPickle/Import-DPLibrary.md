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
Import-DPLibrary [-ShowLoaderExceptions] [-SuppressLogo] [<CommonParameters>]
```

## DESCRIPTION

**Correction to `Get-Help Import-DPLibrary -Full` in Gallery and GitHub
2.4.0 and unreleased main.** Despite the help text, preload does not fetch
the latest dependencies or guarantee backward compatibility or freedom from
version conflicts. It attempts only eligible files in the local bundle.

Importing DLLPickle exposes commands on PowerShell Core 7.4 or later and
can check for a newer DLLPickle package. Preload is a separate step. Run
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
retries some load failures.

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
- Status: Import status (Imported, Already Loaded, or Failed)
- Error: Error message if the import failed

`Already Loaded` can mean the runtime provides a matching assembly.
Neither that status nor `Imported` proves a later module will use the
bundled copy or that all types will work. Some modules load private copies.
Run incompatible modules in separate PowerShell processes.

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
