function Get-DPModuleDll {
    <#
    .SYNOPSIS
    Compares copies of one DLL in selected module installations.

    .DESCRIPTION
    Returns one row per distinct matching path without importing the selected modules or loading their DLLs.
    Keep the selected installations stable during inspection.
    Results sort by descending numeric file version (unknown last), then module name and full path.
    A missing or inaccessible installation produces a nonterminating error. Use -ErrorAction Stop for
    complete results and -Verbose to see successful searches without a match.
    Searches skip linked files and directory links. On Unix only regular files are inspected.
    For a Unix path containing a literal backslash, the system test utility must be available
    at /usr/bin/test or /bin/test to verify the file type.
    If the Unix file type cannot be determined, the command reports a read error and omits
    all rows from that installation.
    If selected installations overlap, the closest module base owns the file. Ties use module name,
    then full path in ordinal order. If both match, the highest supplied module version wins.
    An inaccessible assembly identity raises a read error and leaves the file visible unless you use
    -ErrorAction Stop. A native DLL has no managed identity.
    File inventory cannot predict runtime binding, compatibility or a safe import order.

    .PARAMETER ModuleName
    Literal module names. Get-ModuleImportCandidate estimates the installation for each name.

    .PARAMETER InputObject
    A file-backed PSModuleInfo. Pipe only an installation with its own directory.
    The command inspects that exact installation without resolving the module name again.
    It rejects a configured PSModulePath search root as the installation directory,
    including normalized paths and case aliases. It reads local search root metadata
    to reject direct link targets too. It does not trace link chains or alternate mounts.

    .PARAMETER FileName
    Literal DLL filename including the extension. Matching ignores case. Paths and patterns are invalid.

    .INPUTS
    System.Management.Automation.PSModuleInfo

    .OUTPUTS
    DLLPickle.ModuleDll. FileVersion and AssemblyVersion are nullable versions. FileVersionRaw preserves
    the original file version text. Use Format-List * to inspect full paths and product and assembly metadata.

    .EXAMPLE
    Get-DPModuleDll -ModuleName Az.Accounts, ExchangeOnlineManagement -FileName Microsoft.Identity.Client.dll
    Compare individual MSAL copies in the estimated import candidates.

    .EXAMPLE
    Get-Module -ListAvailable -Name Az.Accounts | Get-DPModuleDll -FileName Azure.Core.dll | Format-List *
    Inspect Azure.Core.dll in all returned installations.
    #>
    [CmdletBinding(PositionalBinding = $false)]
    [OutputType('DLLPickle.ModuleDll')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Name')]
        [AllowNull()]
        [AllowEmptyString()]
        [string[]]$ModuleName,

        [Parameter(Mandatory, ValueFromPipeline, ParameterSetName = 'Installation')]
        [System.Management.Automation.PSModuleInfo]$InputObject,

        [Parameter(Mandatory)]
        [ValidateScript({
                $_ -notmatch '[\x00\\/:*?\[\]]' -and $_.Length -gt 4 -and $_.EndsWith('.dll', [StringComparison]::OrdinalIgnoreCase)
            }, ErrorMessage = 'FileName must be a literal DLL filename without paths or wildcard patterns.')]
        [string]$FileName
    )

    begin {
        # Public parameters are bound. Keep internal defaults from overriding error handling.
        $PSDefaultParameterValues = @{ Disabled = $true }
        $IsSearchRoot = {
            param([IO.DirectoryInfo]$Directory, [switch]$IncludeLinkTargets)
            $Location = [IO.Path]::TrimEndingDirectorySeparator($Directory.FullName)
            foreach ($Root in $env:PSModulePath -split [IO.Path]::PathSeparator) {
                if (![IO.Path]::IsPathFullyQualified($Root)) { continue }
                $RootPath = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Root))
                if ($Location.Equals($RootPath, [StringComparison]::OrdinalIgnoreCase) -and
                    (Test-DPDllPathAlias -Left $Location -Right $RootPath -Directory)) {
                    return $true
                }

                # Inspect only the configured entry, without following chains or probing UNC paths.
                if (!$IncludeLinkTargets) { continue }
                if ($IsWindows -and ($RootPath[1] -ne ':' -or
                        [IO.DriveInfo]::new($RootPath).DriveType -eq [IO.DriveType]::Network)) { continue }
                $Entry = [IO.DirectoryInfo]::new($RootPath)
                $Target = $Entry.LinkTarget
                if (!$Target -or !$Entry.Parent) { continue }
                $TargetPath = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Target, $Entry.Parent.FullName))
                if ($IsWindows -and $TargetPath[1] -ne ':') { continue }
                if ($Location.Equals($TargetPath, [StringComparison]::OrdinalIgnoreCase) -and
                    (Test-DPDllPathAlias -Left $Location -Right $TargetPath -Directory)) {
                    return $true
                }
            }
            return $false
        }
        $CandidateOptions = @{}
        if ($PSBoundParameters.ContainsKey('ErrorAction')) {
            $CandidateOptions.ErrorAction = $PSBoundParameters.ErrorAction
        }
        $ByPath = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
        $Results = [System.Collections.Generic.List[object]]::new()
    }

    process {
        $Modules = if ($PSCmdlet.ParameterSetName -eq 'Name') {
            Get-ModuleImportCandidate -Name $ModuleName @CandidateOptions
        } else {
            $InputObject
        }
        foreach ($Module in $Modules) {
            # Use the same native values for validation, traversal and the returned row.
            # Extended properties can shadow the installation selected by Get-Module.
            $ModuleBase = $Module.PSBase.ModuleBase
            $Name = $Module.PSBase.Name
            $ModuleVersion = $Module.PSBase.Version
            # A named candidate can go stale while earlier installations are scanned.
            $Path = $Module.PSBase.Path
            $Base = if ($ModuleBase -and [IO.Path]::IsPathFullyQualified($ModuleBase)) { [IO.DirectoryInfo]::new($ModuleBase) }
            $Version = $null
            $LinkedVersionParent = $Base -and $Base.Parent -and [version]::TryParse($Base.Name, [ref]$Version) -and $Base.Parent.LinkTarget
            try {
                # A loose script in a shared search root does not own its siblings.
                $SharedBase = $Base -and (& $IsSearchRoot $Base -IncludeLinkTargets)
                # A module named 1.2 can sit directly below a linked search root.
                if ($LinkedVersionParent -and $Base.Name.Equals($Name, [StringComparison]::Ordinal)) {
                    $LinkedVersionParent = !(& $IsSearchRoot $Base.Parent)
                }
            } catch [IO.IOException], [UnauthorizedAccessException] {
                Write-Error "Cannot verify the installation root for '$Name' at '$ModuleBase': $_" -Category ReadError -TargetObject $ModuleBase
                continue
            }
            if (![string]::Equals($Module.ModuleBase, $ModuleBase, [StringComparison]::Ordinal) -or
                ![string]::Equals($Module.Path, $Path, [StringComparison]::Ordinal) -or
                !$Base.Exists -or !$Base.Parent -or $Base.LinkTarget -or
                $SharedBase -or $LinkedVersionParent -or
                !$Path -or ![IO.Path]::IsPathFullyQualified($Path) -or ![IO.File]::Exists($Path)) {
                Write-Error "No usable installation of '$Name' at '$ModuleBase'." -Category ObjectNotFound -TargetObject $Module
                continue
            }
            try {
                $Files = Get-DPDllFile -ModuleBase $ModuleBase -FileName $FileName -ErrorAction Stop
            } catch {
                Write-Error "Cannot inspect '$Name' at '$ModuleBase': $_" -Category ReadError -TargetObject $ModuleBase
                continue
            }
            if (!$Files) {
                Write-Verbose "No '$FileName' found in $ModuleBase."
                continue
            }
            foreach ($File in $Files) {
                if (!$ByPath.ContainsKey($File.FullName)) {
                    $ByPath[$File.FullName] = [System.Collections.Generic.List[object]]::new()
                }
                $PathGroup = $ByPath[$File.FullName]
                $Previous = $null
                foreach ($Row in $PathGroup) {
                    try {
                        $Alias = Test-DPDllPathAlias -Left $Row.FullName -Right $File.FullName
                    } catch [IO.IOException], [UnauthorizedAccessException] {
                        # The files may be readable even if a parent directory is not listable.
                        Write-Error "Cannot compare '$($Row.FullName)' and '$($File.FullName)': $_" -Category ReadError -TargetObject $File.FullName
                        continue
                    }
                    if ($Alias) {
                        $Previous = $Row
                        break
                    }
                }

                $RelativePath = [IO.Path]::GetRelativePath($ModuleBase, $File.FullName)
                if ($Previous) {
                    # Prefer the closest base, then ordinal name and spelling. Reuse the file metadata.
                    $Order = $ModuleBase.Length.CompareTo($Previous.ModuleBase.Length)
                    if (!$Order) { $Order = [string]::CompareOrdinal($Previous.ModuleName, $Name) }
                    if (!$Order) { $Order = [string]::CompareOrdinal($Previous.FullName, $File.FullName) }
                    if (!$Order) { $Order = $ModuleVersion.CompareTo($Previous.ModuleVersion) }
                    if ($Order -gt 0) {
                        $Previous.ModuleName = $Name
                        $Previous.ModuleVersion = $ModuleVersion
                        $Previous.ModuleBase = $ModuleBase
                        $Previous.RelativePath = $RelativePath
                        $Previous.FullName = $File.FullName
                    }
                    continue
                }
                $Info = $File.VersionInfo
                $Identity = try {
                    [Reflection.AssemblyName]::GetAssemblyName($File.FullName)
                } catch [BadImageFormatException] {
                    # Native DLLs and malformed images can still have useful file metadata.
                    $null
                } catch [IO.IOException], [UnauthorizedAccessException] {
                    Write-Error "Cannot read assembly identity for '$($File.FullName)': $_" -Category ReadError -TargetObject $File.FullName
                    $null
                }
                $Row = [pscustomobject]@{
                    PSTypeName      = 'DLLPickle.ModuleDll'
                    ModuleName      = $Name
                    ModuleVersion   = $ModuleVersion
                    ModuleBase      = $ModuleBase
                    FileName        = $File.Name
                    RelativePath    = $RelativePath
                    FullName        = $File.FullName
                    FileVersion     = $File.FileVersion
                    FileVersionRaw  = if ($Info.FileVersion) { $Info.FileVersion }
                    ProductName     = if ($Info.ProductName) { $Info.ProductName }
                    ProductVersion  = if ($Info.ProductVersion) { $Info.ProductVersion }
                    AssemblyName    = if ($Identity.Name) { $Identity.Name }
                    AssemblyVersion = $Identity.Version
                }
                $PathGroup.Add($Row)
                $Results.Add($Row)
            }
        }
    }

    end {
        $Results.Sort([Comparison[object]] {
                param($Left, $Right)
                $Order = [System.Collections.Comparer]::DefaultInvariant.Compare($Right.FileVersion, $Left.FileVersion)
                if ($Order) { return $Order }
                $Order = [string]::CompareOrdinal($Left.ModuleName, $Right.ModuleName)
                if ($Order) { return $Order }
                return [string]::CompareOrdinal($Left.FullName, $Right.FullName)
            })
        $Results
    }
}
