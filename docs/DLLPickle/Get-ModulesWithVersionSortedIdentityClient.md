---
document type: cmdlet
external help file: DLLPickle-Help.xml
HelpUri: ''
Locale: en-US
Module Name: DLLPickle
ms.date: 01/12/2026
PlatyPS schema version: 2024-05-01
title: Get-ModulesWithVersionSortedIdentityClient
---

## Get-ModulesWithVersionSortedIdentityClient

## SYNOPSIS

Lists modules by the version of Microsoft.Identity.Client.dll they bundle.

## SYNTAX

### __AllParameterSets

```powershell
Get-ModulesWithVersionSortedIdentityClient [[-Name] <string[]>] [<CommonParameters>]
```

## ALIASES

None.

## DESCRIPTION

Checks module import candidates for `Microsoft.Identity.Client.dll` (MSAL).
Before comparing modules, confirm that `Get-ModuleImportCandidate` finds each
name. Pass the confirmed names together in one `-Name` array. If the array
mixes installed and missing modules, the command can recursively search the
current directory and return an unnamed row for an unrelated DLL.

## EXAMPLES

### EXAMPLE 1

```powershell
Get-ModulesWithVersionSortedIdentityClient -Name 'Az.Accounts','ExchangeOnlineManagement'
```

Lists matching candidates by DLL file version, highest first.

### EXAMPLE 2

```powershell
$pair = @(
    [pscustomobject]@{ Name = 'Az.Accounts' }
    [pscustomobject]@{ Name = 'ExchangeOnlineManagement' }
)
Get-ModulesWithVersionSortedIdentityClient -Name $pair.Name
```

Collects both names from the objects and compares them in one call. Both
examples return two rows when each module has one candidate containing MSAL.

## PARAMETERS

### -Name

One or more module names to compare.

```yaml
Type: System.String[]
DefaultValue: ''
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: 0
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: true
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

### System.Object

A single object can bind to `-Name` through its `Name` property. Plain strings
do not bind from the pipeline.

**Avoid multiple pipeline records** in 2.4.0 (Gallery and GitHub) and unreleased
main. When you pipe two matching objects, the command emits the first result
and then raises an `Add` error on the second. With default error handling it can emit
the first row again. With `-ErrorAction Stop` it stops after the first row.
Use `-Name $pair.Name` as in Example 2 to avoid incomplete or duplicate results.

## OUTPUTS

### System.Management.Automation.PSCustomObject

For one `-Name` array, returns a row for each candidate containing MSAL,
sorted by `DLLVersion` descending. Each row has `Name`, `ModuleBase`,
`ModuleVersion` and `DLLVersion`. Candidates without the DLL produce no row.

## NOTES

## RELATED LINKS

[Get-ModuleImportCandidate](Get-ModuleImportCandidate.md)

[Get-ModulesWithDependency](Get-ModulesWithDependency.md)

[Import-DPLibrary](Import-DPLibrary.md)
