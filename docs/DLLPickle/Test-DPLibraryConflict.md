---
document type: cmdlet
Locale: en-US
Module Name: DLLPickle
title: Test-DPLibraryConflict
---

## Test-DPLibraryConflict

## SYNOPSIS

Warns about known combinations of loaded module names and returns matching rules.
Deprecated on unreleased main. This command stays available through the first
major release containing [Find-DPModuleConflict](Find-DPModuleConflict.md).

## SYNTAX

```powershell
Test-DPLibraryConflict [-KnownConflictsPath <string>] [<CommonParameters>]
```

## DESCRIPTION

On Gallery 2.4.0 use `Test-DPLibraryConflict -Verbose` after imports.
A missing or malformed file can look like no matches in that version.
On unreleased main this command calls `Find-DPModuleConflict -Warn`.
Each manual call warns before emitting objects. `-WarningAction Stop` can
prevent output. No additional deprecation warning is emitted.

## EXAMPLES

```powershell
Test-DPLibraryConflict -KnownConflictsPath ./rules.json -ErrorAction Stop
```

To migrate on unreleased main, use `Find-DPModuleConflict -Warn` with the
same path. Omit `-Warn` for a quiet report.

## PARAMETERS

### -KnownConflictsPath

Supply a literal path or omit it to use the shipped list. Follow the
[custom catalog example](Find-DPModuleConflict.md#check-a-custom-catalog).
On unreleased main both commands require a JSON array, unique nonblank
string IDs and at least two distinct nonblank string names per rule.
`[]` is valid. An invalid rule rejects the entire catalog. Blank paths,
unavailable files and invalid catalogs emit an error. Use `-ErrorAction Stop`
to terminate.

## OUTPUTS

One object per matching rule with its original fields. The shipped rule covers
[#174](https://github.com/SamErde/DLLPickle/issues/174). A match identifies
a risk for affected versions. An empty report cannot establish compatibility.

## NOTES

On unreleased main automatic checks run at the end of preload and after a
successful profile import. They share one warning attempt per ID until
DLLPickle reloads. Manual checks are independent.
