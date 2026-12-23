function Get-DPInstallationFile {
    <#
    .SYNOPSIS
    Enumerates files below one literal module base without following links.
    #>
    [CmdletBinding()]
    [OutputType([IO.FileInfo])]
    param(
        [Parameter(Mandatory)]
        [string]$LiteralPath
    )

    # Even with -LiteralPath the PowerShell provider can substitute a matching
    # sibling when normalizing wildcard characters or correcting path casing.
    $Options = [IO.EnumerationOptions]@{
        RecurseSubdirectories = $true
        IgnoreInaccessible    = $false
        AttributesToSkip      = [IO.FileAttributes]::ReparsePoint
    }
    [IO.DirectoryInfo]::new($LiteralPath).EnumerateFiles('*', $Options)
}
