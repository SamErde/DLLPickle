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

    $Search = @{ LiteralPath = $ModuleBase }
    if (!$LegacyFilter) {
        $PSDefaultParameterValues = @{ Disabled = $true }
    }
    & {
        if ($LegacyFilter) {
            # The MSAL summary historically combines provider filtering with PowerShell equality.
            Get-ChildItem @Search -File -Filter $FileName -Recurse -Force -FollowSymlink:$false
        } else {
            # A reparse point can be a readable local file or directory. Check for
            # actual redirects before descending rather than filtering by attribute.
            $Pending = [System.Collections.Generic.Stack[string]]::new()
            $Pending.Push($Search.LiteralPath)
            while ($Pending.Count) {
                # A directory can change after its parent was enumerated.
                $Directory = [IO.DirectoryInfo]::new($Pending.Pop())
                if (!$Directory.Exists -or $Directory.LinkTarget) {
                    throw "Directory changed or became unavailable during inspection: '$($Directory.FullName)'."
                }
                foreach ($Entry in (Get-DPInstallationEntry -LiteralPath $Directory.FullName)) {
                    if ($Entry -is [IO.DirectoryInfo]) {
                        if (!$Entry.LinkTarget) { $Pending.Push($Entry.FullName) }
                    } else {
                        $Entry
                    }
                }
            }
        }
    } |
        ForEach-Object {
            if ($_.LinkTarget) { return }
            if ($LegacyFilter) {
                if ($_.Name -ne $FileName) { return }
            } elseif (!$_.Name.Equals($FileName, [StringComparison]::OrdinalIgnoreCase)) { return }

            # On Unix, -File includes pipes and devices. Reading their metadata can block.
            if (!$IsWindows -and !$LegacyFilter -and $_.FullName.Contains('\')) {
                if (!(Test-DPUnixRegularFile -LiteralPath $_.FullName)) { return }
            } elseif (!$IsWindows) {
                $Item = $_
                if (!$LegacyFilter) {
                    $Item = Get-Item -LiteralPath "FileSystem::$($_.FullName)" -Force -ErrorAction Stop
                    if (!$_.FullName.Equals($Item.FullName, [StringComparison]::Ordinal)) {
                        throw "Cannot inspect the literal file '$($_.FullName)'."
                    }
                }
                $Kind = $Item.UnixStat.ItemType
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
