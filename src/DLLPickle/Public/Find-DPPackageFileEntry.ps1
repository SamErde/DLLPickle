function Find-DPPackageFileEntry {
    <#
    .SYNOPSIS
    Finds recorded filenames in installed PSResourceGet module file lists.

    .DESCRIPTION
    Returns distinct matching paths per installation, including stale entries, without checking files.
    A listing cannot establish a runtime dependency. Results sort by module name, descending numeric
    module version and recorded path. No matches produce no rows. Missing or empty lists cause one
    coverage warning. Use -Verbose for details. Retrieval errors stop the query before output.

    .PARAMETER FileName
    Exact leaf filenames, including extensions. Matching ignores case and treats punctuation literally.

    .INPUTS
    System.String

    .OUTPUTS
    DLLPickle.PackageFileEntry
    ModuleName, ModuleVersion (System.Version), FileName, RelativePath, InstalledLocation and
    Package (the original PSResourceInfo). InstalledLocation can be a shared Modules root.

    .EXAMPLE
    Find-DPPackageFileEntry -FileName Microsoft.Identity.Client.dll
    A single installed package can list separate Core and Desktop copies.

    .EXAMPLE
    'Azure.Core.dll', 'Microsoft.Identity.Client.dll' | Find-DPPackageFileEntry -Verbose
    Search one inventory snapshot and identify modules without usable lists.
    #>
    [CmdletBinding()]
    [OutputType('DLLPickle.PackageFileEntry')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline)]
        [ValidateNotNullOrEmpty()]
        [ValidateScript({ $_.IndexOfAny([char[]]'\/') -lt 0 }, ErrorMessage = 'FileName must be a leaf filename without a path.')]
        [string[]]$FileName
    )

    begin {
        $Names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    }

    process {
        foreach ($Name in $FileName) { $null = $Names.Add($Name) }
    }

    end {
        $Packages = Get-DPPackageInventory
        $Seen = [Collections.Generic.HashSet[object]]::new()
        $Rows = [Collections.Generic.List[object]]::new()
        $Missing = 0
        foreach ($Package in $Packages) {
            if ($Package.Type -ne 'Module') { continue }
            $List = [string]$Package.AdditionalMetadata.FileList
            if ($List -notmatch '[^\s|]') {
                $Missing++
                Write-Verbose "No file list for $($Package.Name) $($Package.Version) at $($Package.InstalledLocation)."
                continue
            }
            foreach ($Entry in Get-DPPackageFileMatch $Package $Names) {
                $Key = [Tuple]::Create($Package.Name, $Package.Version, [string]$Package.Prerelease,
                    $Package.InstalledLocation, $Entry.RelativePath)
                if (!$Seen.Add($Key)) { continue }
                $Row = [pscustomobject]@{
                    PSTypeName        = 'DLLPickle.PackageFileEntry'
                    ModuleName        = $Package.Name
                    ModuleVersion     = $Package.Version
                    FileName          = $Entry.FileName
                    RelativePath      = $Entry.RelativePath
                    InstalledLocation = $Package.InstalledLocation
                    Package           = $Package
                }
                $Rows.Add($Row)
            }
        }
        if ($Missing) {
            Write-Warning "$Missing installed module record(s) lack file lists. Results may be incomplete. Use -Verbose for details."
        }
        $Rows.Sort([Comparison[object]]{
                param($Left, $Right)
                $Order = [StringComparer]::OrdinalIgnoreCase.Compare($Left.ModuleName, $Right.ModuleName)
                if (!$Order) { $Order = $Right.ModuleVersion.CompareTo($Left.ModuleVersion) }
                if (!$Order) { $Order = [StringComparer]::Ordinal.Compare($Left.RelativePath, $Right.RelativePath) }
                if (!$Order) { $Order = [StringComparer]::Ordinal.Compare($Left.InstalledLocation, $Right.InstalledLocation) }
                if (!$Order) { $Order = [StringComparer]::Ordinal.Compare($Left.Package.Prerelease, $Right.Package.Prerelease) }
                if (!$Order) { $Order = [StringComparer]::Ordinal.Compare($Left.ModuleName, $Right.ModuleName) }
                $Order
            })
        $Rows
    }
}
