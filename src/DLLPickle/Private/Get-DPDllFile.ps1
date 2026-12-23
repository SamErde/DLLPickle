function Get-DPDllFile {
    <#
    .SYNOPSIS
    Reads file versions below a validated module base without following links.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ModuleBase,

        [Parameter(Mandatory)]
        [string]$FileName,

        [switch]$LegacyFilter
    )

    # The MSAL summary historically combines provider filtering with PowerShell equality.
    # A provider filter could discard case variants before the new command compares names.
    $Options = @{}
    if ($LegacyFilter) {
        $Options.Filter = $FileName
    } else {
        # Inherited Depth, Filter or Exclude values can silently hide matching files.
        $PSDefaultParameterValues = @{ Disabled = $true }
        # A Unix directory name containing :: can otherwise be parsed as a provider name.
        $ModuleBase = "FileSystem::$ModuleBase"
    }
    Get-ChildItem -LiteralPath $ModuleBase -File -Recurse -Force -FollowSymlink:$false @Options |
        ForEach-Object {
            if ($_.LinkTarget) { return }
            if ($LegacyFilter) {
                if ($_.Name -ne $FileName) { return }
            } elseif (!$_.Name.Equals($FileName, [StringComparison]::OrdinalIgnoreCase)) { return }

            # On Unix, -File includes pipes and devices. Reading their metadata can block.
            if (!$IsWindows) {
                $Kind = $_.UnixStat.ItemType
                if ($null -eq $Kind) {
                    Write-Error "Cannot determine file type for '$($_.FullName)'." -Category ReadError -TargetObject $_.FullName
                    return
                }
                if ($Kind -ne 'File') { return }
            }
            $Info = $_.VersionInfo
            $Version = $null
            $null = [version]::TryParse($Info.FileVersion, [ref]$Version)
            [pscustomobject]@{
                Name        = $_.Name
                FullName    = $_.FullName
                VersionInfo = $Info
                FileVersion = $Version
            }
        }
}
