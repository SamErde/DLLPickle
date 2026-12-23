function Import-DPLibrary {
    <#
    .SYNOPSIS
    Preloads eligible dependencies from DLLPickle's local bundle.

    .DESCRIPTION
    Uses the PowerShell and CLR versions to select a framework directory. Excludes native
    files, host-provided assemblies and SkipLibraries. Orders candidates by local
    dependencies and appends unresolved entries alphabetically. This command does not
    download newer libraries or guarantee that a later module can use the selected version.

    Preview with -WhatIf -Verbose or confirm the complete operation with -Confirm.
    Preview validates the bundle, lists native PATH additions and intended loads,
    and returns no rows. Neither preview nor refusal consumes automatic warnings.
    With CheckForUpdates enabled, the first approved preload through either command
    checks after loading, once per DLLPickle module instance even if the lookup fails.
    Preview and refusal do not trigger checks. No updates are installed.
    Inspection is metadata-only. Verbose diagnostics identify incomplete dependency edges.

    Checks known combinations already loaded at the end of preload. Automatic checks share one warning attempt per rule ID until DLLPickle reloads. Use Find-DPModuleConflict after later imports.

    .PARAMETER ShowLoaderExceptions
    Show additional diagnostics for type load exceptions. The result retains available
    loader exceptions regardless of this switch. Use -Verbose for first-attempt details.

    .PARAMETER SuppressLogo
    Suppress the module logo.

    .INPUTS
    None.

    .EXAMPLE
    Import-DPLibrary -WhatIf -Verbose

    Review the plan. Use Import-DPModuleProfile to include ordered global imports.

    .EXAMPLE
    $Rows = @(Import-DPLibrary -SuppressLogo -ErrorAction Stop)
    $Rows | Where-Object Status -EQ Failed | Select-Object Path, Error, ErrorId, LoaderExceptions

    Inspect the results before importing service modules. Invalid or unreadable settings,
    an unsupported runtime or no eligible DLLs can stop setup.
    A missing settings file uses defaults. Per-file failures still return rows.

    .EXAMPLE
    Import-DPLibrary -ShowLoaderExceptions -Verbose

    Display first-attempt diagnostics and warnings for unresolved failures.

    .OUTPUTS
    DLLPickle.ImportDPLibraryResult

    Each selected file has a DLLName, Path, AssemblyName, AssemblyVersion, Status,
    LoadContext, AttemptCount, Error, ErrorId and LoaderExceptions. Path identifies
    the bundle candidate. LoadContext identifies the observed default context.

    .NOTES
    Already Loaded means a compatible assembly was present in the default context
    at entry. Imported means it appeared there during this call, possibly indirectly.
    Runtime Provided identifies a compatible runtime file without an observed load.
    Failed means preload failed for this file, even with -ErrorAction Stop.

    AttemptCount counts explicit load calls, including retries, and can be zero.
    Type load failures allow five attempts total. A successful retry can leave a
    verbose diagnostic from an earlier attempt. After failure retry in a fresh process.
    #>

    [CmdletBinding(SupportsShouldProcess)]
    [OutputType('DLLPickle.ImportDPLibraryResult')]
    param (
        [Parameter()]
        [switch]$ShowLoaderExceptions,
        [Parameter()]
        [switch]$SuppressLogo
    )

    $PSDefaultParameterValues = @{ Disabled = $true }
    $Plan = Get-DPPreloadPlan -Settings (Get-DPConfig -ErrorAction Stop)
    if ($PSCmdlet.ShouldProcess('current PowerShell process', $Plan.Description)) {
        Invoke-DPPreload -Plan $Plan -ShowLoaderExceptions:$ShowLoaderExceptions -SuppressLogo:$SuppressLogo
    }
}
