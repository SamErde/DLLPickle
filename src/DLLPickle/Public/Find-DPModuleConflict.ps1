function Find-DPModuleConflict {
    <#
    .SYNOPSIS
        Finds known combinations of loaded module names.
    .DESCRIPTION
        Returns one rule when every name appears in ordinary Get-Module output.
        A match identifies a risk. It cannot establish that these versions conflict.
        No matches cannot establish compatibility. A missing or invalid catalog
        produces an error before any matches. Use -ErrorAction Stop to require success.
    .PARAMETER KnownConflictsPath
        Literal file path. Defaults to the shipped KnownConflicts.json. Supply a JSON
        array of rules with unique nonblank string IDs and arrays of at least two
        distinct nonblank module names. Comparisons ignore case.
    .PARAMETER Warn
        Write a warning for each match before returning objects. -WarningAction Stop
        can interrupt the command. Manual checks are independent of automatic warnings.
    .OUTPUTS
        DLLPickle.ModuleConflict. Each object retains all fields from its catalog rule.
    .EXAMPLE
        Find-DPModuleConflict -ErrorAction Stop | Select-Object Modules, Assembly, Workaround

        Inspect the current session after importing modules.
    .EXAMPLE
        Find-DPModuleConflict -KnownConflictsPath ./rules.json -Warn

        Check a custom catalog and warn on every match.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$KnownConflictsPath,

        [Parameter()]
        [switch]$Warn
    )

    $PSDefaultParameterValues = @{ Disabled = $true }
    try {
        if ($PSBoundParameters.ContainsKey('KnownConflictsPath') -and [string]::IsNullOrWhiteSpace($KnownConflictsPath)) {
            throw 'KnownConflictsPath must be a nonblank file path.'
        }
        $Rules = @(Get-DPKnownConflict -Path $KnownConflictsPath -Strict -ErrorAction Stop)
        $Names = @(Get-Module -ErrorAction Stop | Select-Object -ExpandProperty Name)
        $MatchesFound = @(Test-DPModuleConflict -Conflict $Rules -LoadedModule $Names)
    } catch {
        $PSCmdlet.WriteError($_)
        return
    }
    if ($Warn) {
        foreach ($Rule in $MatchesFound) {
            Write-Warning -Message (Format-DPConflictWarning -Conflict $Rule)
        }
    }
    foreach ($Rule in $MatchesFound) {
        $Rule.PSObject.TypeNames.Insert(0, 'DLLPickle.ModuleConflict')
        $Rule
    }
}
