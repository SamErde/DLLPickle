function Get-ModuleImportCandidate {
    <#
        .SYNOPSIS
        Estimates which installation PowerShell might import for each distinct name.

        .DESCRIPTION
        Selects the highest available version in the first eligible PSModulePath root.
        The result estimates selection without importing the module. Check Get-Module for loaded copies.
        Unresolved names produce nonterminating errors. Use -ErrorAction Stop to stop on the first error.

        .PARAMETER Name
        Literal module names as an array or strings from the pipeline.

        .PARAMETER Scope
        Limit selection to known CurrentUser or AllUsers roots. Any (default) also includes Unknown roots.
        Directory case must match the known root exactly. Windows drive-letter case is ignored.

        .OUTPUTS
        A full [System.Management.Automation.PSModuleInfo] object with a Scope and custom type name (DLLPickle.ModuleImportCandidate) added.

        .EXAMPLE
        Get-ModuleImportCandidate -Name "Pester"
        Estimates the import candidate for Pester from any scope.

        .EXAMPLE
        Get-ModuleImportCandidate "PSReadLine" -Scope CurrentUser
        Estimates the import candidate for PSReadLine only from the CurrentUser scope.

        .EXAMPLE
        "Pester", "PSReadLine" | Get-ModuleImportCandidate
        Estimates the import candidate for multiple modules from any scope.
        #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSModuleInfo])]
    param(
        [Parameter(Mandatory = $true, ValueFromPipeline = $true)]
        [AllowNull()]
        [AllowEmptyString()]
        [string[]]$Name,

        [Parameter(Mandatory = $false)]
        [ValidateSet('CurrentUser', 'AllUsers', 'Any')]
        [string]$Scope = 'Any'
    )

    begin {
        # Case sensitivity can vary by volume. Deduplicate exact requests and resolved installations separately.
        $Requested = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $Emitted = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)

        # Get-Module deduplicates search roots without regard to case, even on Linux.
        $SeenRoots = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $ModulePaths = foreach ($Path in $env:PSModulePath -split [IO.Path]::PathSeparator) {
            if (![IO.Path]::IsPathFullyQualified($Path)) { continue }
            $Shadowed = !$SeenRoots.Add([IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Path)))
            $PathScope = Get-DPModulePathScope -Path $Path
            if ($Scope -eq 'Any' -or $Scope -eq $PathScope) {
                [pscustomobject]@{ Path = $Path; Scope = $PathScope; Shadowed = $Shadowed }
            }
        }
    } # end begin

    process {
        foreach ($ModuleName in ($Name ?? @(''))) {
            if (!$Requested.Add($ModuleName)) { continue }
            if ([string]::IsNullOrWhiteSpace($ModuleName) -or $ModuleName -in '.', '..' -or
                $ModuleName -match '[\x00\\/:*?\[\]]') {
                Write-Error "Expected a literal module name, got '$ModuleName'." -Category InvalidArgument -TargetObject $ModuleName
                continue
            }
            $Candidate = $null
            $Available = $null
            foreach ($Root in $ModulePaths) {
                $Folder = [IO.DirectoryInfo]::new([IO.Path]::Combine($Root.Path, $ModuleName))
                if (!$Folder.Exists -or $Folder.LinkTarget) { continue }

                if ($Root.Shadowed) {
                    # An absolute lookup echoes the caller's casing. Use the stored spelling
                    # so that repeated aliases still identify the same installation.
                    $Lookup = $Folder.FullName
                    foreach ($Entry in $Folder.Parent.EnumerateDirectories($ModuleName, [IO.SearchOption]::TopDirectoryOnly)) {
                        $Lookup = $Entry.FullName
                        if ($Entry.Name.Equals($ModuleName, [StringComparison]::Ordinal)) { break }
                    }
                    $Lookup = $Lookup -replace '([`*?\[\]])', '`$1'
                    $AtRoot = @(Get-Module -Name $Lookup -ListAvailable -ErrorAction Ignore)
                } else {
                    # Before PowerShell 7.6, WildcardPattern.Escape leaves backticks unescaped.
                    $Available ??= @(Get-Module -Name ($ModuleName.Replace('`', '``')) -ListAvailable)
                    $AtRoot = $Available
                }
                $Candidate = $AtRoot |
                    Where-Object {
                        if ($_.Name -ne $ModuleName -or ![IO.Path]::IsPathFullyQualified($_.ModuleBase)) { return $false }
                        $DiscoveredFolder = [IO.Path]::Combine($Root.Path, $_.Name)
                        $Relative = [IO.Path]::GetRelativePath($DiscoveredFolder, $_.ModuleBase)
                        if ($Relative -ne '.' -and $Relative -ne $_.Version.ToString()) { return $false }
                        # A volume may alias different case or Unicode spellings. Require the discovered
                        # module file to exist through the requested spelling before accepting an alias.
                        if (!$ModuleName.Equals($_.Name, [StringComparison]::Ordinal)) {
                            $AliasPath = [IO.Path]::Join($Folder.FullName, $Relative, [IO.Path]::GetFileName($_.Path))
                            $AliasFile = [IO.FileInfo]::new($AliasPath)
                            if ($AliasFile.Directory.LinkTarget -or !$AliasFile.Exists -or $AliasFile.LinkTarget) { return $false }
                            # A second directory can contain a copy of the same manifest. If the requested
                            # spelling exists as its own directory entry, the other spelling is not an alias.
                            foreach ($Entry in $Folder.Parent.EnumerateDirectories($ModuleName, [IO.SearchOption]::TopDirectoryOnly)) {
                                if ($Entry.Name.Equals($ModuleName, [StringComparison]::Ordinal)) { return $false }
                            }
                        }
                        $Base = [IO.DirectoryInfo]::new($_.ModuleBase)
                        $Installation = if ($Relative -eq '.') { $Base } else { $Base.Parent }
                        # GetRelativePath folds case on Windows and macOS, even on case-sensitive volumes.
                        # The volume already matched. Ignore drive-letter casing when comparing directories.
                        $Offset = [IO.Path]::GetPathRoot($Folder.FullName).Length
                        $Base.Exists -and !$Base.LinkTarget -and !$Installation.LinkTarget -and
                        [string]::Equals($Installation.Parent.FullName.Substring($Offset), $Folder.Parent.FullName.Substring($Offset), [StringComparison]::Ordinal)
                    } |
                    Sort-Object -Property Version -Descending |
                    Select-Object -First 1
                if ($Candidate) {
                    if (!$Emitted.Add($Candidate.ModuleBase)) { break }
                    $Candidate | Add-Member -NotePropertyName Scope -NotePropertyValue $Root.Scope
                    $Candidate.PSObject.TypeNames.Insert(0, 'DLLPickle.ModuleImportCandidate')
                    $Candidate
                    break
                }
            }
            if (!$Candidate) {
                Write-Error "No usable installation of '$ModuleName' in PSModulePath (Scope: $Scope)." -Category ObjectNotFound -TargetObject $ModuleName
            }
        } # end foreach ModuleName
    } # end process
} # end function Get-ModuleImportCandidate
