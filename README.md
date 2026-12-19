<!-- markdownlint-configure-file { "MD033": false } -->
# 🥒 DLL Pickle

A PowerShell module that helps you get un-stuck from dependency version conflicts that can occur when connecting to multiple Microsoft online services.

<!-- badges-start -->
![GitHub top language](https://img.shields.io/github/languages/top/SamErde/DLLPickle)
[![Codacy Badge](https://app.codacy.com/project/badge/Grade/ae92f0d929de494690e712b68fb3b52c)](https://app.codacy.com/gh/SamErde/DLLPickle/dashboard?utm_source=gh&utm_medium=referral&utm_content=&utm_campaign=Badge_grade)
[![PRs Welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg?style=flat-square)](http://makeapullrequest.com)
[![PowerShell Gallery Version](https://img.shields.io/powershellgallery/v/DLLPickle?include_prereleases)](https://powershellgallery.com/packages/DLLPickle)
[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/11450/badge)](https://www.bestpractices.dev/projects/11450)
<!-- badges-end -->

<img src="https://raw.githubusercontent.com/SamErde/DLLPickle/main/assets/dllpickle.png" alt="A stressed pickle trying to explain the problem in their code to a rubber duck." width="400" />

## 🧑‍💻 Getting Started

### Prerequisites

Use PowerShell **Core 7.4 or later** to import the module. Import makes the commands available and may check for updates. Run `Import-DPLibrary` separately to preload dependencies.

- [Gallery 2.4.0](https://www.powershellgallery.com/packages/DLLPickle/2.4.0) uses only `bin/net8.0`. A newer host does not add another bundle.
- Unreleased `main` selects 7.4 / .NET 8, 7.5 / .NET 9 or 7.6 / .NET 10. Preload rejects unknown lines (including 7.7) and CLR mismatches. See the [development matrix](docs/generated/Support-Matrix.md) and [dated lifecycle assessment](docs/Architecture.md) before selecting a runtime.
- The proposed 3.0.0 transition still needs qualification and release approval.

### Installation

```powershell
Install-Module DLLPickle -RequiredVersion 2.4.0 -Scope CurrentUser
```

Or, with **Microsoft.PowerShell.PSResourceGet**:

```powershell
Install-PSResource -Name DLLPickle -Version 2.4.0 -Scope CurrentUser
```

### Using

Start a fresh session and preload **before importing service modules**. Check for failed result rows before connecting.

```powershell
Import-Module DLLPickle -RequiredVersion 2.4.0 -ErrorAction Stop && Import-DPLibrary
```

For diagnostic detail, add `-ShowLoaderExceptions -Verbose`.

### Commands

**Primary:**

- `Import-DPLibrary` — preload DLLPickle-managed assemblies in dependency-aware order.
- `Import-DPBaseProfile` — preload, then import the validated base-profile modules (Exchange Online, Teams, Graph, Az.Accounts) in a known-good order.
- `Test-DPLibraryConflict` — report known-incompatible module pairs loaded in the current session, with the workaround.
- `Get-DPConfig` / `Set-DPConfig` — view or change configuration (for example, show logo, skip libraries).

**Inspection helpers:**

- `Find-DLLInPSModulePath` — find DLLs across module paths, filtered by product metadata.
- `Get-ModuleImportCandidate` — estimate which installed module version would import.
- `Get-ModulesWithDependency` — list installed modules that package a given dependency.
- `Get-ModulesWithVersionSortedIdentityClient` — compare modules by packaged `Microsoft.Identity.Client.dll` version.

> From PowerShell Core, inspect Windows PowerShell installations outside `PSModulePath` with `Find-DLLInPSModulePath -Path` and an existing module root. `Get-ModulesWithDependency` relies on PSResourceGet file metadata. See [Troubleshooting](docs/Troubleshooting.md).

Full syntax and examples: [docs index](docs/index.md) · [command reference](docs/DLLPickle.md).

## 🥒 How It Works

Many PowerShell modules — Az, Exchange Online, Microsoft Graph, Teams, and more — bundle their own copy of the Microsoft Authentication Library (MSAL) and related DLLs. A shared assembly load context can load only one version per simple assembly name, so when two modules ship different versions you hit *"an assembly with the same name is already loaded"* and authentication breaks.

`Import-DPLibrary` loads bundled dependencies into the default context so later consumers can reuse them. Private contexts can use other versions. Keep ExchangeOnlineManagement and Az.Storage in separate PowerShell processes for the [OData conflict](docs/Troubleshooting.md).

For the full explanation (and the real-world issues that motivated it), read the [Deep Dive](docs/Deep-Dive.md).

Compatibility, versioning, and dependency details live in [DEPENDENCIES.md](docs/DEPENDENCIES.md).

## 📚 Documentation Map

- User guide and overview: [docs/index.md](docs/index.md)
- Deep technical explanation: [docs/Deep-Dive.md](docs/Deep-Dive.md)
- Troubleshooting and issue reproduction: [docs/Troubleshooting.md](docs/Troubleshooting.md)
- Full command reference: [docs/DLLPickle.md](docs/DLLPickle.md)
- Changelog and active work: [CHANGELOG.md](CHANGELOG.md)
- Architecture blueprint and planned enhancements: [docs/Architecture.md](docs/Architecture.md)
- Dependency, versioning, and supply-chain policy: [DEPENDENCIES.md](docs/DEPENDENCIES.md)
- Development profiles and lifecycle snapshot: [Support Matrix](docs/generated/Support-Matrix.md)
- Generated upstream evidence and explicit gaps: [Compatibility Evidence](docs/generated/Compatibility-Evidence.md)
- Contribution workflow: [.github/CONTRIBUTING.md](.github/CONTRIBUTING.md)
- Security vulnerability reporting: [SECURITY.md](SECURITY.md)
