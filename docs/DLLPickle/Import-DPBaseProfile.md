---
title: Migrating from Import-DPBaseProfile
---

## Description

Gallery 2.4.0 includes `Import-DPBaseProfile`. It can continue importing service
modules after a failed preload row. The next major version replaces it with
[Import-DPModuleProfile](Import-DPModuleProfile.md#description) without an alias.
Update scripts deliberately. The new command stops on incomplete or failed
preload, imports into the global session and reports hidden exports. Use
`Import-DPModuleProfile -WhatIf` with the unreleased version to preview changes.

For the [#343 MSAL conflict](../Troubleshooting.md), start a fresh process and
skip DLLPickle, including both profile commands and standalone preload.
