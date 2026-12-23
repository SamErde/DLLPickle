<!-- markdownlint-disable MD022 -->
<!-- markdownlint-disable MD025 -->

# DLLPickle

## about_DLLPickle

```text
ABOUT TOPIC NOTE:
The first header of the about topic should be the topic name.
The second header contains the lookup name used by the help system.

IE:
# Some Help Topic Name

## SomeHelpTopicFileName

This will be transformed into the text file
as `about_SomeHelpTopicFileName`.
Do not include file extensions.
The second header should have no spaces.
```

# SHORT DESCRIPTION

DLLPickle helps prevent assembly version conflicts in mixed-module PowerShell
sessions by preloading compatible identity-related dependencies.

```powershell
ABOUT TOPIC NOTE:
About topics can be no longer than 80 characters wide when rendered to text.
Any topics greater than 80 characters will be automatically wrapped.
The generated about topic will be encoded UTF-8.
```

# LONG DESCRIPTION

When multiple Microsoft service modules are used in the same PowerShell
session, they can package different versions of shared identity assemblies.
A shared assembly load context can bind only one version per simple name.

Import requires PowerShell Core 7.4 or later. Run `Import-DPLibrary`
separately to preload. Gallery 2.4.0 uses only `bin/net8.0`. Unreleased main
maps PowerShell 7.4 / CLR 8, 7.5 / CLR 9 and 7.6 / CLR 10 to `net8.0`,
`net9.0` and `net10.0` respectively. It rejects mismatches and unknown lines
including 7.7.

The loader applies dependency-aware ordering, deterministic fallback ordering,
and retries to improve reliability during assembly probing.

## Optional Subtopics

### Update preferences on unreleased main

Unlike Gallery 2.4.0, main defaults to no update checks. Import never checks.
An existing true value stays enabled even if saved by an older default.
Before either preload command, inspect and disable checks without a reset.

```powershell
Get-DPConfig -ErrorAction Stop
Set-DPConfig -CheckForUpdates $false -ErrorAction Stop
```

If enabled, the first approved preload checks once per module instance,
even if the lookup fails. Preview and refusal do not consume the check.

### Recommended startup sequence

```powershell
Import-Module DLLPickle -ErrorAction Stop
$rows = @(Import-DPLibrary -ErrorAction Stop)
if (!$rows.Count -or $rows.Status -contains 'Failed') {
    $rows | Where-Object Status -EQ Failed
    throw 'Check preload failures before importing service modules.'
}
```

Check for missing or failed rows before importing any service module. Individual
failures can return `Failed` even with `-ErrorAction Stop`. See the
[recommended usage pattern](../Deep-Dive.md#recommended-usage-pattern).

### Configuration

Use the following commands to manage local DLLPickle behavior:

- `Get-DPConfig`
- `Set-DPConfig`

### Diagnostics

For verbose diagnostics:

```powershell
Import-DPLibrary -SuppressLogo -ShowLoaderExceptions -Verbose
```

# EXAMPLES

```powershell
# Load DLLPickle dependencies first
Import-Module DLLPickle -ErrorAction Stop
$rows = @(Import-DPLibrary -ErrorAction Stop)
if (!$rows.Count -or $rows.Status -contains 'Failed') {
    $rows | Where-Object Status -EQ Failed
    throw 'Check preload failures before importing service modules.'
}

# Inspect current configuration
Get-DPConfig
```

# NOTE

DLLPickle focuses on assembly-preloading behavior for compatibility. It does not
replace module-specific authentication guidance from each service module owner.

# TROUBLESHOOTING NOTE

If you still encounter load issues:

1. Confirm DLLPickle is loaded before service modules.
1. Retry in a fresh PowerShell process with `Import-DPLibrary -ShowLoaderExceptions -Verbose`.
1. Update DLLPickle to the latest release.
1. Check [recovery steps](../Troubleshooting.md) before changing exclusions.

# SEE ALSO

- [Import-DPLibrary](Import-DPLibrary.md)
- [Get-DPConfig](Get-DPConfig.md)
- [Set-DPConfig](Set-DPConfig.md)
- [Find-DLLInPSModulePath](Find-DLLInPSModulePath.md)
- [Project README](https://github.com/SamErde/DLLPickle/blob/main/README.md)
- [Deep Dive](../Deep-Dive.md)

# KEYWORDS

about_DLLPickle

- MSAL
- Assembly Load Order
- PowerShell Module Compatibility
- Import-DPLibrary
