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

On unreleased main, each distinct name selects the highest available module
version in the first eligible `PSModulePath` root containing a usable installation.
Only absolute roots are considered. The module directory and optional version
directory must be real directories under that root. Linked installations are
excluded. Missing or unusable candidates produce a nonterminating error.
Use `-ErrorAction Stop` to stop on the first error.

In 2.4.0 a name lookup can return copies outside the chosen root. Check the
actual loaded copy with `Get-Module -Name Pester | Select-Object Version, Path`.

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

Restricts the estimate to known current-user roots on unreleased main.

### EXAMPLE 3

```powershell
"Pester", "PSReadLine" | Get-ModuleImportCandidate
```

Checks multiple names from the pipeline.

## PARAMETERS

### -Name

Literal module names as an array or strings from the pipeline.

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

On unreleased main, `CurrentUser` and `AllUsers` restrict selection to known
per-user and shared module roots respectively. The default `Any` also searches
custom roots classified as `Unknown`. Check `ModuleBase` to identify the installation.
Directory names in a search root must match the known path's case, even on
case-insensitive volumes. A case difference makes the scope `Unknown`.
Windows drive-letter case is ignored.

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
AcceptedValues:
- CurrentUser
- AllUsers
- Any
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

### System.Management.Automation.PSModuleInfo

Each estimate has an added `Scope` property and the type name
`DLLPickle.ModuleImportCandidate`. The default view shows name, module version,
scope and module base on unreleased main.

## NOTES

## RELATED LINKS

[Get-DPModuleDll](Get-DPModuleDll.md)

[Get-ModulesWithVersionSortedIdentityClient](Get-ModulesWithVersionSortedIdentityClient.md)

[Get-ModulesWithDependency](Get-ModulesWithDependency.md)

[Find-DLLInPSModulePath](Find-DLLInPSModulePath.md)
