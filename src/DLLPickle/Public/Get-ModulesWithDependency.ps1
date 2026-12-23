function Get-ModulesWithDependency {
    <#
    .SYNOPSIS
    Summarizes the first listed file per installed module. Deprecated in favor of Find-DPPackageFileEntry.

    .DESCRIPTION
    For each requested filename, searches PSResourceGet module file lists in their recorded order.
    Missing lists are silently skipped. Retrieval errors stop that query. A listed name alone cannot
    establish a dependency. Only the first exact match is checked for its file version.
    A missing, unsafe or unreadable path produces a nonterminating error and a null DependencyVersion.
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
        $Packages = @(Get-InstalledPSResource -ErrorAction Stop)
        $Rows = foreach ($Package in $Packages) {
            $Entry = Get-DPPackageFileMatch $Package $Names | Select-Object -First 1
            if (!$Entry) { continue }

            $Base = $Package.InstalledLocation
            $Path = $Entry.RelativePath
            Write-Verbose "DependencyPath: $Path"
            $Version = $null
            try {
                $Parts = $Path.Split([char[]]'\/')
                if (![IO.Path]::IsPathFullyQualified($Base) -or !$Parts[0] -or $Path.Contains(':') -or
                    $Parts -contains '..' -or ($IsWindows -and $Parts.Where({ !$_.Equals('.') -and $_ -match '[ .]\z' }))) {
                    throw 'Expected a relative file entry below an absolute installation.'
                }
                $Path = [IO.Path]::GetFullPath(($Parts -join [IO.Path]::DirectorySeparatorChar), $Base)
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
                $Version = [version]$Info.FileVersion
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
