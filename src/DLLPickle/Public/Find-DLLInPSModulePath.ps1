function Find-DLLInPSModulePath {
    <#
    .SYNOPSIS
        Finds files in module directories by filename or product metadata.

    .DESCRIPTION
        With neither search filter, finds *.dll files whose product contains Microsoft Identity.
        Specify -FileName to search without a product constraint. Add -ProductName to require both.
        Returns one row per distinct path. -NewestVersion retains every path tied for the highest
        numeric file version of each actual filename across the search. This reports files on disk
        and cannot establish which library will load or a safe import order.

    .PARAMETER ProductName
        Matches a substring or a wildcard pattern. Defaults to Microsoft Identity only when
        neither -FileName nor -ProductName is supplied.

    .PARAMETER FileName
        Matches the whole filename using PowerShell wildcards. Defaults to *.dll.

    .PARAMETER NewestVersion
        Groups by case-insensitive filename after filtering. A name with no numeric version
        produces a warning and no rows. Omit this switch to inspect all matching paths.

    .PARAMETER Path
        Literal directories to search recursively. Defaults to valid directories from PSModulePath.
        Selected roots may use aliases. During recursion, directory links and file links are skipped.

    .PARAMETER ExcludeDirectories
        Skip a file when its immediate parent directory has one of these names.

    .PARAMETER Scope
        Limits paths to CurrentUser, AllUsers, or Both. Unknown path classifications are included only when Scope is Both.

    .EXAMPLE
        Find-DLLInPSModulePath -ProductName "Microsoft Identity"

        Find all DLLs with 'Microsoft Identity' in their ProductName property within installed PowerShell module locations.

    .EXAMPLE
        Find-DLLInPSModulePath -FileName "Microsoft.IdentityModel*.dll"

        Find matching files regardless of product metadata.

    .EXAMPLE
        Find-DLLInPSModulePath -FileName 'Microsoft.IdentityModel*.dll' -ProductName 'Microsoft Identity'

        Restore the earlier combined filter explicitly.

    .EXAMPLE
        Find-DLLInPSModulePath -FileName Microsoft.Identity.Client.dll -NewestVersion

        Inspect all paths tied for the highest numeric file version.

    .INPUTS
        None. This function does not accept pipeline input.

    .OUTPUTS
        DLLPickle.ModuleDllInfo

        FileVersion retains the original text. ParsedFileVersion is a System.Version or null.
    #>

    [CmdletBinding()]
    [OutputType('DLLPickle.ModuleDllInfo')]
    param (
        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$ProductName = 'Microsoft Identity',

        # The file name pattern to search for. Supports wildcards. Defaults to '*.dll'.
        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$FileName = '*.dll',

        # Locations to search for DLLs. Defaults to all valid directories in the PSModulePath environment variable.
        [Parameter()]
        [string[]]$Path = @($env:PSModulePath -split [IO.Path]::PathSeparator | Where-Object { $_ }),

        # Directories to exclude from inspection so the process goes faster.
        [Parameter()]
        [string[]]$ExcludeDirectories = @('en-US', '.git'),

        # The module installation scope to search. Valid options are AllUsers, CurrentUser, or Both (default).
        [Parameter()]
        [ValidateSet('CurrentUser', 'AllUsers', 'Both')]
        [string]$Scope = 'Both',

        [switch]$NewestVersion
    )

    $PSDefaultParameterValues = @{ Disabled = $true }
    $ValidPaths = [System.Collections.Generic.List[string]]::new()
    foreach ($PathItem in $Path) {
        # PowerShell treats Unix backslashes as separators, even for a literal path.
        # Keep explicit PowerShell paths (.\lib, ..\lib, PSDrive paths) provider-relative.
        $UnixLiteral = !$IsWindows -and $PathItem -match '\\' -and $PathItem -notmatch '^(\.{1,2}\\|[^/]+:|~[/\\])'
        if ($UnixLiteral -and ($PathItem.StartsWith('/') -or $PWD.Provider.Name -eq 'FileSystem')) {
            $Native = if ($PathItem.StartsWith('/')) {
                [IO.Path]::GetFullPath($PathItem)
            } else {
                [IO.Path]::GetFullPath($PathItem, $PWD.ProviderPath)
            }
            $Exists = [IO.Directory]::Exists($Native)
        } else {
            $Exists = Test-Path -LiteralPath $PathItem -PathType Container -ErrorAction SilentlyContinue
            if ($Exists) {
                $Provider = $Drive = $null
                $Native = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($PathItem, [ref]$Provider, [ref]$Drive)
                $Exists = $Provider.Name -eq 'FileSystem'
            }
        }
        if ($Exists) {
            $ValidPaths.Add([IO.Path]::TrimEndingDirectorySeparator($Native))
        } elseif ($PSBoundParameters.ContainsKey('Path')) {
            Write-Warning "Path does not exist or is not accessible: $PathItem"
        }
    }

    if ($ValidPaths.Count -eq 0) {
        $ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
            [System.Exception]::new('No valid module paths were provided.'),
            'NoValidModulePaths',
            [System.Management.Automation.ErrorCategory]::ObjectNotFound,
            $Path
        )
        $PSCmdlet.WriteError($ErrorRecord)
        return
    }

    $ScopedPaths = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($Root in $ValidPaths) {
        $RootScope = Get-DPModulePathScope -Path $Root -ResolveCaseAlias -IncludeDescendants
        if ($Scope -eq 'Both' -or $Scope -eq $RootScope) {
            $ScopedPaths[$Root] = Get-DPModulePathScope -Path $Root -ResolveCaseAlias
        }
    }

    if ($ScopedPaths.Count -eq 0) {
        $ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
            [System.Exception]::new("Scope '$Scope' produced no valid paths."),
            'ScopePathsNotFound',
            [System.Management.Automation.ErrorCategory]::ObjectNotFound,
            $Scope
        )
        $PSCmdlet.WriteError($ErrorRecord)
        return
    }

    # The first copy of a case alias supplies its module root. Visit more specific
    # directories first and break equal-length ties by ordinal spelling.
    [string[]]$ScopedPathValues = @($ScopedPaths.Keys)
    [array]::Sort($ScopedPathValues, [StringComparer]::Ordinal)
    $ScopedPathValues = @($ScopedPathValues | Sort-Object -Property Length -Descending -Stable)

    $FilterProduct = $PSBoundParameters.ContainsKey('ProductName') -or !$PSBoundParameters.ContainsKey('FileName')
    $ProductNamePattern = if ($ProductName -match '[\*\?\[]') {
        $ProductName
    } else {
        "*$ProductName*"
    }

    $Criteria = "file pattern '$FileName'"
    if ($FilterProduct) { $Criteria += " and ProductName pattern '$ProductNamePattern'" }
    Write-Verbose "Enumerating DLLs matching $Criteria under:`n - $($ScopedPathValues -join "`n - ")"

    $DirectoryScopes = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    $Seen = [Collections.Generic.Dictionary[string,Collections.Generic.List[string]]]::new([StringComparer]::OrdinalIgnoreCase)
    $EnumerateFiles = {
        param([string]$Root)
        if ($IsWindows -or $Root.IndexOfAny([char[]]'*?\') -lt 0) {
            Get-ChildItem -LiteralPath $Root -File -Recurse -FollowSymlink:$false -ErrorAction SilentlyContinue
            return
        }

        # Recursive provider expansion can substitute a sibling for a literal Unix name.
        $Pending = [Collections.Generic.Stack[string]]::new()
        $Pending.Push($Root)
        while ($Pending.Count) {
            $Folder = [IO.DirectoryInfo]::new($Pending.Pop())
            if (!$Folder.Exists -or ($Folder.LinkTarget -and $Folder.FullName -cne $Root)) { continue }
            foreach ($Entry in (Get-DPInstallationEntry -LiteralPath $Folder.FullName -ErrorAction SilentlyContinue)) {
                if ($Entry.LinkTarget -or $Entry.Attributes.HasFlag([IO.FileAttributes]::Hidden)) { continue }
                if ($Entry -is [IO.DirectoryInfo]) {
                    $Pending.Push($Entry.FullName)
                } else {
                    $Entry
                }
            }
        }
    }
    $Results = foreach ($Root in $ScopedPathValues) {
        $RootPrefix = if ([IO.Path]::EndsInDirectorySeparator($Root)) { $Root } else { $Root + [IO.Path]::DirectorySeparatorChar }
        & $EnumerateFiles $Root |
            Where-Object { $_.Name -like $FileName -and $_.Directory.Name -notin $ExcludeDirectories } | ForEach-Object {
                if ($_.LinkTarget) { return }
                if (!$IsWindows) {
                    # A provider file may be a FIFO. Never open it to inspect version metadata.
                    if ($_.FullName.IndexOfAny([char[]]'*?\') -ge 0) {
                        if (!(Test-DPUnixRegularFile -LiteralPath $_.FullName)) { return }
                    } elseif ($_.UnixStat.ItemType -ne 'File') {
                        return
                    }
                }
                # Providers can return the stored spelling of a selected directory.
                # Keep the caller's spelling only after verifying a whole-directory alias.
                $FilePath = $_.FullName
                if (!$FilePath.StartsWith($RootPrefix, [StringComparison]::Ordinal)) {
                    if (!$FilePath.StartsWith($RootPrefix, [StringComparison]::OrdinalIgnoreCase)) { return }
                    $Prefix = $FilePath.Substring(0, $Root.Length)
                    try {
                        if (![IO.Directory]::Exists($Prefix) -or !(Test-DPDllPathAlias -Left $Prefix -Right $Root -Directory)) { return }
                    } catch [IO.IOException], [UnauthorizedAccessException] {
                        Write-Warning "Cannot verify directory '$Prefix': $_"
                        return
                    }
                    $FilePath = $Root + $FilePath.Substring($Root.Length)
                }
                if (!$Seen.ContainsKey($_.FullName)) {
                    $Seen[$_.FullName] = [Collections.Generic.List[string]]::new()
                }
                foreach ($Previous in $Seen[$_.FullName]) {
                    $Current = $_.FullName
                    try {
                        if (Test-DPDllPathAlias -Left $Previous -Right $Current) { return }
                    } catch [IO.IOException], [UnauthorizedAccessException] {
                        Write-Warning "Cannot compare '$Previous' and '$Current': $_"
                    }
                }
                $Seen[$_.FullName].Add($_.FullName)
                $VersionInfo = $_.VersionInfo
                if ($FilterProduct -and $null -eq $VersionInfo) {
                    Write-Verbose "Skipping '$($_.FullName)' because VersionInfo metadata is missing."
                    return
                }

                if (!$FilterProduct -or $VersionInfo.ProductName -like $ProductNamePattern) {
                    $DirectoryName = [IO.Path]::GetDirectoryName($FilePath)
                    $ModuleRoot = $Root
                    if (!$DirectoryScopes.ContainsKey($DirectoryName)) {
                        $DirectoryScopes[$DirectoryName] = Get-DPModulePathScope -Path $DirectoryName -ResolveCaseAlias -IncludeDescendants
                    }
                    $PathScope = $DirectoryScopes[$DirectoryName]
                    if ($Scope -ne 'Both' -and $PathScope -ne $Scope) { return }
                    if ($ModuleRoot -and $ModuleRoot -cne $DirectoryName -and $ScopedPaths[$ModuleRoot] -ne 'Unknown') {
                        $Relative = $DirectoryName.Substring($ModuleRoot.Length).TrimStart([IO.Path]::DirectorySeparatorChar)
                        $ModuleRoot = [IO.Path]::Combine($ModuleRoot, $Relative.Split([IO.Path]::DirectorySeparatorChar)[0])
                    }
                    $Parsed = $null
                    $null = [version]::TryParse($VersionInfo.FileVersion, [ref]$Parsed)
                    [PSCustomObject]@{
                        PSTypeName        = 'DLLPickle.ModuleDllInfo'
                        FileName          = $_.Name
                        FullName          = $FilePath
                        Directory         = $DirectoryName
                        ModuleRoot        = $ModuleRoot
                        PathScope         = $PathScope
                        ProductName       = $VersionInfo.ProductName
                        ProductVersion    = $VersionInfo.ProductVersion
                        InternalName      = $VersionInfo.InternalName
                        OriginalFilename  = $VersionInfo.OriginalFilename
                        FileVersion       = $VersionInfo.FileVersion
                        ParsedFileVersion = $Parsed
                        VersionInfo       = $VersionInfo
                    }
                }
            }
    }

    if (!$Results) {
        Write-Warning "No DLLs found matching $Criteria."
    }

    if ($NewestVersion) {
        $Highest = [Collections.Generic.Dictionary[string,version]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($Row in $Results) {
            if (!$Highest.ContainsKey($Row.FileName) -or $Row.ParsedFileVersion -gt $Highest[$Row.FileName]) {
                $Highest[$Row.FileName] = $Row.ParsedFileVersion
            }
        }
        foreach ($Name in $Highest.Keys) {
            if ($null -eq $Highest[$Name]) {
                Write-Warning "No numeric file version for '$Name'. Run without -NewestVersion to inspect all copies."
            }
        }
        $Results = @($Results | Where-Object { $null -ne $_.ParsedFileVersion -and $_.ParsedFileVersion -eq $Highest[$_.FileName] })
    }

    # Sort path ties ordinally, even where the culture considers two spellings equal.
    $ByPath = [Collections.Generic.SortedDictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($Row in $Results) { $ByPath.Add($Row.FullName, $Row) }
    $ByPath.Values | Sort-Object -Property InternalName -Stable
}
