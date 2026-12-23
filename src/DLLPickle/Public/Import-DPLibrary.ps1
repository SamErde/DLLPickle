function Import-DPLibrary {
    <#
    .SYNOPSIS
    Preloads eligible dependencies from DLLPickle's local bundle.

    .DESCRIPTION
    Uses the PowerShell and CLR versions to select a framework directory. Excludes native
    files, host-provided assemblies and SkipLibraries. Orders candidates by local
    dependencies and appends unresolved entries alphabetically. This command does not
    download newer libraries or guarantee that a later module can use the selected version.

    Checks known combinations already loaded at the end of preload. Automatic checks share one warning attempt per rule ID until DLLPickle reloads. Use Find-DPModuleConflict after later imports.

    .PARAMETER ShowLoaderExceptions
    Show additional diagnostics for type load exceptions. The result retains available
    loader exceptions regardless of this switch. Use -Verbose for first-attempt details.

    .PARAMETER SuppressLogo
    Suppress the module logo.

    .INPUTS
    None.

    .EXAMPLE
    $Rows = @(Import-DPLibrary -SuppressLogo -ErrorAction Stop)
    $Rows | Where-Object Status -EQ Failed | Select-Object Path, Error, ErrorId, LoaderExceptions

    Inspect the results before importing service modules. Invalid or unreadable settings,
    an unsupported runtime or no eligible DLLs can stop setup.
    A missing settings file uses defaults. Per-file failures still return rows.

    .EXAMPLE
    Import-DPLibrary -ShowLoaderExceptions -Verbose

    Display first-attempt diagnostics and warnings for unresolved failures.

    .OUTPUTS
    DLLPickle.ImportDPLibraryResult

    Each selected file has a DLLName, Path, AssemblyName, AssemblyVersion, Status,
    LoadContext, AttemptCount, Error, ErrorId and LoaderExceptions. Path identifies
    the bundle candidate. LoadContext identifies the observed default context.

    .NOTES
    Already Loaded means a compatible assembly was present in the default context
    at entry. Imported means it appeared there during this call, possibly indirectly.
    Runtime Provided identifies a compatible runtime file without an observed load.
    Failed means preload failed for this file, even with -ErrorAction Stop.

    AttemptCount counts explicit load calls, including retries, and can be zero.
    Type load failures allow five attempts total. A successful retry can leave a
    verbose diagnostic from an earlier attempt. After failure retry in a fresh process.
    #>

    [CmdletBinding()]
    [OutputType('DLLPickle.ImportDPLibraryResult')]
    param (
        [Parameter()]
        [switch]$ShowLoaderExceptions,
        [Parameter()]
        [switch]$SuppressLogo
    )

    $DefaultContext = [System.Runtime.Loader.AssemblyLoadContext]::Default
    $InitiallyLoaded = @($DefaultContext.Assemblies)
    $Settings = Get-DPConfig -ErrorAction Stop

    if ($Settings.ShowLogo -and -not $SuppressLogo) {
        Show-DPLogo
    }

    # Determine the module's base directory.
    $ModuleDirectory = if ($PSModuleRoot) {
        $PSModuleRoot
    } elseif ($PSScriptRoot) {
        Split-Path -Path $PSScriptRoot -Parent
    } else {
        $PWD.Path
    }


    $RuntimePolicyPath = Join-Path -Path $ModuleDirectory -ChildPath 'SupportedRuntimeProfiles.json'
    $RuntimeProfile = if (Test-Path -LiteralPath $RuntimePolicyPath -PathType Leaf) {
        Get-DPRuntimeProfile -PolicyPath $RuntimePolicyPath
    } else {
        Get-DPRuntimeProfile
    }
    $TargetFramework = [string]$RuntimeProfile.targetFramework

    $BinDirectory = Join-Path -Path $ModuleDirectory -ChildPath 'bin'
    $TFMDirectory = Join-Path -Path $BinDirectory -ChildPath $TargetFramework

    Write-Verbose "Using target framework: $TargetFramework"
    Write-Verbose "DLL directory: $TFMDirectory"

    if (-not (Test-Path -Path $TFMDirectory)) {
        throw "Binary directory not found for target framework '$TargetFramework' at: $TFMDirectory"
    }

    $NativeRuntimeRoot = Join-Path -Path $TFMDirectory -ChildPath 'runtimes'
    $RuntimePlatform = if ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)) {
        'windows'
    } elseif ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::OSX)) {
        'macos'
    } elseif ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Linux)) {
        'linux'
    } else {
        throw 'DLLPickle supports only Windows, Linux, and macOS hosts.'
    }
    $HostProvidedAssemblyNames = @($RuntimeProfile.hostProvidedAssemblyNames.$RuntimePlatform)
    $HostProvidedDLLNames = @($HostProvidedAssemblyNames | ForEach-Object { '{0}.dll' -f $_ })

    if (Test-Path -LiteralPath $NativeRuntimeRoot -PathType Container) {
        $ProcessArchitecture = [System.Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString().ToLowerInvariant()
        $RuntimePrefix = if ($RuntimePlatform -eq 'windows') {
            'win'
        } elseif ($RuntimePlatform -eq 'macos') {
            'osx'
        } else {
            'linux'
        }
        $PreferredRuntimeIdentifier = '{0}-{1}' -f $RuntimePrefix, $ProcessArchitecture

        $NativeRuntimeDirectories = @(
            Microsoft.PowerShell.Management\Get-ChildItem -LiteralPath $NativeRuntimeRoot -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -eq $PreferredRuntimeIdentifier } |
                ForEach-Object {
                    $NativeDirectory = Join-Path -Path $_.FullName -ChildPath 'native'
                    if (Test-Path -LiteralPath $NativeDirectory -PathType Container) {
                        $NativeDirectory
                    }
                }
        )

        if ($NativeRuntimeDirectories.Count -gt 0) {
            $PathEntries = @([string[]]($env:PATH -split [System.IO.Path]::PathSeparator) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $UpdatedPathEntries = [System.Collections.Generic.List[string]]::new()
            foreach ($NativeRuntimeDirectory in $NativeRuntimeDirectories) {
                if ($PathEntries -notcontains $NativeRuntimeDirectory) {
                    $UpdatedPathEntries.Add($NativeRuntimeDirectory)
                }
            }
            foreach ($PathEntry in $PathEntries) {
                $UpdatedPathEntries.Add($PathEntry)
            }

            if ($UpdatedPathEntries.Count -gt $PathEntries.Count) {
                $env:PATH = $UpdatedPathEntries -join [System.IO.Path]::PathSeparator
                Write-Verbose "Added $($UpdatedPathEntries.Count - $PathEntries.Count) native runtime path(s) for broker dependencies."
            }
        }
    }

    # Get all DLL files in the target framework moniker (TFM) directory. If no DLLs are found, throw an error to alert the user about potential installation issues.
    $DLLFiles = @(
        Get-ChildItem -Path $TFMDirectory -Filter '*.dll' -File -Recurse -ErrorAction Stop |
            Where-Object {
                $_.FullName -notmatch '[\\/]runtimes[\\/].*[\\/]native[\\/]' -and
                $_.Name -notin $HostProvidedDLLNames
            }
    )
    if ($HostProvidedDLLNames.Count -gt 0) {
        Write-Verbose "Skipped host-provided assemblies for ${RuntimePlatform}: $($HostProvidedDLLNames -join ', ')"
    }
    if (-not $DLLFiles -or $DLLFiles.Count -eq 0) {
        throw "No DLL files found in '$TFMDirectory'. Ensure that the module is properly installed and the bin directory contains the expected assemblies."
    }

    # Skip libraries configured by the user.
    $SkipLibraries = @($Settings.SkipLibraries | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($SkipLibraries.Count -gt 0) {
        $OriginalCount = $DLLFiles.Count
        $DLLFiles = @($DLLFiles | Where-Object { $_.Name -notin $SkipLibraries })
        if ($DLLFiles.Count -eq 0) {
            throw 'SkipLibraries excluded every eligible DLL. Check Get-DPConfig and adjust the exclusions before retrying.'
        }
        $SkippedByConfigCount = $OriginalCount - $DLLFiles.Count

        if ($SkippedByConfigCount -gt 0) {
            Write-Verbose "Skipped $SkippedByConfigCount libraries per config: $($SkipLibraries -join ', ')"
        }
    }

    # Apply dependency-graph based ordering so local dependencies are loaded before dependents.
    # Any unresolved nodes are appended deterministically by helper fallback logic.
    $DLLFiles = @(Resolve-DPDLLLoadOrder -DLLFiles $DLLFiles)
    Write-Verbose "Dependency-graph DLL load ordering applied for $($DLLFiles.Count) assemblies."

    # Import each DLL and record the results using dependency-aware loading with retry logic.
    # Some assemblies have transitive dependencies that must be loaded first. Retrying failed
    # assemblies allows dependencies to be satisfied from previous attempts.
    $DLLFileQueue = @($DLLFiles)
    $Results = [System.Collections.Generic.List[object]]::new()
    $ResultPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $MaxAttempts = 5
    $RetryCount = 0
    $LoadFailureDetailsByPath = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)

    function ConvertTo-DPPublicKeyTokenText {
        param([byte[]]$PublicKeyToken)

        if ($PublicKeyToken -and $PublicKeyToken.Length -gt 0) {
            return [string]::Join(',', $PublicKeyToken)
        }

        return ''
    }

    function Test-DPAssemblyIdentityCompatible {
        param(
            [Parameter(Mandatory)]
            [System.Reflection.AssemblyName]$CandidateAssemblyName,

            [Parameter(Mandatory)]
            [System.Reflection.AssemblyName]$RequestedAssemblyName,

            [Parameter()]
            [switch]$AllowNewerVersion
        )

        $NamesMatch = $CandidateAssemblyName.Name -eq $RequestedAssemblyName.Name
        $CulturesMatch = [string]$CandidateAssemblyName.CultureName -eq [string]$RequestedAssemblyName.CultureName
        $CandidateTokenText = ConvertTo-DPPublicKeyTokenText -PublicKeyToken $CandidateAssemblyName.GetPublicKeyToken()
        $RequestedTokenText = ConvertTo-DPPublicKeyTokenText -PublicKeyToken $RequestedAssemblyName.GetPublicKeyToken()
        $TokensMatch = $CandidateTokenText -eq $RequestedTokenText
        $VersionsMatch = if ($RequestedAssemblyName.Version) {
            if ($AllowNewerVersion.IsPresent) {
                $CandidateAssemblyName.Version -ge $RequestedAssemblyName.Version
            } else {
                $CandidateAssemblyName.Version -eq $RequestedAssemblyName.Version
            }
        } else {
            $true
        }

        return $NamesMatch -and $CulturesMatch -and $TokensMatch -and $VersionsMatch
    }

    function Get-DPCompatibleAssembly {
        param([System.Reflection.AssemblyName]$Requested)

        foreach ($Assembly in $DefaultContext.Assemblies) {
            if (Test-DPAssemblyIdentityCompatible -CandidateAssemblyName $Assembly.GetName() -RequestedAssemblyName $Requested -AllowNewerVersion) {
                return $Assembly
            }
        }
    }

    $TrustedPlatformAssemblyPathByName = @{}
    $TrustedPlatformAssemblyPaths = [System.AppContext]::GetData('TRUSTED_PLATFORM_ASSEMBLIES')
    if ($TrustedPlatformAssemblyPaths) {
        foreach ($TrustedPlatformAssemblyPath in @([string]$TrustedPlatformAssemblyPaths -split [System.IO.Path]::PathSeparator)) {
            if ([string]::IsNullOrWhiteSpace($TrustedPlatformAssemblyPath)) {
                continue
            }

            $TrustedPlatformAssemblySimpleName = [System.IO.Path]::GetFileNameWithoutExtension($TrustedPlatformAssemblyPath)
            if (
                -not [string]::IsNullOrWhiteSpace($TrustedPlatformAssemblySimpleName) -and
                -not $TrustedPlatformAssemblyPathByName.ContainsKey($TrustedPlatformAssemblySimpleName)
            ) {
                $TrustedPlatformAssemblyPathByName[$TrustedPlatformAssemblySimpleName] = $TrustedPlatformAssemblyPath
            }
        }
    }

    $RecordFinalFailure = {
        param ($DLLFile)

        if ($ResultPaths.Contains($DLLFile.FullName)) {
            return
        }

        $FilePath = $DLLFile.FullName
        $FailureDetails = $LoadFailureDetailsByPath[$FilePath]
        Write-Warning "Failed to import $($DLLFile.Name): $($FailureDetails.ErrorMessage)"
        if ($ShowLoaderExceptions -and $FailureDetails.LoaderExceptions) {
            Write-Warning "Loader Exceptions ($($FailureDetails.LoaderExceptions.Count) total):"
            foreach ($LoaderException in $FailureDetails.LoaderExceptions | Select-Object -First 5) {
                Write-Warning "  - $($LoaderException.Message)"
            }
            if ($FailureDetails.LoaderExceptions.Count -gt 5) {
                Write-Warning "  ... and $($FailureDetails.LoaderExceptions.Count - 5) more exceptions"
            }
        }

        try {
            $AssemblyName = [System.Reflection.AssemblyName]::GetAssemblyName($FilePath)
        } catch {
            $AssemblyName = [PSObject]@{ Name = $DLLFile.BaseName }
        }

        if (-not $ResultPaths.Contains($DLLFile.FullName)) {
            [void]$Results.Add([PSCustomObject]@{
                    PSTypeName       = 'DLLPickle.ImportDPLibraryResult'
                    DLLName          = $DLLFile.Name
                    AssemblyName     = $AssemblyName.Name
                    AssemblyVersion  = $null
                    Status           = 'Failed'
                    Error            = $FailureDetails.ErrorMessage
                    ErrorId          = $FailureDetails.ErrorId
                    AttemptCount     = $FailureDetails.AttemptCount
                    Path             = $FilePath
                    LoadContext      = $FailureDetails.LoadContext
                    LoaderExceptions = $FailureDetails.LoaderExceptions
                })
            [void]$ResultPaths.Add($DLLFile.FullName)
        }
    }

    while ($DLLFileQueue.Count -gt 0 -and $RetryCount -lt $MaxAttempts) {
        $UnresolvedDLLFiles = [System.Collections.Generic.List[object]]::new()

        foreach ($DLLFile in $DLLFileQueue) {
            $FilePath = $DLLFile.FullName
            # Only a failed loader call can enqueue a file for another pass.
            $Attempts = $RetryCount
            $AssemblyName = $null

            try {
                # Check if assembly is already loaded
                $AssemblyName = [System.Reflection.AssemblyName]::GetAssemblyName($FilePath)
                # A failed loader can register the assembly before reporting an error.
                $LoadedAssembly = if ($RetryCount -eq 0) { Get-DPCompatibleAssembly $AssemblyName }

                if ($LoadedAssembly) {
                    $LoadedAssemblyName = $LoadedAssembly.GetName()
                    $Status = if ($LoadedAssembly -in $InitiallyLoaded) { 'Already Loaded' } else { 'Imported' }
                    if ($Status -eq 'Already Loaded') {
                        Write-Verbose "Assembly already loaded: $($DLLFile.BaseName)"
                    } else {
                        Write-Verbose "Assembly was loaded during this invocation: $($DLLFile.BaseName)"
                    }
                    [void]$Results.Add([PSCustomObject]@{
                            PSTypeName       = 'DLLPickle.ImportDPLibraryResult'
                            DLLName          = $DLLFile.Name
                            AssemblyName     = $LoadedAssemblyName.Name
                            AssemblyVersion  = $LoadedAssemblyName.Version.ToString()
                            Status           = $Status
                            Path             = $FilePath
                            LoadContext      = $DefaultContext.Name
                            AttemptCount     = 0
                            LoaderExceptions = @()
                            ErrorId          = $null
                            Error            = $null
                        })
                    [void]$ResultPaths.Add($DLLFile.FullName)
                } else {
                    $RuntimeAssemblyName = $null
                    if ($RetryCount -eq 0 -and $TrustedPlatformAssemblyPathByName.ContainsKey($AssemblyName.Name)) {
                        try {
                            $CandidateRuntimeAssemblyName = [System.Reflection.AssemblyName]::GetAssemblyName($TrustedPlatformAssemblyPathByName[$AssemblyName.Name])
                        } catch {
                            $CandidateRuntimeAssemblyName = $null
                        }

                        if ($CandidateRuntimeAssemblyName) {
                            $CulturesMatch = [string]$CandidateRuntimeAssemblyName.CultureName -eq [string]$AssemblyName.CultureName
                            $CandidateTokenText = ConvertTo-DPPublicKeyTokenText -PublicKeyToken $CandidateRuntimeAssemblyName.GetPublicKeyToken()
                            $RequestedTokenText = ConvertTo-DPPublicKeyTokenText -PublicKeyToken $AssemblyName.GetPublicKeyToken()
                            $TokensMatch = $CandidateTokenText -eq $RequestedTokenText
                            if (
                                $CulturesMatch -and
                                $TokensMatch -and
                                $CandidateRuntimeAssemblyName.Version.Major -ge $AssemblyName.Version.Major
                            ) {
                                $RuntimeAssemblyName = $CandidateRuntimeAssemblyName
                            }
                        }
                    }

                    if ($RuntimeAssemblyName) {
                        Write-Verbose "Runtime provides compatible assembly: $($AssemblyName.Name) $($RuntimeAssemblyName.Version)"
                        [void]$Results.Add([PSCustomObject]@{
                                PSTypeName       = 'DLLPickle.ImportDPLibraryResult'
                                DLLName          = $DLLFile.Name
                                AssemblyName     = $RuntimeAssemblyName.Name
                                AssemblyVersion  = $RuntimeAssemblyName.Version.ToString()
                                Status           = 'Runtime Provided'
                                Path             = $FilePath
                                LoadContext      = $null
                                AttemptCount     = 0
                                LoaderExceptions = @()
                                ErrorId          = $null
                                Error            = $null
                            })
                        [void]$ResultPaths.Add($DLLFile.FullName)
                    } else {
                        $Attempts++
                        $null = Add-Type -LiteralPath $FilePath -ErrorAction Stop
                        $LoadedAssembly = Get-DPCompatibleAssembly $AssemblyName
                        if (-not $LoadedAssembly) {
                            throw "No compatible assembly for '$FilePath' was observed in the default load context."
                        }
                        $AssemblyName = $LoadedAssembly.GetName()
                        Write-Verbose "Successfully imported: $($DLLFile.BaseName)"
                        [void]$Results.Add([PSCustomObject]@{
                                PSTypeName       = 'DLLPickle.ImportDPLibraryResult'
                                DLLName          = $DLLFile.Name
                                AssemblyName     = $AssemblyName.Name
                                AssemblyVersion  = $AssemblyName.Version.ToString()
                                Status           = 'Imported'
                                Path             = $FilePath
                                LoadContext      = $DefaultContext.Name
                                AttemptCount     = $RetryCount + 1
                                LoaderExceptions = @()
                                ErrorId          = $null
                                Error            = $null
                            })
                        [void]$ResultPaths.Add($DLLFile.FullName)
                    }
                }
            } catch [System.Reflection.ReflectionTypeLoadException] {
                # Assembly failed to load; dependencies may not be loaded yet. Retry later.
                [void]$UnresolvedDLLFiles.Add($DLLFile)
                $LoaderExceptions = $_.Exception.LoaderExceptions
                $ErrorMessage = $_.Exception.Message
                $LoadFailureDetailsByPath[$FilePath] = [PSCustomObject]@{
                    ErrorId          = $_.FullyQualifiedErrorId
                    AttemptCount     = $Attempts
                    LoadContext      = if (Get-DPCompatibleAssembly $AssemblyName) { $DefaultContext.Name }
                    ErrorMessage     = $ErrorMessage
                    LoaderExceptions = $LoaderExceptions
                }

                if ($RetryCount -eq 0) {
                    # Only show verbose output on first attempt; dependencies may resolve on retry

                    if ($ShowLoaderExceptions -and $LoaderExceptions) {
                        Write-Verbose "Failed to import $($DLLFile.Name): $ErrorMessage"
                        Write-Verbose "Loader Exceptions ($($LoaderExceptions.Count) total):"
                        foreach ($LoaderException in $LoaderExceptions | Select-Object -First 5) {
                            Write-Verbose "  - $($LoaderException.Message)"
                        }
                        if ($LoaderExceptions.Count -gt 5) {
                            Write-Verbose "  ... and $($LoaderExceptions.Count - 5) more exceptions"
                        }
                    } else {
                        Write-Verbose "Failed to import $($DLLFile.Name) (attempt $(($RetryCount + 1))/$MaxAttempts): $ErrorMessage"
                        if (-not $ShowLoaderExceptions) {
                            Write-Verbose 'Use -ShowLoaderExceptions to see detailed loader exception information'
                        }
                    }
                }
            } catch {
                # Other error; do not retry
                Write-Warning "Failed to import $($DLLFile.Name): $_"
                [void]$Results.Add([PSCustomObject]@{
                        PSTypeName       = 'DLLPickle.ImportDPLibraryResult'
                        DLLName          = $DLLFile.Name
                        AssemblyName     = if ($AssemblyName) { $AssemblyName.Name }
                        AssemblyVersion  = $null
                        Status           = 'Failed'
                        Error            = $_.Exception.Message
                        ErrorId          = $_.FullyQualifiedErrorId
                        Path             = $FilePath
                        AttemptCount     = $Attempts
                        LoadContext      = if ($AssemblyName -and (Get-DPCompatibleAssembly $AssemblyName)) { $DefaultContext.Name }
                        LoaderExceptions = @()
                    })
                [void]$ResultPaths.Add($DLLFile.FullName)
            }
        }

        # If all assemblies loaded successfully, exit the retry loop
        if ($UnresolvedDLLFiles.Count -eq 0) {
            $DLLFileQueue = @()
            break
        }

        # If no progress was made (same failures as last iteration), record failures and exit
        if ($UnresolvedDLLFiles.Count -eq $DLLFileQueue.Count) {
            $RetryCount++
            if ($RetryCount -ge $MaxAttempts) {
                # Record remaining unresolved DLLs as failures
                foreach ($DLLFile in $UnresolvedDLLFiles) {
                    & $RecordFinalFailure $DLLFile
                }
                $DLLFileQueue = @()
                break
            }
        } else {
            $RetryCount++
        }

        $DLLFileQueue = $UnresolvedDLLFiles
    }

    if ($DLLFileQueue.Count -gt 0) {
        foreach ($DLLFile in $DLLFileQueue) {
            & $RecordFinalFailure $DLLFile
        }
    }

    # Advisory: warn about known-incompatible module combinations (e.g. #174 Az.Storage + EXO).
    try {
        Invoke-DPConflictCheck
    } catch {
        Write-Verbose "Invoke-DPConflictCheck failed: $_"
    }

    $Results
}
