---
document type: cmdlet
Locale: en-US
Module Name: DLLPickle
title: Find-DPModuleConflict
---

## Find-DPModuleConflict

## SYNOPSIS

Finds combinations of loaded module names associated with a known problem.
Available on unreleased main. Gallery 2.4.0 includes only
[Test-DPLibraryConflict](Test-DPLibraryConflict.md).

## SYNTAX

```powershell
Find-DPModuleConflict [-KnownConflictsPath <string>] [-Warn] [<CommonParameters>]
```

## DESCRIPTION

Run this command after importing the modules you want to check. Each object
represents one rule for which every name appears in ordinary `Get-Module`
output. The command checks neither installed versions nor loaded assemblies.
No matches means only that no rule matched. Compatibility is still unknown.

The shipped list covers [#174](https://github.com/SamErde/DLLPickle/issues/174)
only. With some versions of Az.Storage and ExchangeOnlineManagement,
incompatible Microsoft.OData.Core requirements can cause Get-EXO commands
to fail. Run affected workloads in separate PowerShell processes. A second
runspace in the same process cannot isolate the default load context.
An empty result cannot rule out [#343](https://github.com/SamErde/DLLPickle/issues/343).

## EXAMPLES

### Inspect rules without warnings

```powershell
Find-DPModuleConflict -ErrorAction Stop |
    Select-Object Modules, Assembly, Reason, Workaround, Evidence
```

### Check a custom catalog

Save this one-rule array as `rules.json`.

```json
[
  {
    "id": "example",
    "modules": ["Example.One", "Example.Two"],
    "workaround": "Check the affected operation in a clean process."
  }
]
```

```powershell
Find-DPModuleConflict -KnownConflictsPath ./rules.json -Warn -ErrorAction Stop
```

## PARAMETERS

### -KnownConflictsPath

Literal path to a JSON array. Omit it to use the module's KnownConflicts.json.
An empty array (`[]`) is valid. Even a single rule needs an outer array.
Each rule requires one unique nonblank string `id` and one `modules` array
of at least two distinct nonblank strings. Comparisons ignore case and
preserve spaces. Repeated required properties are invalid. Other fields
are optional. Rule property names must be nonempty and distinct ignoring case.
Nested objects with empty or case-distinct keys use an ordinal dictionary.
Use brackets to read such values, for example `$rule.evidence.files['File.dll']`.
Repeating an identical JSON property name is invalid.

Both manual commands on unreleased main validate the whole catalog before
reporting matches. A blank path, unreadable or missing file, malformed JSON
or invalid rule produces a nonterminating error and no rows. Use
`-ErrorAction Stop` to stop the script. Fix the file or path before retrying.

### -Warn

Warn for each current match before returning objects. `-WarningAction Stop`
can interrupt output. Manual calls never consume automatic warnings.

## OUTPUTS

DLLPickle.ModuleConflict. The table shows Issue, Modules, Assembly and
Recommendation. A true `requiresProcessIsolation` flag displays “Separate
processes”. Otherwise the view uses the workaround or leaves the cell blank.
All original rule fields remain available in the pipeline.

## NOTES

[Import-DPLibrary](Import-DPLibrary.md) checks at the end of preload.
[Import-DPModuleProfile](Import-DPModuleProfile.md) checks again after all requested
imports succeed. Both share one automatic warning attempt per rule ID until
DLLPickle reloads. Even a stopped warning counts. Evaluation failures produce
verbose diagnostics and leave import results and failures intact.
No background check watches later imports.
