---
document type: cmdlet
external help file: DLLPickle-Help.xml
HelpUri: ''
Locale: en-US
Module Name: DLLPickle
ms.date: 03/29/2026
PlatyPS schema version: 2024-05-01
title: Set-DPConfig
---

## Set-DPConfig

## SYNOPSIS

Sets DLLPickle configuration options.

## SYNTAX

### __AllParameterSets

```powershell
Set-DPConfig [[-CheckForUpdates] <bool>] [[-ShowLogo] <bool>] [[-SkipLibraries] <string[]>] [-Reset]
 [-PassThru] [-WhatIf] [-Confirm] [<CommonParameters>]
```

## DESCRIPTION

Saves the current user's preferences in `DLLPickle/config.json`. If no
preferences exist, unreleased main defaults to update checks off, the logo
on and an empty skip list. Gallery 2.4.0 defaults to both switches on.
A saved true stays enabled even if an old version wrote its default.
To disable checks before either preload without replacing other settings,
inspect with `Get-DPConfig -ErrorAction Stop` and run
`Set-DPConfig -CheckForUpdates $false -ErrorAction Stop`.

On unreleased main, Windows uses the roaming ApplicationData folder.
Linux and macOS follow the [XDG Base Directory Specification](https://specifications.freedesktop.org/basedir/latest/)
for user settings. An absolute `$XDG_CONFIG_HOME` selects the base directory.
An unset, empty or relative value selects `$HOME/.config`. The setter
requests mode `0700` for each missing Unix directory and leaves existing
directory permissions unchanged. Unix roots containing a literal backslash
are rejected because PowerShell can redirect them to a different location.

On macOS without a valid override, the first partial update uses
`~/Library/Application Support/DLLPickle/config.json` if the primary file
is missing. It preserves unknown values and writes only the new file.
`-Reset` ignores both files and writes defaults with any requested overrides
to the new path. Neither operation changes the legacy file. See
[configuration recovery](../Troubleshooting.md#configuration-recovery)
before importing with an absolute override.

**Unreleased main** requires a preference or `-Reset`. If a script used a
bare `Set-DPConfig` to initialize a missing file, use `Set-DPConfig -Reset`
only when you intend to replace any existing settings.

A partial update validates the file with the same rules as
[Get-DPConfig](Get-DPConfig.md) and keeps unknown JSON values. If the file
is unreadable, invalid or cannot be preserved, the update stops. Back up a
suspect file and repair it or explicitly reset it. Reset discards unknown
settings and starts with defaults. Bound preferences then override those
defaults, including splatted arguments and `$PSDefaultParameterValues`.

**Gallery and GitHub 2.4.0** apply those same reset overrides despite the
older help text. Partial changes can silently convert invalid settings,
discard unknown fields or overwrite a damaged file when a read error is
ignored. Verify the saved preferences before preload.

## EXAMPLES

### EXAMPLE 1

```powershell
Set-DPConfig -ShowLogo $false -ErrorAction Stop
Get-DPConfig -ErrorAction Stop | ConvertTo-Json
```

Disables the logo and shows the effective settings. Use a partial edit
when the other saved preferences are valid and you want to keep them.

### EXAMPLE 2

```powershell
Set-DPConfig -Reset -PassThru -ErrorAction Stop
Get-DPConfig -ErrorAction Stop | ConvertTo-Json
```

Replaces saved preferences with defaults. Main disables checks, enables the
logo and excludes no DLLs. Gallery 2.4.0 enables both preferences. After this
write, 2.4.0 reads the empty list as `null` in JSON output and unreleased main
shows `[]`.

### EXAMPLE 3

```powershell
Set-DPConfig -Reset -CheckForUpdates $true -PassThru -ErrorAction Stop
Get-DPConfig -ErrorAction Stop | ConvertTo-Json
```

Replaces saved preferences, keeping the default logo and empty skip list
and enabling automatic checks.

### EXAMPLE 4

```powershell
Set-DPConfig -SkipLibraries @() -WhatIf
Set-DPConfig -SkipLibraries @() -PassThru
```

On unreleased main, preview clearing all exclusions, then save the change
and return the effective preferences.

## PARAMETERS

### -CheckForUpdates

On main, enable one attempt at the first approved preload per module instance.
A failed lookup counts as the attempt. Gallery 2.4.0 can check on import.
Omitting this parameter preserves a valid saved value unless you reset.
A reset or missing value defaults to false on main and true in Gallery 2.4.0.

```yaml
Type: System.Boolean
DefaultValue: Saved value, otherwise false on main or true in Gallery 2.4.0
SupportsWildcards: false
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

### -ShowLogo

Enable or disable logo output.

```yaml
Type: System.Boolean
DefaultValue: Existing value or true on reset or if missing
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
AcceptedValues: []
HelpMessage: ''
```

### -SkipLibraries

Replaces the saved list of bundled DLL file names to exclude from subsequent
preload attempts. This setting cannot unload assemblies or control dependencies
loaded by other modules. On unreleased main supply literal DLL filenames.
Blank entries, paths and wildcard expressions are rejected. The first spelling
of each name is kept in order, ignoring case. Use `@()` to clear the list.
An unrelated update preserves legacy strings. Blank entries do nothing and
paths or patterns cannot match a bundled filename as intended.

```yaml
Type: System.String[]
DefaultValue: Existing value or empty list on reset or if missing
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

### -Reset

Start from defaults, then apply any supplied preferences before saving.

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

### -PassThru

Return the writer's configuration object. Use `Get-DPConfig` for a separate
read of the saved preferences.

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

### CommonParameters

This cmdlet supports the common parameters: -Debug, -ErrorAction, -ErrorVariable,
-InformationAction, -InformationVariable, -OutBuffer, -OutVariable, -PipelineVariable,
-Verbose, -WarningAction, and -WarningVariable. For more information, see
[about_CommonParameters](https://go.microsoft.com/fwlink/?LinkID=113216).

## INPUTS

None. You cannot pipe objects to this cmdlet.

## OUTPUTS

### System.Management.Automation.PSCustomObject

After a successful write, `-PassThru` returns these preferences.

- `CheckForUpdates` (`bool`)
- `ShowLogo` (`bool`)
- `SkipLibraries` (`string[]`)

## NOTES

On unreleased main, reset and partial updates both honor `-WhatIf` and
`-Confirm` before creating a directory or writing. Previewing or declining
returns no object or success message. Successful writes are silent by default.
Use `-Verbose` for feedback or `-PassThru` for one saved object. Directory
and write failures terminate without a success object. The writer saves a
temporary file in the same directory before replacing the original. It refuses
to replace a symbolic link at the configuration file path. Use a regular file.

Use a trusted per-user directory. The setter writes through the handle it
used to create the temporary file, but some permission checks and the
final rename still use paths. Keep the directory and its parent paths
protected against changes by other users.

On Windows the access check covers discretionary access rules (DACL).
It does not read or copy the system audit list (SACL). Replacing a file
can discard explicit audit rules. If your administrator manages audit
rules on this file, ask them to manage changes instead of using this
command, including `-Reset`.

Windows creates the temporary file with an access list restricted to the
current user. Before renaming it over an existing file, the setter verifies
that the owner, group and access rules match, including which rules are
inherited. It stops if they differ. Windows replacements, including resets,
also stop for named data streams or attributes other than Normal or Archive,
such as read-only, compressed or encrypted files. To start over, move the
original to a secure backup location that preserves its metadata. Check
that the new file will meet your access and encryption requirements first.

On macOS the setter checks both files with `/bin/ls -le` before writing.
It stops if the listing shows extended access rules, including inherited
rules on the temporary file, or if it cannot verify the listing. Replacement
also requires matching owner, group and mode.

On Linux, replacing an existing file requires GNU `cp` at `/usr/bin/cp` or
`/bin/cp`. The setter checks those system paths in order and skips other
implementations. It does not search `PATH`. Even with `-Reset`, the utility
can require read access to the original. Restore read access or move the
original to a secure backup location before retrying.
The setter asks [GNU cp](https://www.gnu.org/s/coreutils/manual/coreutils.pdf#page=122)
to copy permissions and ownership to the temporary file. It checks the exit
status, owner, group and mode before replacing the original. Failure stops
the update. Preserving extended access rules requires an ACL-enabled build
of GNU `cp` and a filesystem that supports ACLs.
The setter does not independently compare individual ACL entries.

In 2.4.0 a partial edit with `-WhatIf -PassThru` can return unsaved values.

## RELATED LINKS

[Get-DPConfig](Get-DPConfig.md)

[Import-DPLibrary](Import-DPLibrary.md)
