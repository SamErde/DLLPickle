---
document type: module
Help Version: 0.6.2
HelpInfoUri: https://day3bits.com/DLLPickle
Locale: en-US
Module Guid: 4676d9bf-eb37-4a1b-8582-90f7dd9ba726
Module Name: DLLPickle
ms.date: 01/11/2026
PlatyPS schema version: 2024-05-01
title: DLLPickle Module
---

## DLLPickle Module

## Description

A PowerShell module that helps you get un-stuck from version conflicts that occur when using modules that depend on different versions of the same dependency (such as the Microsoft Authentication Library (MSAL)).

## DLLPickle

### [Get-DPConfig](DLLPickle/Get-DPConfig.md)

Gets the current DLLPickle configuration.

### [Set-DPConfig](DLLPickle/Set-DPConfig.md)

Sets DLLPickle configuration options.

### [Find-DLLInPSModulePath](DLLPickle/Find-DLLInPSModulePath.md)

The bare command searches for Microsoft Identity products. In the development
version, `-FileName` without `-ProductName` searches by filename alone.
`-NewestVersion` keeps every path tied for the highest numeric file version.

### [Get-ModuleImportCandidate](DLLPickle/Get-ModuleImportCandidate.md)

Estimates the import candidate for a given module name.

### [Get-DPModuleDll](DLLPickle/Get-DPModuleDll.md)

Lists matching DLL files in selected installations (unreleased).

### [Get-DPLoadedAssembly](DLLPickle/Get-DPLoadedAssembly.md)

Lists loaded assembly instances in the current process and their load contexts (unreleased).

### [Find-DPPackageFileEntry](DLLPickle/Find-DPPackageFileEntry.md)

Lists each matching path recorded by an installed module package (unreleased).

### [Get-ModulesWithDependency](DLLPickle/Get-ModulesWithDependency.md)

Summarizes the first matching entry per resource per request.
Deprecated in the next release.

### [Get-ModulesWithVersionSortedIdentityClient](DLLPickle/Get-ModulesWithVersionSortedIdentityClient.md)

Summarizes packaged `Microsoft.Identity.Client.dll` versions by candidate.
Deprecated in the next release.

### [Import-DPLibrary](DLLPickle/Import-DPLibrary.md)

Imports DLLPickle dependency libraries.

### [Import-DPBaseProfile](DLLPickle/Import-DPBaseProfile.md)

Runs `Import-DPLibrary` and imports the validated base-profile modules (Exchange Online, Microsoft Teams, Microsoft Graph, and Az.Accounts) in a known-good order.

### Test-DPLibraryConflict

Reports known-incompatible module combinations loaded in the current session (for example the Az.Storage + ExchangeOnlineManagement OData conflict, issue #174), with the reason and the separate-process workaround. _(The per-command help page is generated during the in-progress `Microsoft.PowerShell.PlatyPS` migration.)_

## Archived Commands

The following pages are retained for historical reference and migration guidance.

### [Get-DLLsInModulePath (Archived)](DLLPickle/Get-DLLsInModulePath.md)

Replaced by `Find-DLLInPSModulePath`.

### [Get-ModuleImportOrder (Archived)](DLLPickle/Get-ModuleImportOrder.md)

Replaced by `Get-ModulesWithVersionSortedIdentityClient`.
