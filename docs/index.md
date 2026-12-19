# DLL Pickle

A PowerShell module that helps you get un-stuck from dependency version conflicts (aka DLL pickle) that often occur when trying to connect to multiple Microsoft services.

<!-- badges-start -->
![GitHub top language](https://img.shields.io/github/languages/top/SamErde/DLLPickle)
[![Codacy Badge](https://app.codacy.com/project/badge/Grade/ae92f0d929de494690e712b68fb3b52c)](https://app.codacy.com/gh/SamErde/DLLPickle/dashboard?utm_source=gh&utm_medium=referral&utm_content=&utm_campaign=Badge_grade)
[![PRs Welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg?style=flat-square)](http://makeapullrequest.com)
[![PowerShell Gallery Version](https://img.shields.io/powershellgallery/v/DLLPickle?include_prereleases)](https://powershellgallery.com/packages/DLLPickle)
<!-- badges-end -->

<!-- markdownlint-disable MD033 -->
<img src="https://raw.githubusercontent.com/SamErde/DLLPickle/main/assets/dllpickle.png" alt="A stressed pickle trying to explain the problem in their code to a rubber duck." width="400" />

## Getting started

Microsoft service modules can bundle different versions of the same identity library. Preloading a compatible set before importing those modules can avoid conflicts in the shared assembly load context. Finding a newer MSAL release starts review and testing. Publication depends on the [release gates](Architecture.md).

### Install Gallery 2.4.0

Use PowerShell Core 7.4 or later. [Version 2.4.0](https://www.powershellgallery.com/packages/DLLPickle/2.4.0) includes only `bin/net8.0`, even when run on a newer host.

```powershell
Install-PSResource -Name DLLPickle -Version 2.4.0 -Scope CurrentUser
```

In a fresh session, import exposes the commands and may check for updates. The `&&` operator runs preload only if import succeeds. Check for failed rows before loading service modules.

```powershell
Import-Module DLLPickle -RequiredVersion 2.4.0 -ErrorAction Stop && Import-DPLibrary
```

### Development builds

Unreleased `main` matches the exact PowerShell minor and CLR major (7.4/8, 7.5/9, 7.6/10). Preload rejects mismatches and undeclared lines including 7.7. The proposed 3.0.0 changes still require qualification and release approval. Loader mappings and CI pins alone cannot establish current Microsoft support.

## Documentation

- [Getting started](index.md#getting-started)
- [Troubleshooting and recovery](Troubleshooting.md)
- [Command reference](DLLPickle.md)
- [Deep Dive](Deep-Dive.md)
- [Architecture and release procedure](Architecture.md)
- [Dependency policy](DEPENDENCIES.md)
- [Development profiles and lifecycle snapshot](generated/Support-Matrix.md)
- [Compatibility evidence](generated/Compatibility-Evidence.md)
- [Changelog](https://github.com/SamErde/DLLPickle/blob/main/CHANGELOG.md)
- [Contributing](https://github.com/SamErde/DLLPickle/blob/main/.github/CONTRIBUTING.md)
- [Security policy](https://github.com/SamErde/DLLPickle/blob/main/SECURITY.md)

## Tracked Libraries

MSAL Latest Version: [![NuGet](https://img.shields.io/nuget/v/microsoft.identity.client.svg?style=flat-square&label=nuget&colorB=00b200)](https://www.nuget.org/packages/Microsoft.Identity.Client/)
