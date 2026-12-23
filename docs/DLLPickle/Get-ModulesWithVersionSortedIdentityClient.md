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

**Deprecated in the next release.** This summary remains available throughout
the first major release containing [Get-DPModuleDll](Get-DPModuleDll.md).
To migrate, replace `Get-ModulesWithVersionSortedIdentityClient -Name $names`
with
`Get-DPModuleDll -ModuleName $names -FileName Microsoft.Identity.Client.dll`.
Read `ModuleName` and `FileVersion` in place of `Name` and `DLLVersion`.
Allow several rows per installation. If every matching file has an unusable
version, the summary
reports an error and `-ErrorAction Stop` terminates the command. The inventory
keeps those files
with null `FileVersion` values. It skips linked files and directory links.
Avoid importing a module once per file.

On unreleased main, searches each distinct estimated import candidate for
`Microsoft.Identity.Client.dll` (MSAL). It compares file versions numerically,
so 6.10 ranks above 6.9. Linked files and directory links are excluded.
On Unix only regular files are inspected.
Missing candidates or candidates with only unusable versions produce
nonterminating errors. Other candidates still contribute results unless you
use `-ErrorAction Stop`. Use `-Verbose` to identify candidates without MSAL
and see the path of each file skipped for an unusable version.

**In 2.4.0**, confirm that `Get-ModuleImportCandidate` finds a valid folder for
every name first. Mixing installed and missing names can search the current
directory and report an unrelated DLL. Pass all confirmed names in one array.
When a candidate contains several files, check the versions on disk because
2.4.0 can compare them as text.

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
$pair | Get-ModulesWithVersionSortedIdentityClient
```

On unreleased main this compares both names together. In 2.4.0 use
`Get-ModulesWithVersionSortedIdentityClient -Name $pair.Name` after checking the candidates.

## PARAMETERS

### -Name

One or more literal module names to compare.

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
HelpMessage: Enter literal module names to compare.
```

### CommonParameters

This cmdlet supports the common parameters: -Debug, -ErrorAction, -ErrorVariable,
-InformationAction, -InformationVariable, -OutBuffer, -OutVariable, -PipelineVariable,
-ProgressAction, -Verbose, -WarningAction, and -WarningVariable. For more information, see
[about_CommonParameters](https://go.microsoft.com/fwlink/?LinkID=113216).

## INPUTS

### System.Object

Objects bind by their `Name` property. Candidates are resolved again by name,
even when input objects include paths. Plain strings do not bind from the pipeline.
Avoid multiple pipeline records in 2.4.0 because they can cause an `Add` error
and duplicate or incomplete results.

## OUTPUTS

### System.Management.Automation.PSCustomObject

Unreleased main returns one row per candidate with a usable file version.
`Name` and `ModuleBase` are strings. `ModuleVersion` identifies the module and
`DLLVersion` is the highest usable MSAL file version. Both are `System.Version`.
Rows sort by descending `DLLVersion`, then ascending `Name` and `ModuleBase`.
Candidates without a matching file produce no row.

## NOTES

This is evidence about installed files. It cannot predict which assembly will
load, establish a safe import order or guarantee a successful connection.

## RELATED LINKS

[Get-DPModuleDll](Get-DPModuleDll.md)

[Get-ModuleImportCandidate](Get-ModuleImportCandidate.md)

[Get-ModulesWithDependency](Get-ModulesWithDependency.md)

[Import-DPLibrary](Import-DPLibrary.md)
