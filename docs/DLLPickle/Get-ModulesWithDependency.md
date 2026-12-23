---
document type: cmdlet
Locale: en-US
Module Name: DLLPickle
title: Get-ModulesWithDependency
---

## Get-ModulesWithDependency

## SYNOPSIS

Summarizes the first matching package entry per installed module.
Deprecated on unreleased main. This command remains available throughout
the first major release containing [Find-DPPackageFileEntry](Find-DPPackageFileEntry.md).

## SYNTAX

```powershell
Get-ModulesWithDependency [-FileName] <string> [<CommonParameters>]
```

## DESCRIPTION

For each request, PSResourceGet supplies the installed module records.
The first exact matching filename in each file list wins, even if a later
entry exists on disk. A missing list silently omits that module. A failed
query stops before returning results from that query. An empty inventory
returns no rows.

Keep installations stable while checking files. If the recorded location
ends in a directory named `Modules`, the command checks only its
`<Name>/<Version>` subdirectory using the numeric module version. It
treats other locations as direct package directories. A standard
`Modules/<Name>/<Version>` directory must agree with the recorded module
name and numeric version. The command never retries at the shared root. Checks reject links below the recorded location, including
in the derived directories. Unix accepts literal colons outside drive and
provider prefixes. Windows rejects colons in entries. Unix requires
`/usr/bin/test` or `/bin/test` to verify regular files. A missing, unsafe or
unreadable entry or a file without a numeric file version produces a
nonterminating error and a null `DependencyVersion`. Use `-ErrorAction Stop`
to stop instead.

These corrections apply to development builds. Gallery 2.4.0 can match
partial names or miss the first entry. Older downloadable XML help describes
the earlier command surface. Use this page and the matching checkout's
comment-based help for current behavior.

## EXAMPLES

### Keep an existing summary script working (deprecated)

```powershell
'Microsoft.Identity.Client.dll' | Get-ModulesWithDependency |
    Select-Object Name, Version, DependencyPath, DependencyVersion
```

A package listing both Core and Desktop copies produces one summary for this
request. Repeating the request repeats the summary.

### Migrate to the complete list of recorded paths

```powershell
Find-DPPackageFileEntry -FileName Microsoft.Identity.Client.dll |
    Select-Object ModuleName, ModuleVersion, RelativePath, InstalledLocation
```

Both paths appear even if a file has disappeared. Use the replacement's
`Package` property for the original resource. Check the files separately
using [the installation example](Find-DPPackageFileEntry.md#check-one-installation).

## PARAMETERS

### -FileName

One required exact leaf filename. Position 0, pipeline by value, case-insensitive.
Wildcard characters have no special meaning.

## INPUTS

System.String

## OUTPUTS

Microsoft.PowerShell.PSResourceGet.UtilClasses.PSResourceInfo

Each result adds `DependencyPath` and `DependencyVersion` (System.Version when
available). The path is absolute for safe entries. Rejected input can retain
its recorded spelling for diagnosis. Results sort by dependency version and
then module name, both descending, within each request. A package listing
alone cannot establish a runtime dependency.
