---
document type: cmdlet
external help file: DLLPickle-Help.xml
HelpUri: ''
Locale: en-US
Module Name: DLLPickle
ms.date: 01/12/2026
PlatyPS schema version: 2024-05-01
title: Get-ModuleImportCandidate
---

## Get-ModuleImportCandidate

## SYNOPSIS

Estimates the import candidate for a given module name.

## SYNTAX

### __AllParameterSets

```powershell
Get-ModuleImportCandidate [-Name] <string[]> [[-Scope] <string>] [<CommonParameters>]
```

## ALIASES

None.

## DESCRIPTION

Searches PSModulePath in order and looks up available versions by module name.
Duplicate installations can affect the result. Verify the actual loaded copy with
`Get-Module -Name Pester | Select-Object Version, Path` for the Pester example.

## EXAMPLES

### EXAMPLE 1

```powershell
Get-ModuleImportCandidate -Name "Pester"
```

Estimates the Pester import candidate across module paths.

### EXAMPLE 2

```powershell
Get-ModuleImportCandidate -Name "PSReadLine" -Scope CurrentUser |
    Select-Object Name, Version, Path
```

Starts with current-user directories. Check `Path` because the same version
can also appear in an all-users installation.

### EXAMPLE 3

```powershell
"Pester", "PSReadLine" | Get-ModuleImportCandidate
```

Checks multiple names from the pipeline.

## PARAMETERS

### -Name

The name or array of names of the module to check.

```yaml
Type: System.String[]
DefaultValue: ''
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: 0
  IsRequired: true
  ValueFromPipeline: true
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -Scope

Filters the initial directory search to CurrentUser, AllUsers or Any (default).
The subsequent name lookup searches all available copies. The reported scope
describes the initial root and can differ from a returned module's location.
Use `Path` to verify each result.

```yaml
Type: System.String
DefaultValue: Any
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: 1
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

### System.String[]

Module names supplied through the `Name` parameter or from the pipeline.

## OUTPUTS

### A full [System.Management.Automation.PSModuleInfo] object with a Scope and custom type name (DLLPickle.ModuleImportCandidate) added

The effective module candidate that Import-Module would load for each requested
name, plus an added `Scope` property.

### System.Management.Automation.PSObject

Equivalent to a decorated `PSModuleInfo` object for output formatting and
downstream pipeline use.

## NOTES

## RELATED LINKS

[Get-ModulesWithVersionSortedIdentityClient](Get-ModulesWithVersionSortedIdentityClient.md)

[Get-ModulesWithDependency](Get-ModulesWithDependency.md)

[Find-DLLInPSModulePath](Find-DLLInPSModulePath.md)
