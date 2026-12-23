function Get-DPInstallationEntry {
    <#
    .SYNOPSIS
    Lists the immediate entries of a literal directory.
    #>
    [CmdletBinding()]
    [OutputType([IO.FileSystemInfo])]
    param(
        [Parameter(Mandatory)]
        [string]$LiteralPath
    )

    # The PowerShell provider can substitute a sibling when normalizing the path.
    [IO.DirectoryInfo]::new($LiteralPath).EnumerateFileSystemInfos()
}
