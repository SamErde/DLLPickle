---
document type: cmdlet
Locale: en-US
Module Name: DLLPickle
title: Get-DPLoadedAssembly
---

## Get-DPLoadedAssembly

## SYNOPSIS

Lists loaded assembly instances in the current PowerShell process.
Available on unreleased main. Gallery 2.4.0 does not include this command.

## SYNTAX

```powershell
Get-DPLoadedAssembly [-Name <string[]>] [<CommonParameters>]
```

## DESCRIPTION

Run this command in the affected process where the development module is
already available. A new process has its own inventory. For the #343 service
retry, keep DLLPickle out of that separate process entirely.

Each call takes one snapshot of the process. A loaded assembly does not
establish which command used it, whether a service will connect or which
copy a future import will use. The command does not preload assemblies,
scan packages, hash files or consult the repository's dependency policy.

## EXAMPLES

### Inspect MSAL after imports

```powershell
Get-DPLoadedAssembly -Name Microsoft.Identity.Client | Format-List *
```

Use the simple assembly name without a file extension. Compare the load
contexts and assembly versions. To compare files on disk, use
[Get-DPModuleDll](Get-DPModuleDll.md) in a separate clean process.

### Find repeated names

```powershell
Get-DPLoadedAssembly | Group-Object AssemblyName | Where-Object Count -GT 1
```

A repeat can be legitimate when modules isolate dependencies. Inspect the
individual rows before drawing conclusions.

### Match several names

```powershell
Get-DPLoadedAssembly -Name 'Microsoft.Identity*', 'Azure.*'
```

## PARAMETERS

### -Name

Optional array of simple names or PowerShell wildcard patterns. Matching
ignores case. Any matching pattern selects an instance once. Omit this
parameter for all instances. Malformed patterns fail before output.

## INPUTS

None. The command does not accept pipeline input.

## OUTPUTS

### DLLPickle.LoadedAssembly

One object per matching instance, including identical rows. No matches
produce no output. Rows sort by assembly name, numeric assembly version,
context name and location. Ties are retained.

The table shows the first four fields. Use `Format-List *` for full values.

| Field | Type | Meaning |
| --- | --- | --- |
| AssemblyName | String | Simple assembly name. |
| AssemblyVersion | Version | Assembly identity version when available. Module, file and product versions can differ. |
| LoadContext | String | Runtime context name. It can be empty or shared by multiple contexts. |
| Location | String | Runtime file path when available. Dynamic and memory-only assemblies can have no path. |
| IsDefault | Boolean | True only for the runtime's default context, determined by object identity. |
| IsDynamic | Boolean | True for a dynamic assembly. A missing location alone does not establish this. |

The table labels unnamed contexts `<unnamed>` and a private context named
`Default` as `Private: Default`. The underlying name is unchanged. Use
`IsDefault` for comparisons.
