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

    $DefaultContext = [System.Runtime.Loader.AssemblyLoadContext]::Default

    foreach ($Assembly in $DefaultContext.Assemblies) {
        if (Test-DPAssemblyIdentityCompatible -CandidateAssemblyName $Assembly.GetName() -RequestedAssemblyName $Requested -AllowNewerVersion) {
            return $Assembly
        }
    }
}

function Get-DPRuntimeAssemblyName {
    param([Reflection.AssemblyName]$AssemblyName, [hashtable]$TrustedPlatformAssemblyPathByName)

    $RuntimeAssemblyName = $null
    if ($TrustedPlatformAssemblyPathByName.ContainsKey($AssemblyName.Name)) {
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

    $RuntimeAssemblyName
}

function Get-DPPreloadPlan {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Settings)

    $InitiallyLoaded = @([System.Runtime.Loader.AssemblyLoadContext]::Default.Assemblies)
    # Determine the module's base directory.
    $ModuleDirectory = if ($PSModuleRoot) {
        $PSModuleRoot
    } elseif ($MyInvocation.MyCommand.Module.ModuleBase) {
        $MyInvocation.MyCommand.Module.ModuleBase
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

    $NativeAdditions = @()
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
            $NativeAdditions = @($NativeRuntimeDirectories | Where-Object { $_ -notin $PathEntries })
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

    $Actions = [Collections.Generic.List[string]]::new()
    foreach ($Directory in $NativeAdditions) {
        $Actions.Add("Prepend native directory '$Directory' to PATH")
    }
    foreach ($File in $DLLFiles) {
        $Identity = try {
            [Reflection.AssemblyName]::GetAssemblyName($File.FullName)
        } catch {
            # Preserve per-file failures in execution even for unreadable metadata.
            $null
        }
        if ($Identity -and (Get-DPCompatibleAssembly $Identity)) {
            Write-Verbose "Already loaded in the default context: $($File.Name)"
        } elseif ($Identity -and (Get-DPRuntimeAssemblyName $Identity $TrustedPlatformAssemblyPathByName)) {
            Write-Verbose "Runtime provides: $($File.Name)"
        } else {
            $Actions.Add("Preload '$($File.FullName)'")
        }
    }

    if ($Settings.CheckForUpdates -and !$script:DPUpdateAttempted) {
        $Actions.Add('Check PowerShell Gallery for a DLLPickle update, with GitHub releases as fallback')
    }

    [PSCustomObject]@{
        Settings        = $Settings
        Files           = $DLLFiles
        NativeAdditions = $NativeAdditions
        InitiallyLoaded = $InitiallyLoaded
        RuntimePaths    = $TrustedPlatformAssemblyPathByName
        Description     = (@("Prepare $TargetFramework dependencies") + $Actions) -join [Environment]::NewLine
    }
}
