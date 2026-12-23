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
establish a runtime dependency. Empty inventories and searches without
matches produce no rows. Missing or empty module lists produce one warning
per invocation. Use `-Verbose` to identify the affected modules. A nonempty
list can also be incomplete.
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

PSResourceGet can record a shared `Modules` root or the package directory.
A search of the shared root can find the same filename in another version.
For a standard versioned installation, match the name, numeric version and
location to a `PSModuleInfo` before searching its directory.

```powershell
$entry = Find-DPPackageFileEntry -FileName Microsoft.Identity.Client.dll |
    Select-Object -First 1
if ($entry -and [IO.Path]::IsPathFullyQualified($entry.InstalledLocation)) {
    $root = [IO.Path]::TrimEndingDirectorySeparator($entry.InstalledLocation)
    $recorded = [IO.DirectoryInfo]::new($root)
    $name = [WildcardPattern]::Escape($entry.ModuleName)
    $modules = Get-Module -ListAvailable -Name $name | Where-Object {
        $_.Name -eq $entry.ModuleName -and $_.Version -eq $entry.ModuleVersion
    }
    foreach ($module in $modules) {
        $base = [IO.DirectoryInfo]::new($module.ModuleBase)
        if (![string]::Equals($base.Name, $entry.ModuleVersion.ToString(), [StringComparison]::Ordinal) -or
            ![string]::Equals($base.Parent.Name, $entry.ModuleName, [StringComparison]::Ordinal)) { continue }
        $location = if ($recorded.Name -eq 'Modules') { $base.Parent.Parent } else { $base }
        if ([string]::Equals($location.FullName, $recorded.FullName, [StringComparison]::Ordinal)) {
            $pattern = [WildcardPattern]::Escape($entry.FileName)
            Find-DLLInPSModulePath -Path $base.FullName -FileName $pattern
            # Alternative for this literal DLL name, inside the same location check
            # $module | Get-DPModuleDll -FileName $entry.FileName
        }
    }
}
```

Compare each result with the recorded relative path. The finder accepts
wildcard patterns. The [Get-DPModuleDll](Get-DPModuleDll.md) alternative
requires a literal DLL name without wildcard characters. If no directory
matches exactly, verify the installation manually. A name-based import
candidate can point elsewhere.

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
