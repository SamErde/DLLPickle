function Import-DPBaseProfile {
    <#
    .SYNOPSIS
    Preloads DLLPickle dependencies before importing an ordered set of service modules.

    .DESCRIPTION
    Runs Import-DPLibrary first. A setup exception terminates unchanged without a summary.
    A failed, empty or malformed result set emits a failed DependencyPreload summary
    and terminates before any service import. If a module fails, that row is emitted
    and subsequent imports stop. This command does not authenticate to any service.

    Checks known combinations again after all requested imports succeed. Automatic checks share one warning attempt per rule ID until DLLPickle reloads. Use Find-DPModuleConflict after later imports.

    .PARAMETER ModuleName
    Modules to import in the supplied order. Defaults to ExchangeOnlineManagement,
    MicrosoftTeams, Microsoft.Graph.Authentication and Az.Accounts.

    .PARAMETER Force
    Re-import modules even if already loaded.

    .PARAMETER ShowLoaderExceptions
    Display detailed loader exception information from Import-DPLibrary.

    .PARAMETER SuppressLogo
    Suppress the DLLPickle logo.

    .EXAMPLE
    Import-DPBaseProfile -SuppressLogo

    Prepare the default profile in a fresh session.

    .EXAMPLE
    try {
        Import-DPBaseProfile -ModuleName 'ExchangeOnlineManagement', 'Az.Accounts'
    } catch {
        if ($_.FullyQualifiedErrorId -like 'DPBaseProfilePreloadFailed,*') {
            $_.TargetObject.PreloadResults
        }
        throw
    }

    Inspect individual results even if an assignment was interrupted.

    .OUTPUTS
    DLLPickle.ImportDPBaseProfileResult

    One DependencyPreload summary including PreloadResults, then one row per attempted
    module. The DPBaseProfilePreloadFailed error targets the failed summary.
    DPBaseProfileModuleImportFailed targets the module name and carries the failed
    row in $_.Exception.Data['DLLPickle.FailedResult'].

    .NOTES
    Breaking change for the next major version. Use Import-DPLibrary directly to
    decide how to handle partial results. Retry failures in a new PowerShell process.
    #>
    [CmdletBinding()]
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
        $PreloadParameters = @{}
        if ($ShowLoaderExceptions) {
            $PreloadParameters.ShowLoaderExceptions = $true
        }
        if ($SuppressLogo) {
            $PreloadParameters.SuppressLogo = $true
        }

        $PreloadResult = @(Import-DPLibrary @PreloadParameters)
        $FailedPreloadResult = @(
            $PreloadResult | Where-Object {
                $_.Status -isnot [string] -or $_.Status -notin 'Imported', 'Already Loaded', 'Runtime Provided'
            }
        )
        $PreloadFailed = $PreloadResult.Count -eq 0 -or $FailedPreloadResult.Count -gt 0
        $PreloadError = if ($PreloadResult.Count -eq 0) {
            'Dependency preload returned no results.'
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
            PSTypeName     = 'DLLPickle.ImportDPBaseProfileResult'
            Name           = 'DLLPickle'
            Version        = $null
            Kind           = 'DependencyPreload'
            Status         = if ($PreloadFailed) { 'Failed' } else { 'Imported' }
            Error          = $PreloadError
            PreloadResults = $PreloadResult
        }
        if ($PreloadFailed) {
            # Downstream pipeline commands can modify the object before control returns.
            $Summary.PSObject.Copy()
            $ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
                [InvalidOperationException]::new($PreloadError),
                'DPBaseProfilePreloadFailed',
                [System.Management.Automation.ErrorCategory]::InvalidResult,
                $Summary
            )
            $PSCmdlet.ThrowTerminatingError($ErrorRecord)
        }

        $Summary

        foreach ($Module in $ModuleName) {
            try {
                $ImportParameters = @{
                    Name        = $Module
                    ErrorAction = 'Stop'
                }
                if ($Force) {
                    $ImportParameters.Force = $true
                }

                $ImportedModule = Import-Module @ImportParameters -PassThru | Select-Object -First 1
                [PSCustomObject]@{
                    PSTypeName = 'DLLPickle.ImportDPBaseProfileResult'
                    Name       = $Module
                    Version    = if ($ImportedModule) { $ImportedModule.Version.ToString() } else { $null }
                    Kind       = 'Module'
                    Status     = 'Imported'
                    Error      = $null
                }
            } catch {
                $FailedModule = [PSCustomObject]@{
                    PSTypeName = 'DLLPickle.ImportDPBaseProfileResult'
                    Name       = $Module
                    Version    = $null
                    Kind       = 'Module'
                    Status     = 'Failed'
                    Error      = $_.Exception.Message
                }

                $FailedModule
                $_.Exception.Data['DLLPickle.FailedResult'] = $FailedModule
                $ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
                    $_.Exception,
                    'DPBaseProfileModuleImportFailed',
                    [System.Management.Automation.ErrorCategory]::ResourceUnavailable,
                    $Module
                )
                $PSCmdlet.ThrowTerminatingError($ErrorRecord)
            }
        }

        try {
            Invoke-DPConflictCheck
        } catch {
            Write-Verbose "Invoke-DPConflictCheck failed. $_"
        }
    }
}
