function Test-DPDllPathAlias {
    <#
    .SYNOPSIS
    Distinguishes case aliases from separate entries for two case-insensitively equal file or directory paths.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Left,

        [Parameter(Mandatory)]
        [string]$Right,

        [switch]$Directory
    )

    if ($Left.Equals($Right, [StringComparison]::Ordinal)) { return $true }
    if ($Directory) {
        # A differently cased search root may not exist on a case-sensitive volume.
        try {
            if (![IO.File]::GetAttributes($Right).HasFlag([IO.FileAttributes]::Directory)) { return $false }
        } catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] {
            return $false
        }
        $A = [IO.DirectoryInfo]::new($Left)
        $B = [IO.DirectoryInfo]::new($Right)
    } else {
        # File names come from enumeration, but parent spelling may come from the caller.
        if (![string]::Equals([IO.Path]::GetFileName($Left), [IO.Path]::GetFileName($Right), [StringComparison]::Ordinal)) {
            return $false
        }
        $A = [IO.FileInfo]::new($Left).Directory
        $B = [IO.FileInfo]::new($Right).Directory
    }

    # Visit ancestors first. Separate trees need no further checks below the split.
    $Components = [System.Collections.Generic.Stack[IO.DirectoryInfo]]::new()
    while ($A.Parent -and !$A.FullName.Equals($B.FullName, [StringComparison]::Ordinal)) {
        if (!$A.Name.Equals($B.Name, [StringComparison]::Ordinal)) { $Components.Push($A) }
        $A = $A.Parent
        $B = $B.Parent
    }

    $Options = [IO.EnumerationOptions]::new()
    $Options.MatchCasing = [IO.MatchCasing]::CaseInsensitive
    $Options.AttributesToSkip = 0
    $Options.IgnoreInaccessible = $false
    foreach ($Component in $Components) {
        # Look up just the differing component, never recurse into its siblings.
        # Unix permits literal * and ? in directory names. Compare those names in the
        # immediate parent without treating the caller's name as a search pattern.
        $Pattern = if ($Component.Name.IndexOfAny([char[]]'*?') -ge 0) { '*' } else { $Component.Name }
        $Count = 0
        foreach ($Entry in $Component.Parent.EnumerateDirectories($Pattern, $Options)) {
            if (!$Entry.Name.Equals($Component.Name, [StringComparison]::OrdinalIgnoreCase)) { continue }
            if (++$Count -gt 1) { return $false }
        }
        if (!$Count) {
            if ($Directory) { throw [IO.IOException]::new("Cannot verify directory '$($Component.FullName)'.") }
            return $false
        }
    }
    return $true
}
