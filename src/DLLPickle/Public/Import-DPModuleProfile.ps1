function Import-DPModuleProfile {
    <#
    .SYNOPSIS
    Preloads DLLPickle dependencies before importing an ordered set of service modules.

    .DESCRIPTION
    Uses the same dependency plan as Import-DPLibrary. Preview native paths, DLL
    loads and global imports with -WhatIf -Verbose. Confirm once with -Confirm.
    Neither preview nor refusal emits rows or consumes conflict warnings.
    With CheckForUpdates enabled, the first approved preload through either command
    checks after loading, once per DLLPickle module instance even if the lookup fails.
    Preview and refusal do not trigger checks. No updates are installed.

    Even when called from another module, imports target the global session.
    Relative paths are resolved before approval. Local bindings can still shadow
    global names. NoClobber protects existing PowerShell commands during import.
    Module initialization can still change commands or PATH. If an existing winner
    is displaced or an incoming command unexpectedly hides a script or application
    on PATH, the profile stops after detection. It does not undo the import.
    Start a fresh PowerShell process after failure. Inspect
    CommandConflicts on ImportedWithConflicts rows for hidden exports. Imported
    means all exported commands are visible or there are no exports. Collisions
    do not stop the sequence and are independent of catalog warnings.

    A setup exception terminates unchanged without a summary.
    A failed, empty or malformed result set emits a failed DependencyPreload summary
    and terminates before any service import. If a module fails, that row is emitted
    and subsequent imports stop. This command does not authenticate to any service.

    Checks known combinations again after all requested imports succeed. Automatic checks share one warning attempt per rule ID until DLLPickle reloads. Use Find-DPModuleConflict after later imports.

    .PARAMETER ModuleName
    Unique, literal module names or paths in order. Defaults to ExchangeOnlineManagement,
    MicrosoftTeams, Microsoft.Graph.Authentication and Az.Accounts.

    .PARAMETER Force
    Request a reload without disabling NoClobber.

    .PARAMETER ShowLoaderExceptions
    Display detailed loader exception information from Import-DPLibrary.

    .PARAMETER SuppressLogo
    Suppress the DLLPickle logo.

    .EXAMPLE
    Import-DPModuleProfile -SuppressLogo

    Prepare the default profile in a fresh session. Live compatibility is unverified.

    .EXAMPLE
    Import-DPModuleProfile -WhatIf -Verbose

    Preview the entire operation without loading candidates or importing service modules.

    .EXAMPLE
    $Rows = @(Import-DPModuleProfile -ModuleName 'First', 'Second')
    $Rows[0].PreloadResults
    $Rows | Select-Object Name, Path, Version, Status, CommandConflicts

    Inspect each installation and any exports hidden by existing commands.

    .EXAMPLE
    try {
        Import-DPModuleProfile -ModuleName 'ExchangeOnlineManagement', 'Az.Accounts'
    } catch {
        if ($_.FullyQualifiedErrorId -like 'DPBaseProfilePreloadFailed,*') {
            $_.TargetObject.PreloadResults
        }
        throw
    }

    Inspect individual results even if an assignment was interrupted.

    .OUTPUTS
    DLLPickle.ImportDPModuleProfileResult

    One DependencyPreload summary (Succeeded or Failed) with PreloadResults, then
    one Module row per attempt. Name identifies the request. Path and the version
    string describe the actual installation when known. Scope is the requested
    global scope. Both failures include Error, ErrorId and a separate failed row
    in $_.Exception.Data['DLLPickle.FailedResult'].
    DPBaseProfilePreloadFailed targets the failed summary.
    DPBaseProfileModuleImportFailed targets the module name and carries the failed
    row in $_.Exception.Data['DLLPickle.FailedResult'].

    .NOTES
    Replaces Import-DPBaseProfile without an alias in the next major version.
    Gallery 2.4.0 can continue after a failed row. Use Import-DPLibrary directly to
    decide how to handle partial results. Retry failures in a new PowerShell process.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string[]]$ModuleName = @(
            'ExchangeOnlineManagement'
            'MicrosoftTeams'
            'Microsoft.Graph.Authentication'
            'Az.Accounts'
        ),

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$ShowLoaderExceptions,

        [Parameter()]
        [switch]$SuppressLogo
    )

    process {
        $ModuleName = $ModuleName.Clone()
        $Seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $Targets = @{}
        foreach ($Request in $ModuleName) {
            if ([string]::IsNullOrWhiteSpace($Request) -or [WildcardPattern]::ContainsWildcardCharacters($Request) -or -not $Seen.Add($Request)) {
                throw 'ModuleName must contain nonblank, unique literal module names or paths.'
            }
            if ($Request -match '[\\/]' -or $Request -match '\.(psd1|psm1|dll)$') {
                # Bind the location before approval, without requiring the module to
                # exist until its turn in the sequence.
                $Provider = $null
                $Drive = $null
                $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
                    $Request, [ref]$Provider, [ref]$Drive
                )
                if ($Provider.Name -ne 'FileSystem') { throw "Expected a file system path for '$Request'." }
                $Targets[$Request] = $Path
            }
        }

        $PSDefaultParameterValues = @{ Disabled = $true }
        $Plan = Get-DPPreloadPlan -Settings (Get-DPConfig -ErrorAction Stop)
        $Actions = @($Plan.Description) + @(foreach ($Request in $ModuleName) {
                $Target = $Targets[$Request] ?? $Request
                "Import '$Target' into the global session with -NoClobber"
            })
        $Actions += 'Detected command displacement stops the profile without rollback.'
        if (-not $PSCmdlet.ShouldProcess('current PowerShell process', ($Actions -join [Environment]::NewLine))) {
            return
        }

        $PreloadResult = @(Invoke-DPPreload -Plan $Plan -ProfileImport -ShowLoaderExceptions:$ShowLoaderExceptions -SuppressLogo:$SuppressLogo)
        $FailedPreloadResult = @(
            $PreloadResult | Where-Object {
                $_.Status -isnot [string] -or $_.Status -notin 'Imported', 'Already Loaded', 'Runtime Provided'
            }
        )
        $Remaining = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($File in $Plan.Files) {
            [void]$Remaining.Add($File.FullName)
        }
        $Complete = $PreloadResult.Count -eq $Plan.Files.Count
        foreach ($Row in $PreloadResult) {
            if ($Row.Path -isnot [string] -or $Row.DLLName -isnot [string] -or
                $Row.DLLName -cne [IO.Path]::GetFileName($Row.Path) -or -not $Remaining.Remove($Row.Path)) {
                $Complete = $false
            }
        }
        $PreloadFailed = -not $Complete -or $Remaining.Count -or -not $PreloadResult.Count -or $FailedPreloadResult.Count
        $PreloadError = if ($PreloadResult.Count -eq 0) {
            'Dependency preload returned no results.'
        } elseif ($FailedPreloadResult.Count -eq 0 -and $PreloadFailed) {
            'Dependency preload did not return exactly one result per planned file.'
        } elseif ($FailedPreloadResult.Count -eq 0) {
            $null
        } else {
            @(
                foreach ($FailedResult in $FailedPreloadResult) {
                    if ($FailedResult.Status -isnot [string] -or $FailedResult.Status -ne 'Failed') {
                        'Dependency preload returned an invalid result.'
                    } elseif ($FailedResult.DLLName -and $FailedResult.Error) {
                        '{0}: {1}' -f $FailedResult.DLLName, $FailedResult.Error
                    } elseif ($FailedResult.DLLName) {
                        '{0} failed to import.' -f $FailedResult.DLLName
                    } elseif (-not [string]::IsNullOrWhiteSpace([string]$FailedResult.Error)) {
                        $FailedResult.Error
                    } else {
                        'An unknown DLL preload failure occurred.'
                    }
                }
            ) -join [System.Environment]::NewLine
        }
        $Summary = [PSCustomObject]@{
            PSTypeName       = 'DLLPickle.ImportDPModuleProfileResult'
            Name             = 'DLLPickle'
            Version          = $null
            Kind             = 'DependencyPreload'
            Status           = if ($PreloadFailed) { 'Failed' } else { 'Succeeded' }
            Error            = $PreloadError
            ErrorId          = $null
            PreloadResults   = $PreloadResult
            Path             = $null
            Scope            = $null
            CommandConflicts = [string[]]@()
        }
        if ($PreloadFailed) {
            # Downstream pipeline commands can modify the object before control returns.
            $Summary.ErrorId = 'DPBaseProfilePreloadFailed'
            $Snapshot = $Summary.PSObject.Copy()
            $Snapshot.PreloadResults = [Management.Automation.PSSerializer]::Deserialize(
                [Management.Automation.PSSerializer]::Serialize($PreloadResult, 12)
            ).ToArray()
            $Summary
            $ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
                [InvalidOperationException]::new($PreloadError),
                'DPBaseProfilePreloadFailed',
                [System.Management.Automation.ErrorCategory]::InvalidResult,
                $Snapshot
            )
            $ErrorRecord.Exception.Data['DLLPickle.FailedResult'] = $Snapshot
            $PSCmdlet.ThrowTerminatingError($ErrorRecord)
        }

        $Summary

        foreach ($Module in $ModuleName) {
            $Target = $Targets[$Module] ?? $Module
            $Result = [PSCustomObject]@{
                PSTypeName       = 'DLLPickle.ImportDPModuleProfileResult'
                Kind             = 'Module'
                Name             = $Module
                Version          = $null
                Status           = 'Imported'
                Error            = $null
                ErrorId          = $null
                Path             = $null
                Scope            = 'Global'
                PreloadResults   = @()
                CommandConflicts = [string[]]@()
            }
            try {
                # NoClobber and command lookup must see the global session, without
                # DLLPickle's private functions masquerading as existing commands.
                $View = New-Module -ScriptBlock { Export-ModuleMember }
                $Before = @{}
                $Importer = Get-Command Import-Module -ListImported
                if ($Importer -is [System.Management.Automation.AliasInfo]) {
                    $Importer = $Importer.ResolvedCommand
                }
                $Imported = @(& $View {
                        param($ImportCommand, $Request, $Reload, $Bindings)
                        $PSDefaultParameterValues = @{ Disabled = $true }
                        # CommandInfo is mutable. Freeze the effective PowerShell winner's
                        # values before any initializer can change it in place.
                        & {
                            param($Snapshot)
                            $PSModuleAutoLoadingPreference = 'None'
                            $Types = [Management.Automation.CommandTypes]'Alias, Function, Filter, Cmdlet'
                            foreach ($Command in Microsoft.PowerShell.Core\Get-Command -ListImported -CommandType $Types) {
                                $Name = $Command.Name
                                if ($Snapshot.ContainsKey($Name)) { continue }
                                $Winner = $ExecutionContext.InvokeCommand.GetCommand($Name, $Types)
                                if (-not $Winner) { throw "Cannot verify the existing command '$Name'." }
                                $Snapshot[$Name] = @{
                                    CommandType = $Winner.CommandType
                                    Definition  = $Winner.Definition
                                    Path        = $Winner.Module.Path
                                    Version     = $Winner.Module.Version
                                    Guid        = $Winner.Module.Guid
                                }
                            }
                        } $Bindings
                        & $ImportCommand -Name $Request -Global -NoClobber -PassThru -Force:$Reload -ErrorAction Stop
                    } $Importer $Target $Force $Before)
                if ($Imported.Count -ne 1 -or $Imported[0] -isnot [Management.Automation.PSModuleInfo]) {
                    throw "Expected one imported module for '$Module'."
                }
                $ModuleInfo = $Imported[0]
                $Comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
                $MatchesRequest = if ($Targets.ContainsKey($Module)) {
                    $Resolved = $Target
                    if ($Resolved.EndsWith('.psd1', [StringComparison]::OrdinalIgnoreCase)) {
                        $ModuleInfo.Name -eq [IO.Path]::GetFileNameWithoutExtension($Resolved) -and
                        [string]::Equals($ModuleInfo.ModuleBase, [IO.Path]::GetDirectoryName($Resolved), $Comparison)
                    } elseif (Test-Path -LiteralPath $Resolved -PathType Container) {
                        [string]::Equals($ModuleInfo.ModuleBase, $Resolved, $Comparison)
                    } else {
                        [string]::Equals($ModuleInfo.Path, $Resolved, $Comparison)
                    }
                } else {
                    $ModuleInfo.Name -eq $Module
                }
                $Loaded = @(Get-Module | Where-Object {
                        $_.Name -eq $ModuleInfo.Name -and $_.Version -eq $ModuleInfo.Version -and
                        $_.Guid -eq $ModuleInfo.Guid -and [string]::Equals($_.Path, $ModuleInfo.Path, $Comparison)
                    })
                if (-not $MatchesRequest -or -not $ModuleInfo.Path -or -not $ModuleInfo.Version -or $Loaded.Count -ne 1) {
                    throw "Unable to verify the imported installation for '$Module'."
                }
                $Result.Path = $ModuleInfo.Path
                $Result.Version = $ModuleInfo.Version.ToString()
                $Result.CommandConflicts = [string[]]@(Get-DPHiddenCommand -View $View -ModuleInfo $ModuleInfo -Before $Before -Reload:$Force)
                if ($Result.CommandConflicts.Count) {
                    $Result.Status = 'ImportedWithConflicts'
                }
            } catch {
                $Result.Status = 'Failed'
                $Result.Error = $_.Exception.Message
                $Result.ErrorId = 'DPBaseProfileModuleImportFailed'
                $Failure = $_.Exception
                $Failure.Data['DLLPickle.FailedResult'] = $Result.PSObject.Copy()
                $ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
                    $Failure,
                    $Result.ErrorId,
                    [System.Management.Automation.ErrorCategory]::ResourceUnavailable,
                    $Module
                )
                $Result
                $PSCmdlet.ThrowTerminatingError($ErrorRecord)
            }
            $Result
        }

        try {
            Invoke-DPConflictCheck
        } catch {
            Write-Verbose "Invoke-DPConflictCheck failed. $_"
        }
    }
}
