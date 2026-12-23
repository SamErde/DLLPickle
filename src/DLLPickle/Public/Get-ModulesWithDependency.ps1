function Get-ModulesWithDependency {
    <#
    .SYNOPSIS
    Summarizes the first listed file per installed module. Deprecated in favor of Find-DPPackageFileEntry.

    .DESCRIPTION
    For each requested filename, searches PSResourceGet module file lists in their recorded order.
    Missing lists are silently skipped. Retrieval errors stop that query. A listed name alone cannot
    establish a dependency. Only the first exact match is checked for its file version.
    A recorded Modules root implies a Name/Version subdirectory. Other locations are package directories.
    A missing, unsafe or unreadable path or a file without a numeric file version produces a
    nonterminating error and a null DependencyVersion.
    Use -ErrorAction Stop to stop instead. Keep installations stable during the lookup.
    Links below the installation and nonregular files are rejected. Unix requires /usr/bin/test or /bin/test.
    This command remains available throughout the first major release containing its replacement.

    .PARAMETER FileName
    One exact leaf filename, matched case-insensitively. Pipeline input binds by value.

    .INPUTS
    System.String

    .OUTPUTS
    Microsoft.PowerShell.PSResourceGet.UtilClasses.PSResourceInfo
    Adds DependencyPath and DependencyVersion. Sorted by descending dependency version and name.
    Unsafe entries retain the recorded path when a full path cannot be constructed safely.

    .EXAMPLE
    Get-ModulesWithDependency -FileName Microsoft.Identity.Client.dll
    Deprecated compatibility example. The table shows the filename from DependencyPath and the file version.

    .EXAMPLE
    Find-DPPackageFileEntry -FileName Microsoft.Identity.Client.dll
    Migrate to one result per distinct recorded path. Inspect Package for the original resource.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline)]
        [ValidateNotNullOrEmpty()]
        [string]$FileName
    )

    process {
        $Names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $null = $Names.Add($FileName)
        $Packages = Get-DPPackageInventory
        $Rows = foreach ($Package in $Packages) {
            $Entry = Get-DPPackageFileMatch $Package $Names | Select-Object -First 1
            if (!$Entry) { continue }

            $Base = $Package.InstalledLocation
            $Path = $Entry.RelativePath
            Write-Verbose "DependencyPath: $Path"
            $Version = $null
            try {
                $Parts = $Path.Split([char[]]'\/')
                # Reject drive and provider prefixes even when reading Windows entries on Unix.
                if (![IO.Path]::IsPathFullyQualified($Base) -or !$Parts[0] -or
                    ($IsWindows -and $Path.Contains(':')) -or
                    $Path -match '^[a-z]:|^[^\\/]+:[\\/]|^(?:[^\\/]+\\)?[^\\/]+::') {
                    throw 'Expected a relative file entry below an absolute installation.'
                }
                $Base = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Base))
                # PSResourceGet can record the shared Modules root. Walk the derived
                # directories through the same link checks, never retry at the root.
                if ([IO.Path]::GetFileName($Base) -eq 'Modules') {
                    $Name = $Package.Name
                    if ([string]::IsNullOrWhiteSpace($Name) -or $Name -in '.', '..' -or
                        $Name.IndexOfAny([char[]]'\/:') -ge 0 -or $Name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or
                        $Package.Version -isnot [version]) {
                        throw 'Expected a module name and numeric version.'
                    }
                    $Parts = @($Name, $Package.Version.ToString()) + $Parts
                }
                if ($Parts -contains '..' -or ($IsWindows -and $Parts.Where({ !$_.Equals('.') -and $_ -match '[ .]\z' }))) {
                    throw 'Expected a relative file entry below an absolute installation.'
                }
                $Path = [IO.Path]::GetFullPath(($Parts -join [IO.Path]::DirectorySeparatorChar), $Base)
                # A direct version directory in the standard layout must agree
                # with the resource, even if a different installation has the file.
                $Directory = [IO.DirectoryInfo]::new($Base)
                $DirectoryVersion = $null
                if ($Directory.Parent.Parent.Name -eq 'Modules' -and
                    [version]::TryParse($Directory.Name, [ref]$DirectoryVersion)) {
                    $Comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
                    if (![string]::Equals($Directory.Parent.Name, $Package.Name, $Comparison) -or
                        $DirectoryVersion -ne $Package.Version) {
                        throw 'The installation directory does not match the recorded module name and version.'
                    }
                }
                # Trust the installation root, but never traverse a redirect below it.
                $Current = $Base
                foreach ($Part in $Parts) {
                    $Current = [IO.Path]::Combine($Current, $Part)
                    $Attributes = [IO.File]::GetAttributes($Current)
                    if ($Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)) { throw 'Linked package entry.' }
                }
                if ($Attributes.HasFlag([IO.FileAttributes]::Directory) -or
                    (!$IsWindows -and !(Test-DPUnixRegularFile -LiteralPath $Path))) {
                    throw 'Expected a regular file.'
                }
                $Info = [Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
                if (![version]::TryParse([string]$Info.FileVersion, [ref]$Version)) {
                    throw 'Expected a numeric file version.'
                }
            } catch {
                Write-Error -Message "Cannot read '$Path' for $($Package.Name): $_" -Category ReadError -TargetObject $Path
            }
            # PSObject.Copy shares the resource's extended members between requests.
            $Row = [object].GetMethod('MemberwiseClone', [Reflection.BindingFlags]'Instance,NonPublic').Invoke($Package, $null)
            Add-Member -InputObject $Row -NotePropertyName DependencyPath -NotePropertyValue $Path
            Add-Member -InputObject $Row -NotePropertyName DependencyVersion -NotePropertyValue $Version
            $Row.PSObject.TypeNames.Insert(0, 'DLLPickle.PSResourceInfo')
            $Row
        }
        $Rows | Sort-Object -Property DependencyVersion, Name -Descending
    }
}
