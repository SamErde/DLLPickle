---
post_title: Troubleshooting DLLPickle assembly conflicts
author1: Sam Erde
post_slug: troubleshooting-dllpickle-assembly-conflicts
microsoft_alias: n/a
featured_image: n/a
categories: [documentation]
tags: [powershell, troubleshooting, testing]
ai_note: AI-assisted draft
summary: How to collect DLLPickle issue reproduction diagnostics for assembly conflict reports.
post_date: 2026-05-06
---

## Troubleshooting assembly conflicts

DLLPickle includes an issue reproduction test harness for collecting
repeatable diagnostics when Microsoft service modules load conflicting
assemblies. The default tests use synthetic modules and do not require service
credentials, VS Code, Azure Automation, or PSGallery module installation.

## Supported runtime (and Windows PowerShell 5.1)

Both Gallery 2.4.0 and the development module require PowerShell Core 7.4 or later to import. Import exposes commands and may check for updates. To preload, run `Import-DPLibrary` before importing service modules. Check for failed rows even when the command returns normally.

First identify both the installed copies and the one actually in use. In a fresh session import the intended module, then inspect its location.

```powershell
Get-Module DLLPickle -ListAvailable | Select-Object Version, Path
Get-Module DLLPickle | Select-Object Version, Path, ModuleBase
$PSVersionTable.PSVersion
[Environment]::Version
```

- Gallery 2.4.0 always uses `bin/net8.0`. Missing `net9.0` and `net10.0` directories are expected.
- On unreleased `main`, preload requires an exact PowerShell minor and CLR major from the [development matrix](generated/Support-Matrix.md). Its lifecycle column is historical. See [Architecture](Architecture.md) §1.2 for release constraints.

### Check module locations

Run these commands from PowerShell Core with the named modules installed on `PSModulePath`. Candidates estimate what might import. Check actual loaded paths separately.

```powershell
Get-ModulesWithVersionSortedIdentityClient -Name 'Az.Accounts','ExchangeOnlineManagement'
Get-ModuleImportCandidate -Name 'Az.Accounts','ExchangeOnlineManagement'
Get-Module -Name 'Az.Accounts','ExchangeOnlineManagement' | Select-Object Name, Version, Path
```

For a Windows PowerShell installation outside `PSModulePath`, supply an existing root directly. For example, on Windows check the current user's Documents folder.

```powershell
$root = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell/Modules'
if (Test-Path -LiteralPath $root -PathType Container) {
    Find-DLLInPSModulePath -Path $root -FileName Microsoft.Identity.Client.dll -ProductName '*'
}
```

`Get-ModulesWithDependency` relies on PSResourceGet file-list metadata. `Test-DPLibraryConflict` checks loaded modules in the current session. Neither provides a complete disk inventory.

## Run the safe issue repro tests

The safe repro task prepares the built module output and runs integration tests
while excluding tests tagged `LiveRepro`.

```powershell
pwsh -NoProfile -NonInteractive -File ./tools/Invoke-DLLPickleBuild.ps1 -Task IssueReproTest
```

The tests write Pester output under `artifacts\testOutput`. Individual
scenario tests also return structured JSON in temporary paths while they run.

## Run live repro tests

Live repro tests are skipped unless the `DLLPICKLE_RUN_LIVE_REPRO` environment
variable is set to `1`.

```powershell
$env:DLLPICKLE_RUN_LIVE_REPRO = '1'
pwsh -NoProfile -NonInteractive -File ./tools/Invoke-DLLPickleBuild.ps1 -Task IssueReproTest
Remove-Item Env:\DLLPICKLE_RUN_LIVE_REPRO -ErrorAction SilentlyContinue
```

Live tests may import installed copies of modules such as
ExchangeOnlineManagement, Microsoft.Graph.Authentication, Az.Storage, and
PowerShellEditorServices.Commands. They are intended for maintainer-controlled
diagnostics because they depend on the local host, installed module versions,
and optional service authentication.

## Run a VS Code host repro

Use the VS Code task named `IssueReproTest-Live` from the integrated PowerShell
terminal to compare VS Code host behavior with a regular terminal session.

## Compare two scenario results

When evaluating a fix, capture a baseline JSON result and a candidate JSON
result, then compare them with:

```powershell
. .\tests\Integration\Compare-DLLPickleScenarioResult.ps1
Compare-DLLPickleScenarioResult -BaselinePath .\before.json -CandidatePath .\after.json
```

The comparison shows changed step outcomes and final loaded assembly
differences by name, version, and location.

## Common loader errors

### `Unsupported PowerShell runtime` or `CLR mismatch`

On unreleased `main`, preload rejects undeclared lines (including 7.7) and CLR mismatches before loading the bundle. Check `$PSHOME` and `[Environment]::ProcessPath` alongside the versions above. Use a matching stock runtime within its support lifetime. Never copy or rename another framework directory to bypass this check.

