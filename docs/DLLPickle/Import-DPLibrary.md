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

Importing DLLPickle exposes commands on PowerShell Core 7.4 or later. Run
`Import-DPLibrary` in a fresh session before importing service modules.

Gallery 2.4.0 uses only `bin/net8.0`. Unreleased `main` selects `net8.0`,
`net9.0` or `net10.0` for PowerShell 7.4 / CLR 8, 7.5 / CLR 9 or 7.6 / CLR 10
respectively. It rejects mismatches and unknown lines including 7.7. See
[recovery steps](../Troubleshooting.md) before reinstalling.

Import-DPLibrary uses dependency-graph-based load ordering and retry logic to
reduce transient assembly load failures. This approach derives dependency-first
ordering from local assembly metadata and appends unresolved graph nodes
deterministically in alphabetical order.

If an assembly still fails due to unresolved transitive dependencies or platform limitations,
Import-DPLibrary retries the failed assembly set and returns detailed diagnostics for
assemblies that remain unresolved.

## EXAMPLES

### EXAMPLE 1

```powershell
Import-DPLibrary
```

Attempts to preload the selected dependencies. Inspect the result for failed rows.

### EXAMPLE 2

```powershell
Import-DPLibrary -ShowLoaderExceptions
```

Imports DLLs and displays detailed diagnostic information for any failures.

## PARAMETERS

### -ShowLoaderExceptions

Display detailed loader exception information when an assembly fails to load.
This is useful for diagnosing why specific types within an assembly cannot be loaded.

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

Returns information about each imported DLL including:

- DLLName: The name of the DLL file
- AssemblyName: The assembly name
- AssemblyVersion: The version of the assembly
- Status: Import status (Imported, Already Loaded, or Failed)
- Error: Error message if the import failed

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
