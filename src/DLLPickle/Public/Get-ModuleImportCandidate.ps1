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
        $Comparer = if ($IsLinux) { [StringComparer]::Ordinal } else { [StringComparer]::OrdinalIgnoreCase }
        $Seen = [System.Collections.Generic.HashSet[string]]::new($Comparer)

        $ModulePaths = foreach ($Path in $env:PSModulePath -split [IO.Path]::PathSeparator) {
            if (![IO.Path]::IsPathFullyQualified($Path)) { continue }
            $PathScope = Get-DPModulePathScope -Path $Path
            if ($Scope -eq 'Any' -or $Scope -eq $PathScope) {
                [pscustomobject]@{ Path = $Path; Scope = $PathScope }
            }
        }
    } # end begin

    process {
        foreach ($ModuleName in ($Name ?? @(''))) {
            if (!$Seen.Add($ModuleName)) { continue }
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

                # Get-Module can return copies from every root, including duplicate versions.
                $Available ??= @(Get-Module -Name $ModuleName -ListAvailable)
                $Candidate = $Available |
                    Where-Object {
                        if ($_.Name -ne $ModuleName -or ![IO.Path]::IsPathFullyQualified($_.ModuleBase)) { return $false }
                        $Relative = [IO.Path]::GetRelativePath($Folder.FullName, $_.ModuleBase)
                        $Base = [IO.DirectoryInfo]::new($_.ModuleBase)
                        ($Relative -eq '.' -or $Relative -eq $_.Version.ToString()) -and $Base.Exists -and !$Base.LinkTarget
                    } |
                    Sort-Object -Property Version -Descending |
                    Select-Object -First 1
                if ($Candidate) {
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
