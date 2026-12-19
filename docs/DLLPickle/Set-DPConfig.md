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

Saves the current user's preferences in `DLLPickle/config.json` under the
application data folder. A missing file starts with update checks and the
logo enabled and an empty skip list.

**Correction to `Get-Help Set-DPConfig -Parameter Reset` in Gallery and
GitHub 2.4.0 and unreleased main.** The help says reset ignores other
parameters. In both versions, `-Reset` starts from defaults and **any
preference PowerShell binds overrides its default**. For example,
`-SkipLibraries` can leave DLLs excluded. For a full reset, omit all three
preferences and check that neither a splatted argument nor
`$PSDefaultParameterValues` supplies them.

Without `-Reset`, the writer reads the existing file and rewrites all three
preferences. A partial edit can change invalid data. For example, 2.4.0
accepts a single filename stored as a JSON string, while unreleased main's
reader rejects it. In either version, changing only `-ShowLogo` can save
that string as a one-element array, making the exclusion effective on main.
Unknown settings are discarded.

If parsing raises an error, continuing can overwrite the file with defaults
plus your changes. `-ErrorAction Stop` stops that write on a reported error
but cannot prevent silent conversions. Back up a suspect file before editing.
Check all three values with [Get-DPConfig](Get-DPConfig.md) before preload.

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

Replaces saved preferences with defaults. Both flags should be true and
no DLLs excluded. After this write, 2.4.0 reads the empty list as `null`
in JSON output and unreleased main shows `[]`.

### EXAMPLE 3

```powershell
Set-DPConfig -Reset -CheckForUpdates $false -PassThru -ErrorAction Stop
Get-DPConfig -ErrorAction Stop | ConvertTo-Json
```

Replaces saved preferences, keeping the default logo and empty skip list
but disabling the DLLPickle update check on subsequent module imports.

## PARAMETERS

### -CheckForUpdates

Enable or disable the check for a newer DLLPickle package on module import.

```yaml
Type: System.Boolean
DefaultValue: Existing value or true on reset or if missing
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
loaded by other modules. Check `Get-DPConfig` before changing it.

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

Reset supports `-WhatIf` and `-Confirm`. With `-Reset -WhatIf`, even
`-PassThru` returns no object. A partial edit with `-WhatIf -PassThru`
can return proposed values even when nothing was saved.

## RELATED LINKS

[Get-DPConfig](Get-DPConfig.md)

[Import-DPLibrary](Import-DPLibrary.md)
