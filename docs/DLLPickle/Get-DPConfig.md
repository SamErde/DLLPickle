---
document type: cmdlet
external help file: DLLPickle-Help.xml
HelpUri: ''
Locale: en-US
Module Name: DLLPickle
ms.date: 03/29/2026
PlatyPS schema version: 2024-05-01
title: Get-DPConfig
---

## Get-DPConfig

## SYNOPSIS

Gets the current DLLPickle configuration.

## SYNTAX

### __AllParameterSets

```powershell
Get-DPConfig [<CommonParameters>]
```

## DESCRIPTION

Reads the current user's effective preferences. Use `Set-DPConfig` with PowerShell
booleans (`$true` or `$false`) and an array of DLL filenames. `Import-DPLibrary`
ignores blank entries and compares filenames literally, without expanding paths
or wildcards.

**Gallery and GitHub 2.4.0** convert values after parsing JSON. For example,
`"ShowLogo": "false"` turns the logo **on** because the string is nonempty.
Both `"SkipLibraries": ["Microsoft.Identity.Client.dll"]` (the correct format)
and `"SkipLibraries": "Microsoft.Identity.Client.dll"` produce a single string.
Either can exclude that DLL from preload without an error. Other settings still
apply, even with `-ErrorAction Stop`.

**Unreleased main** validates the whole file before applying settings. The root
must be a JSON object. Use JSON booleans for `CheckForUpdates` and `ShowLogo`
and an array of strings for `SkipLibraries`, even for one filename. Missing or
null settings use their defaults. Unknown settings are ignored. Recognized names
are case-insensitive and cannot repeat. Comments and trailing commas are allowed.
Nesting is limited to 64 levels. Quoted or numeric booleans, a scalar filename
or a non-string array entry invalidate the entire configuration.

**Both versions** return defaults without an error if the file is missing.
Both default to an empty skip list and `ShowLogo` true. `CheckForUpdates` defaults
to false on unreleased main and true in Gallery 2.4.0. A saved true stays
enabled, even when an older version wrote it as a default. Inspecting or
changing preferences on main never triggers an update check.
If reading the file or parsing JSON raises an error, `Get-DPConfig` reports `DPConfigReadFailed` and
returns all three defaults. Main also does this for validation failures.
With `-ErrorAction Stop`, a reported error stops the command before it returns
defaults.

On unreleased main, the skip list is always a string array, including on
fallback. A configuration error stops preload and suppresses the automatic
update lookup. See [configuration recovery](../Troubleshooting.md#configuration-recovery).

## EXAMPLES

### EXAMPLE 1

```powershell
Get-DPConfig
```

Returns the current configuration values.

### EXAMPLE 2

```powershell
Get-DPConfig -ErrorAction Stop | ConvertTo-Json
```

Inspect both flags and the full skip list before calling `Import-DPLibrary`.
This shows the effective values after conversion. If the command fails or the
values are unexpected, correct the configuration and check again before preload.

## PARAMETERS

### CommonParameters

This cmdlet supports the common parameters: -Debug, -ErrorAction, -ErrorVariable,
-InformationAction, -InformationVariable, -OutBuffer, -OutVariable, -PipelineVariable,
-Verbose, -WarningAction, and -WarningVariable. For more information, see
[about_CommonParameters](https://go.microsoft.com/fwlink/?LinkID=113216).

## INPUTS

None. You cannot pipe objects to this cmdlet.

## OUTPUTS

### System.Management.Automation.PSCustomObject

The configuration object has three properties.

- `CheckForUpdates` (`bool`)
- `ShowLogo` (`bool`)
- `SkipLibraries` (depends on the reader and the number of entries)

After a successful read, 2.4.0 returns `$null` for an empty list, a string for
one entry and an array of strings for multiple entries. Main returns a
`string[]` even for zero or one entry. A missing file or full fallback returns
an empty array in both versions.

## NOTES

On unreleased main, Windows reads `DLLPickle/config.json` under the current
user's roaming ApplicationData folder. Linux and macOS use an absolute
`$XDG_CONFIG_HOME` or, when unset, empty or relative, `$HOME/.config` as
the base directory. A literal backslash in the Unix root causes a read
error because PowerShell can interpret it as a separator. There is no
system-wide settings merge.

On macOS, only when there is no valid override and the primary file is
missing, the getter checks `~/Library/Application Support/DLLPickle/config.json`.
A read never creates or moves files. An invalid or inaccessible primary
file raises the usual read error. See [configuration recovery](../Troubleshooting.md#configuration-recovery)
before importing with an existing override.

## RELATED LINKS

[Set-DPConfig](Set-DPConfig.md)

[Import-DPLibrary](Import-DPLibrary.md)
