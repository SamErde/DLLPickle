function Test-DPDllPathAlias {
    <#
    .SYNOPSIS
    Distinguishes case aliases from separate entries for two case-insensitively equal DLL paths.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Left,

        [Parameter(Mandatory)]
        [string]$Right
    )

    if ($Left.Equals($Right, [StringComparison]::Ordinal)) { return $true }
    # File names come from enumeration, but parent spelling may come from the caller.
    if (![string]::Equals([IO.Path]::GetFileName($Left), [IO.Path]::GetFileName($Right), [StringComparison]::Ordinal)) {
        return $false
    }

    $A = [IO.FileInfo]::new($Left).Directory
    $B = [IO.FileInfo]::new($Right).Directory
    $Options = [IO.EnumerationOptions]::new()
    $Options.MatchCasing = [IO.MatchCasing]::CaseInsensitive
    $Options.AttributesToSkip = 0
    $Options.IgnoreInaccessible = $false
    while ($A.Parent -and !$A.FullName.Equals($B.FullName, [StringComparison]::Ordinal)) {
        if (!$A.Name.Equals($B.Name, [StringComparison]::Ordinal)) {
            # Look up just the differing component, never recurse into its siblings.
            if ($A.Name.IndexOfAny([char[]]'*?') -ge 0) { return $false }
            $Count = 0
            foreach ($Entry in $A.Parent.EnumerateDirectories($A.Name, $Options)) {
                if (++$Count -gt 1) { return $false }
            }
            if (!$Count) { return $false }
        }
        $A = $A.Parent
        $B = $B.Parent
    }
    return $true
}
