$script:DPUpdateAttempted = $false

function Invoke-DPPreload {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Plan,
        [switch]$ShowLoaderExceptions,
        [switch]$SuppressLogo,
        [switch]$ProfileImport
    )

    $ProtectFailure = $ProfileImport -and $WarningPreference -eq 'Stop'
    function Write-DPLoaderWarning {
        param([string]$Message)

        # In a profile the failed result must reach the caller before termination.
        if ($ProtectFailure) {
            Write-Warning $Message -WarningAction Continue
        } else {
            Write-Warning $Message
        }
    }

    if ($Plan.Settings.ShowLogo -and -not $SuppressLogo) {
        Show-DPLogo
    }
    if ($Plan.NativeAdditions.Count) {
        $env:PATH = (@($Plan.NativeAdditions) + $env:PATH) -join [IO.Path]::PathSeparator
        Write-Verbose "Added $($Plan.NativeAdditions.Count) native runtime path(s) for broker dependencies."
    }
    $DefaultContext = [System.Runtime.Loader.AssemblyLoadContext]::Default
    $InitiallyLoaded = $Plan.InitiallyLoaded
    $DLLFiles = $Plan.Files
    # Import each DLL and record the results using dependency-aware loading with retry logic.
    # Some assemblies have transitive dependencies that must be loaded first. Retrying failed
    # assemblies allows dependencies to be satisfied from previous attempts.
    $DLLFileQueue = @($DLLFiles)
    $Results = [System.Collections.Generic.List[object]]::new()
    $ResultPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $MaxAttempts = 5
    $RetryCount = 0
    $LoadFailureDetailsByPath = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)

    $RecordFinalFailure = {
        param ($DLLFile)

        if ($ResultPaths.Contains($DLLFile.FullName)) {
            return
        }

        $FilePath = $DLLFile.FullName
        $FailureDetails = $LoadFailureDetailsByPath[$FilePath]
        Write-DPLoaderWarning "Failed to import $($DLLFile.Name): $($FailureDetails.ErrorMessage)"
        if ($ShowLoaderExceptions -and $FailureDetails.LoaderExceptions) {
            Write-DPLoaderWarning "Loader Exceptions ($($FailureDetails.LoaderExceptions.Count) total):"
            foreach ($LoaderException in $FailureDetails.LoaderExceptions | Select-Object -First 5) {
                Write-DPLoaderWarning "  - $($LoaderException.Message)"
            }
            if ($FailureDetails.LoaderExceptions.Count -gt 5) {
                Write-DPLoaderWarning "  ... and $($FailureDetails.LoaderExceptions.Count - 5) more exceptions"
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
                    $RuntimeAssemblyName = if ($RetryCount -eq 0) {
                        Get-DPRuntimeAssemblyName $AssemblyName $Plan.RuntimePaths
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
                Write-DPLoaderWarning "Failed to import $($DLLFile.Name): $_"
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

    # Only confirmed preloads reach this point. Keep HTTP out of planning and
    # assembly selection, and reserve the attempt even when discovery fails.
    if ($Plan.Settings.CheckForUpdates -and !$script:DPUpdateAttempted) {
        $script:DPUpdateAttempted = $true
        try {
            $Update = Test-DPVersion -ErrorAction Stop -WarningAction SilentlyContinue
            if ($Update.IsSuccess -and $Update.IsUpdateAvailable) {
                Write-Warning "DLLPickle $($Update.LatestVersionString) is available. The highest discoverable installed version is $($Update.CurrentVersionString)."
            }
        } catch {
            # Even a stopped advisory must not replace loader results.
            if ($VerbosePreference -eq 'Continue') {
                Write-Verbose 'The optional DLLPickle update check or notice was interrupted.'
            }
        }
    }

    $Results
}
