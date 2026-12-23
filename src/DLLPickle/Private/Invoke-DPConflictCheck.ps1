function Invoke-DPConflictCheck {
    <#
    .SYNOPSIS
        Attempts one advisory warning per matching ID for this module instance.
    .PARAMETER KnownConflictsPath
        Optional catalog override for isolated checks.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$KnownConflictsPath
    )

    $PSDefaultParameterValues = @{ Disabled = $true }
    try {
        if ($null -eq $script:DPConflictHandled) {
            $script:DPConflictHandled = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        }
        $Options = @{}
        if ($PSBoundParameters.ContainsKey('KnownConflictsPath')) {
            $Options.KnownConflictsPath = $KnownConflictsPath
        }
        $Rules = @(Find-DPModuleConflict @Options -Warn:$false -ErrorAction Stop)
        foreach ($Rule in $Rules) {
            if ($script:DPConflictHandled.Contains($Rule.id)) { continue }
            try {
                $Message = Format-DPConflictWarning -Conflict $Rule
                # Reserve before writing. A stopped warning still counts as an attempt.
                $null = $script:DPConflictHandled.Add($Rule.id)
                Write-Warning -Message $Message
            } catch {
                Write-Verbose "Conflict warning interrupted for '$($Rule.id)'. $_"
            }
        }
    } catch {
        Write-Verbose "Conflict check skipped. $_"
    }
}