### Missing binary directory

If Gallery 2.4.0 is missing `bin/net8.0`, reinstall that exact version from a fresh session and verify the loaded path again. Reinstalling 2.4.0 cannot supply a multitarget build.

```powershell
Install-PSResource -Name DLLPickle -Version 2.4.0 -Scope CurrentUser -Reinstall
```

For a development checkout, `Binary directory not found for target framework` indicates a missing selected payload. Follow the [build prerequisites](https://github.com/SamErde/DLLPickle/blob/main/.github/CONTRIBUTING.md), then run from the repository root in a fresh session. Import the prepared output only after the build succeeds.

```powershell
pwsh -NoProfile -NonInteractive -File ./tools/Invoke-DLLPickleBuild.ps1 -Task PrepareModuleOutput
if ($LASTEXITCODE -eq 0) {
    Import-Module ./module/DLLPickle/DLLPickle.psd1 -PassThru
}
```

## Current issue-specific findings

### Issue #156: Graph Authentication and ExchangeOnlineManagement

DLLPickle packages exact MSAL managed-family pins (`Microsoft.Identity.Client`
and friends) for the supported base profile. The issue repro tests assert that
the protected import path keeps the broker/MSAL line aligned to avoid
`WithBroker` missing-method failures across mixed imports.

`Azure.Core` is intentionally not preloaded on any supported ALC-capable
profile. The original `Azure.Core` preload (#183) was scoped to Windows
PowerShell (net48), which 2.0 no longer supports. On the supported .NET runtimes, Graph, Exchange,
and Teams resolve a compatible `Azure.Core` themselves, and preloading it breaks
`Connect-AzAccount` (see the Az.Accounts note below).

For sessions that need Exchange Online, Microsoft Teams, Microsoft Graph, and
Az.Accounts imported together, use:

```powershell
Import-Module DLLPickle
Import-DPBaseProfile
```

This imports the validated base profile order:

1. `ExchangeOnlineManagement`
1. `MicrosoftTeams`
1. `Microsoft.Graph.Authentication`
1. `Az.Accounts`

### Connect-AzAccount and the Azure.Core load context

Earlier 2.0 builds preloaded `Azure.Core` into the default load context, which
broke `Connect-AzAccount` with:

```text
Method not found: 'System.Threading.Tasks.Task`1<Azure.Identity.AuthenticationRecord>
Azure.Identity.InteractiveBrowserCredential.AuthenticateAsync(Azure.Core.TokenRequestContext,
System.Threading.CancellationToken)'.
```

Az.Accounts 5.x isolates its Azure SDK stack in a private
`AssemblyLoadContext` (`AzSharedAssemblyLoadContext`). A preloaded `Azure.Core`
in the default context splits the identity of `Azure.Core.TokenRequestContext`
across the two load contexts, so Az's `InteractiveBrowserCredential` method
signature no longer matches its caller.

Gallery 2.4.0 and the development build exclude `Azure.Core` from the
preload bundle. This avoids that specific collision. Authentication can still
fail if other modules load conflicting Azure SDK assemblies. Reproduce in
`pwsh -NoProfile`, check import order and isolate Az authentication in a
separate process if needed. `SkipLibraries` cannot control another module's
assemblies or unload a resident copy.

### Issue #174: Az.Storage and ExchangeOnlineManagement OData

Az.Storage (9.6.1) loads `Microsoft.OData.Core` 7.6.4 at import; ExchangeOnlineManagement
(3.9.2) needs 7.22.0 for its `Get-EXO*` cmdlets. Both load into the **default**
`AssemblyLoadContext` and are strong-named, so the two versions cannot coexist in one
process. A 2026-06-01 runtime probe confirmed that **both import orders fail**:

- Az.Storage first, then `Get-EXO*` &rarr; fails (wants 7.22.0, but 7.6.4 is already loaded).
- ExchangeOnlineManagement first, then `Import-Module Az.Storage` &rarr; fails (wants 7.6.4, but 7.22.0 is already loaded).

DLLPickle cannot resolve this by preloading — preloading either version breaks the other
module — so the OData assemblies stay on the block list. As of **2.2.0**, run
`Test-DPLibraryConflict` to reliably check the current session and warn (with the reason and
the workaround below) whenever both modules are loaded. `Import-DPLibrary` warns if the pair is
already loaded when preloading finishes. It does not watch later assembly loads; run
`Test-DPLibraryConflict` after subsequent module imports when you need to recheck the session.

**Workaround:** run the Az.Storage and ExchangeOnlineManagement (`Get-EXO*`) work in separate
PowerShell processes so each process has its own assembly load context. A separate runspace in
the *same* process does **not** help (the conflict is process-wide). The safe repro tests keep
this scenario visible but do not treat OData preloading as a supported fix.
