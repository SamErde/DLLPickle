function Format-DPConflictWarning {
    <#
    .SYNOPSIS
        Describes the risk of a name match without diagnosing a runtime failure.
    .PARAMETER Conflict
        A validated matching rule.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [object]$Conflict
    )

    $Names = $Conflict.modules -join ' + '
    $Pair = [Collections.Generic.HashSet[string]]::new([string[]]$Conflict.modules, [StringComparer]::OrdinalIgnoreCase)
    $Lines = @(
        "DLLPickle matched a known conflict rule for '$Names'."
        if ($Conflict.modules.Count -eq 2 -and $Pair.Contains('Az.Storage') -and
            $Pair.Contains('ExchangeOnlineManagement') -and [StringComparer]::OrdinalIgnoreCase.Equals($Conflict.assembly, 'Microsoft.OData.Core')) {
            'In affected versions, incompatible Microsoft.OData.Core requirements mean Get-EXO commands may fail.'
            'Run these workloads in separate PowerShell processes.'
        } else {
            'A name match alone cannot establish whether the loaded versions conflict.'
            if ($Conflict.reason) { $Conflict.reason }
            if ($Conflict.workaround) { "Workaround: $($Conflict.workaround)" }
        }
        if ($Conflict.issue) { "Details: https://github.com/SamErde/DLLPickle/issues/$($Conflict.issue)" }
    )
    $Lines -join [Environment]::NewLine
}
