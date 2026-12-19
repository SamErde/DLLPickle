---
document type: cmdlet
external help file: DLLPickle-Help.xml
HelpUri: ''
Locale: en-US
Module Name: DLLPickle
ms.date: 01/12/2026
PlatyPS schema version: 2024-05-01
title: Get-ModulesWithDependency
---

## Get-ModulesWithDependency

## SYNOPSIS

Finds installed PowerShell modules that have a common file dependency.

## SYNTAX

### __AllParameterSets

```powershell
Get-ModulesWithDependency [-FileName] <string> [<CommonParameters>]
```

## ALIASES

None.

## DESCRIPTION

Requires PSResourceGet. Results depend on `Get-InstalledPSResource` and its `AdditionalMetadata.FileList` entries. Missing or incomplete metadata can omit modules. Use [Find-DLLInPSModulePath](Find-DLLInPSModulePath.md) to search files directly.

## EXAMPLES

### EXAMPLE 1

```powershell
Get-ModulesWithDependency -FileName 'Microsoft.Identity.Client.dll' | Format-Table Name,Version,DependencyPath,DependencyVersion
```

This will format the output to show the module name, version, dependency path, and dependency version in a table.

### EXAMPLE 2

```powershell
Get-ModulesWithDependency -FileName 'Microsoft.Identity.Client.dll'
```

This will return an array of PSResourceInfo objects for modules with the specified dependency.

## PARAMETERS

### -FileName

The name of the file dependency to search for in the module's manifest file list.

```yaml
Type: System.String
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

### CommonParameters

This cmdlet supports the common parameters: -Debug, -ErrorAction, -ErrorVariable,
-InformationAction, -InformationVariable, -OutBuffer, -OutVariable, -PipelineVariable,
-ProgressAction, -Verbose, -WarningAction, and -WarningVariable. For more information, see
[about_CommonParameters](https://go.microsoft.com/fwlink/?LinkID=113216).

## INPUTS

### System.String

The dependency filename to search for, such as `Microsoft.Identity.Client.dll`.

## OUTPUTS

### Microsoft.PowerShell.PSResourceGet.UtilClasses.PSResourceInfo[]

An array of PSResourceInfo objects

Each object includes added `DependencyPath` and `DependencyVersion` properties
for the matched file.

## NOTES

## RELATED LINKS

[Find-DLLInPSModulePath](Find-DLLInPSModulePath.md)

[Get-ModuleImportCandidate](Get-ModuleImportCandidate.md)

[Get-ModulesWithVersionSortedIdentityClient](Get-ModulesWithVersionSortedIdentityClient.md)
