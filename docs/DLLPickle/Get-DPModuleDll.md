---
document type: cmdlet
Locale: en-US
Module Name: DLLPickle
title: Get-DPModuleDll
---

## Get-DPModuleDll

## SYNOPSIS

Compare copies of a DLL in selected module installations. Available on
unreleased main. Gallery 2.4.0 does not include this command.

## SYNTAX

```powershell
Get-DPModuleDll -ModuleName <string[]> -FileName <string> [<CommonParameters>]
Get-DPModuleDll -InputObject <PSModuleInfo> -FileName <string> [<CommonParameters>]
```

## DESCRIPTION

Use module names to estimate which installation PowerShell might import.
Use the pipeline to inspect specific installations, including older copies.
The command reads files on disk without importing the selected modules or
loading their DLLs. Keep the selected installations stable during inspection.
A file version cannot establish runtime binding, compatibility or a safe import
order.

## EXAMPLES

### Compare MSAL across candidates

```powershell
$names = 'Az.Accounts', 'ExchangeOnlineManagement'
Get-DPModuleDll -ModuleName $names -FileName Microsoft.Identity.Client.dll
```

Compare `FileVersion` and `RelativePath`. Copies in `netCore` and `netFramework`
produce separate rows even when their versions match.

### Inspect another DLL across installed versions

```powershell
Get-Module -ListAvailable -Name Az.Accounts |
    Get-DPModuleDll -FileName Azure.Core.dll -Verbose |
    Format-List *
```

Use `FullName` to locate the file. If no installations enter the pipeline, check
the output of `Get-Module` first.

### Inspect the installation already selected

```powershell
Get-ModuleImportCandidate -Name ExchangeOnlineManagement -ErrorAction Stop |
    Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
```

The pipeline preserves the selected folder. A missing or inaccessible
installation raises a nonterminating error by default.
Use `-ErrorAction Stop` for completeness and `-Verbose` to see successful
searches with no matching files.

## PARAMETERS

### -ModuleName

Literal module names. [Get-ModuleImportCandidate](Get-ModuleImportCandidate.md)
estimates the highest version in the first eligible search root for each name.

### -InputObject

A file-backed module supplied directly or by value from the pipeline. Pipe
only an installation with its own directory. The command inspects that
directory without looking up the module name again.

The command rejects a configured `PSModulePath` search root as the installation
directory, including normalized paths and case aliases. Otherwise a loose
script could claim DLLs from sibling modules. The command reads local search
root metadata to reject the direct target of a symbolic link or junction.
It skips this metadata check for UNC roots and mapped network drives on
Windows. It does not trace link chains or identify alternate mounts.

### -FileName

A literal DLL filename including the extension. Matching ignores case and
product metadata. Paths and wildcard patterns are invalid.

## INPUTS

System.Management.Automation.PSModuleInfo

## OUTPUTS

### DLLPickle.ModuleDll

One row per distinct matching path, excluding linked files and directory links.
If installations overlap, the closest selected module directory takes
precedence. Ties use module name, then full path in ordinal order. If both
match, the highest supplied module version wins.
Rows sort by descending numeric file version with unknown versions last, then by
module name and full path in ordinal order.

| Fields | Meaning |
| --- | --- |
| ModuleName, ModuleVersion, ModuleBase | Installation name, module version and directory |
| FileName, RelativePath, FullName | Filename, path within the installation and absolute path |
| FileVersion, FileVersionRaw | Parsed file version and the original text |
| ProductName, ProductVersion | Product metadata from the file |
| AssemblyName, AssemblyVersion | Managed assembly identity, when available |

`ModuleVersion`, `FileVersion` and `AssemblyVersion` are System.Version values.
Other fields contain strings. Missing and empty metadata values are null.
An unparseable file version stays in `FileVersionRaw` with a null `FileVersion`.
A native DLL can have a file version without a managed assembly
identity.

If the search cannot check whether differently cased paths refer to one file,
it reports a read error and keeps the unconfirmed paths separate.

A locked file can produce a read error and a row with unavailable assembly
metadata. An inaccessible installation produces an error instead of a successful
no-match message.
The search skips linked files and directory links. On Unix it ignores pipes,
devices and other non-regular entries. For Unix paths containing a literal
backslash, the command uses the system `test` utility at `/usr/bin/test` or
`/bin/test` to check the file type. If the Unix file type cannot be determined,
the command reports a read error and omits all rows from that installation.
Use real installation paths.
The command rejects linked installation bases and linked module directories
above version folders.

## NOTES

The [deprecated MSAL summary](Get-ModulesWithVersionSortedIdentityClient.md)
reselects candidates by name and returns the highest usable MSAL file version
per matching candidate.
Keep using it for scripts that require a single summary per candidate until you
adapt them to multiple file rows.
It remains available throughout the first major release containing
`Get-DPModuleDll`.
