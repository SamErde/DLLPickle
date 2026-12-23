---
document type: cmdlet
external help file: DLLPickle-Help.xml
HelpUri: ''
Locale: en-US
Module Name: DLLPickle
ms.date: 12/23/2026
PlatyPS schema version: 2024-05-01
title: Find-DLLInPSModulePath
---

## Find-DLLInPSModulePath

## SYNOPSIS

Find files in module directories by filename or product metadata.

## SYNTAX

### __AllParameterSets

```powershell
Find-DLLInPSModulePath [[-ProductName] <string>] [[-FileName] <string>] [[-Path] <string[]>]
 [[-ExcludeDirectories] <string[]>] [[-Scope] <string>] [-NewestVersion]
 [<CommonParameters>]
```

## ALIASES

None.

## DESCRIPTION

**Unreleased development behavior.** Each row identifies one matching path on disk.
Search the valid directories in `PSModulePath` or pass literal directories with `-Path`.
Overlapping roots report a path once. A selected root can use a directory alias.
During recursion the search skips linked directories, linked files and Unix special files. It cannot tell you which copy will load or whether an
import order is safe. To compare selected installations, use [Get-DPModuleDll](Get-DPModuleDll.md).

A bare search matches `*.dll` files whose product contains `Microsoft Identity`.
Explicit `-FileName`, even `*.dll`, searches without a product constraint. A
file can match even if its product or version is missing. Specify both filters
to require both matches.

## EXAMPLES

### Find every copy of a named DLL

```powershell
Find-DLLInPSModulePath -FileName Microsoft.Identity.Client.dll
```

Compare `FullName`, `FileVersion` and `PathScope`. The exact name excludes
`Microsoft.Identity.Client.dll.config`.

### Keep the earlier combined filter

```powershell
Find-DLLInPSModulePath -FileName 'Microsoft.IdentityModel*.dll' -ProductName 'Microsoft Identity'
```

Use both parameters when migrating a script that relied on the implicit
product filter. Gallery 2.4.0 and the development module differ here.

### Find the newest copies across roots

```powershell
$copies = @(Find-DLLInPSModulePath -FileName Microsoft.Identity.Client.dll -NewestVersion)
$copies | Select-Object FullName, ParsedFileVersion
```

Given versions 6.9, 6.10 and 6.10, both 6.10 paths remain. Scripts expecting
one row should handle all ties. Omitting the switch also shows older and
unranked copies.

## PARAMETERS

### -ExcludeDirectories

Skip files whose immediate parent directory has one of these names.

```yaml
Type: System.String[]
DefaultValue: "@('en-US', '.git')"
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: 3
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -FileName

Match the entire filename with a PowerShell wildcard pattern.

```yaml
Type: System.String
DefaultValue: '*.dll'
SupportsWildcards: true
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

### -NewestVersion

After filtering, compare numeric file versions across all search roots.
Group by actual filename, ignoring case. Keep every distinct path tied at the
maximum. A name without a parseable version produces a warning and no rows.
A valid zero version outranks a missing or invalid version.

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

### -Path

Literal filesystem directories to search recursively.
Defaults to all valid directories in the PSModulePath environment variable.
On Unix, use `./lib\1` for a directory whose name contains a backslash.
Use `./lib/1` or the PowerShell path `.\lib\1` for nested directories.

```yaml
Type: System.String[]
DefaultValue: '@($env:PSModulePath -split [IO.Path]::PathSeparator | Where-Object { $_ })'
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: 2
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -ProductName

Match a substring or provide a wildcard pattern. The Microsoft Identity
default applies only when neither filter is supplied.

```yaml
Type: System.String
DefaultValue: Microsoft Identity
SupportsWildcards: true
Aliases: []
ParameterSets:
- Name: (All)
  Position: 0
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -Scope

The module installation scope to search.
CurrentUser and AllUsers restrict searches to recognized installation roots
and their descendants. Both (default) also includes custom roots classified
as Unknown. User roots follow the Windows Documents location or the Unix
data home.

```yaml
Type: System.String
DefaultValue: Both
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: 4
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

None. This cmdlet does not accept pipeline input.

## OUTPUTS

### DLLPickle.ModuleDllInfo

`FileName` is the name on disk. `FileVersion` retains the raw text and
`ParsedFileVersion` is a `System.Version` or null. `ProductVersion`,
`OriginalFilename` and `VersionInfo` remain available. `ModuleRoot` is the
most specific search directory, or the first module directory inside a
recognized base. Files directly in a base use the base itself.

## NOTES

The checked-in MAML and downloadable help are historical. For the development
module, use `Get-Help Find-DLLInPSModulePath -Full` after importing the source
manifest, or read the [inline help](https://github.com/SamErde/DLLPickle/blob/main/src/DLLPickle/Public/Find-DLLInPSModulePath.ps1).

## RELATED LINKS

[Import-DPLibrary](Import-DPLibrary.md)

[Get-ModulesWithDependency](Get-ModulesWithDependency.md)

[Get-ModulesWithVersionSortedIdentityClient](Get-ModulesWithVersionSortedIdentityClient.md)
