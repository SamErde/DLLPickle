function Test-DPLibraryConflict {
    <#
    .SYNOPSIS
        Deprecated. Warns about known combinations of loaded module names.
    .DESCRIPTION
        Equivalent to Find-DPModuleConflict -Warn. Each call warns before returning
        matching rules. -WarningAction Stop can prevent output. Use Find-DPModuleConflict
        for quiet inspection. The command remains through the first major release
        containing its replacement. Missing or invalid catalogs now produce errors.
    .PARAMETER KnownConflictsPath
        Literal path to a JSON rule array. See Find-DPModuleConflict for the schema.
    .OUTPUTS
        DLLPickle.ModuleConflict. A rule match cannot establish version compatibility.
    .EXAMPLE
        Test-DPLibraryConflict -ErrorAction Stop

        Warn about matching rules and stop on catalog errors.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$KnownConflictsPath
    )

    $PSDefaultParameterValues = @{ Disabled = $true }
    $Options = @{}
    if ($PSBoundParameters.ContainsKey('KnownConflictsPath')) {
        $Options.KnownConflictsPath = $KnownConflictsPath
    }
    Find-DPModuleConflict -Warn @Options
}
