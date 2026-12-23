---
document type: cmdlet
Locale: en-US
Module Name: DLLPickle
title: Find-DPPackageFileEntry
---

## Find-DPPackageFileEntry

## SYNOPSIS

Searches file lists recorded by PSResourceGet for installed modules.
Available on unreleased main. Gallery 2.4.0 does not include this command.

## SYNTAX

```powershell
Find-DPPackageFileEntry [-FileName] <string[]> [<CommonParameters>]
```

## DESCRIPTION

Each row represents one distinct recorded path in one module installation.
The command queries `Get-InstalledPSResource` once. It compares the complete
filename after either path separator, ignores case and preserves the original
spelling. Repeated requests and identical entries produce no extra rows.
Different installations and different recorded paths remain separate.

A listing can outlive a file. The command reads no listed files and cannot
establish a runtime dependency. No matches produce no rows. Missing or empty
module lists produce one warning per invocation. Use `-Verbose` to identify
the affected modules. A nonempty list can also be incomplete.
If inventory retrieval fails, the command stops before returning any rows.

## EXAMPLES

### Find every recorded copy

```powershell
Find-DPPackageFileEntry -FileName Microsoft.Identity.Client.dll
```

A package listing both `Core\Microsoft.Identity.Client.dll` and
`Desktop\Microsoft.Identity.Client.dll` produces two rows. The deprecated
[Get-ModulesWithDependency](Get-ModulesWithDependency.md) produces one
summary per matching resource per request and checks only the first path
in list order. The first sorted row here can differ from that path.

### Search several names once

```powershell
'Azure.Core.dll', 'Microsoft.Identity.Client.dll' |
    Find-DPPackageFileEntry -Verbose |
    Select-Object ModuleName, ModuleVersion, RelativePath, InstalledLocation
```

### Check one installation

```powershell
$entry = Find-DPPackageFileEntry -FileName Microsoft.Identity.Client.dll |
    Select-Object -First 1
if ($entry -and $entry.InstalledLocation) {
    Find-DLLInPSModulePath -Path $entry.InstalledLocation -FileName Microsoft.Identity.Client.dll
}
```

Compare each full path with the recorded location and relative path. For a
selected module installation you can also pipe a `PSModuleInfo` whose
`ModuleBase` matches that location to [Get-DPModuleDll](Get-DPModuleDll.md).
A name-based import candidate can point elsewhere.

## PARAMETERS

### -FileName

One or more exact leaf filenames. Required, position 0, pipeline by value.
Punctuation is literal. For example, `*.dll` does not expand to all DLLs.

## INPUTS

System.String

## OUTPUTS

DLLPickle.PackageFileEntry

The default table shows `ModuleName`, `ModuleVersion` (System.Version) and
`RelativePath`. Use `Format-List *` to see `FileName`, `InstalledLocation` and
`Package` (the original PSResourceInfo). Results sort by module name,
descending numeric version and recorded path, then installation and prerelease.
