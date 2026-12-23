BeforeAll {
    Set-Location -Path $PSScriptRoot
    $ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $BuiltModuleManifestPath = Join-Path $ProjectRoot 'module\DLLPickle\DLLPickle.psd1'
    $RuntimePolicy = Get-Content -LiteralPath (Join-Path $ProjectRoot 'src\DLLPickle\SupportedRuntimeProfiles.json') -Raw | ConvertFrom-Json
    $RuntimeProfile = @($RuntimePolicy.profiles | Where-Object {
            $_.powerShellMajor -eq $PSVersionTable.PSVersion.Major -and $_.powerShellMinor -eq $PSVersionTable.PSVersion.Minor
        })
    if ($RuntimeProfile.Count -ne 1 -or $RuntimeProfile[0].dotnetMajor -ne [Environment]::Version.Major) {
        throw 'The integration-test process does not match exactly one supported runtime profile.'
    }
    $TargetFramework = [string]$RuntimeProfile[0].targetFramework
    function Invoke-PackagePreload {
        param([switch]$LoaderDetails)
        $Probe = {
            param($Manifest, $Guard, $Details)
            $ErrorActionPreference = 'Stop'
            $env:PSModulePath = Join-Path $PSHOME Modules
            . $Guard
            Initialize-UpdateFixture "$PSScriptRoot/preferences"
            $null = New-Item "$FixtureDirectory/DLLPickle" -ItemType Directory -Force
            Set-Content "$FixtureDirectory/DLLPickle/config.json" '{"CheckForUpdates":false,"ShowLogo":false}'
            Import-Module $Manifest -Force
            Assert-UpdateFixture $Manifest
            $Options = @{ SuppressLogo = $true }
            if ($Details -eq 'True') {
                $Options.ShowLoaderExceptions = $true
                $Options.Verbose = $true
            }
            $Rows = @(Import-DPLibrary @Options 4>&1 | Where-Object { $_.PSObject.Properties['Status'] })
            if (!$Rows.Count -or $FixtureAttempts) { throw 'Missing load results or unexpected update' }
            ConvertTo-Json -InputObject $Rows -Compress -Depth 5
        }
        $Path = Join-Path $TestDrive 'PackagePreload.ps1'
        Set-Content $Path $Probe.ToString()
        $Output = & "$PSHOME/pwsh" -NoProfile -NonInteractive -File $Path $BuiltModuleManifestPath "$PSScriptRoot/../UpdateGuard.ps1" $LoaderDetails.IsPresent 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($Output -join ' ')
        $Output | ConvertFrom-Json -ErrorAction Stop
    }
}

Describe 'Built module integration validation' -Tag 'Integration' {
    It 'finds the shipped OData rule and renders advice through both built commands' {
        $Root = Split-Path $BuiltModuleManifestPath -Parent
        Join-Path $Root KnownConflicts.json | Should -Exist

        # The synthetic service names and module initialization stay in a clean child.
        $Probe = {
            param($Manifest, $Guard)
            . $Guard
            Enable-BlockedUpdateProxy
            $ErrorActionPreference = 'Stop'
            $env:PSModulePath = Join-Path $PSHOME Modules
            function Read-RankNineConfig {
                [CmdletBinding()]
                param($LiteralPath, [switch]$Raw, [switch]$AsByteStream)
                if (!$Raw -or !$AsByteStream -or [IO.Path]::GetFileName($LiteralPath) -ne 'config.json') { throw 'Unexpected read' }
                $script:FixtureRead = $true
                [Text.Encoding]::UTF8.GetBytes('{"CheckForUpdates":true}')
            }
            $script:FixtureRead = $false
            Set-Alias -Name Get-Content -Value Read-RankNineConfig -Scope Local
            try {
                Import-Module $Manifest
                if ($script:FixtureRead) { throw 'Import read preferences' }
                if (!(Get-DPConfig -ErrorAction Stop).CheckForUpdates) { throw 'Wrong fixture' }
            } finally {
                Remove-Alias -Name Get-Content -Scope Local
            }
            if (!$script:FixtureRead) { throw 'Getter did not read the isolated config.' }
            foreach ($Name in 'Az.Storage', 'ExchangeOnlineManagement') {
                New-Module -Name $Name -ScriptBlock { Export-ModuleMember } | Import-Module -Scope Local
            }
            $Found = @(Find-DPModuleConflict -WarningAction Stop)
            $Legacy = @(Test-DPLibraryConflict -WarningAction SilentlyContinue -WarningVariable Advice)
            [PSCustomObject]@{
                ModuleRoot = (Get-Command Find-DPModuleConflict).Module.ModuleBase
                Matches = @($Found.id)
                Legacy = @($Legacy.id)
                Advice = @($Advice.Message)
                View = $Found | Out-String -Width 220
                Help = (Get-Help Find-DPModuleConflict -Parameter Warn).Description.Text
                LegacyHelp = (Get-Help Test-DPLibraryConflict).Synopsis
                ProfileHelp = (Get-Help Import-DPModuleProfile -Full | Out-String -Width 220)
                LibraryHelp = (Get-Help Import-DPLibrary -Full | Out-String -Width 220)
                Retired = (Get-Module DLLPickle).ExportedCommands.ContainsKey('Import-DPBaseProfile')
            } | ConvertTo-Json -Compress
        }
        $File = Join-Path $TestDrive CheckCatalog.ps1
        Set-Content -LiteralPath $File -Value $Probe.ToString()
        $Output = & (Join-Path $PSHOME pwsh) -NoProfile -NonInteractive -File $File $BuiltModuleManifestPath "$PSScriptRoot/../UpdateGuard.ps1" 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($Output -join [Environment]::NewLine)
        $Result = $Output | ConvertFrom-Json
        $Result.ModuleRoot | Should -Be $Root
        $Result.Matches | Should -Be @('174-odata-azstorage-exo')
        $Result.Legacy | Should -Be @('174-odata-azstorage-exo')
        $Result.Advice.Count | Should -Be 1
        $Result.Advice[0] | Should -Match 'Get-EXO.*may fail'
        $Result.Advice[0] | Should -Match 'separate PowerShell processes'
        $Result.Advice[0] | Should -Match 'issues/174'
        $Result.View | Should -Match '174\s+Az.Storage, ExchangeOnlineManagement\s+Microsoft.OData.Core\s+Separate processes'
        $Result.Help | Should -Match 'warning'
        $Result.LegacyHelp | Should -Match 'deprecated'
        $Result.ProfileHelp | Should -Match 'ImportedWithConflicts'
        $Result.ProfileHelp | Should -Match 'global'
        $Result.LibraryHelp | Should -Match 'refusal consumes automatic warnings'
        $Result.Retired | Should -BeFalse
    }

    It 'imports DLL dependencies cleanly in PowerShell 7.4+' {
        Test-Path $BuiltModuleManifestPath | Should -BeTrue

        $ImportResults = @(Invoke-PackagePreload -LoaderDetails)

        @($ImportResults | Where-Object Status -EQ 'Failed') | Should -BeNullOrEmpty
    }

    It 'does not preload Azure.Core on the selected runtime profile (regression guard for the Az.Accounts load-context split)' {
        # Az.Accounts 5.x isolates its Azure SDK stack in a private AssemblyLoadContext.
        # Preloading Azure.Core into the default context splits Azure.Core.TokenRequestContext
        # across load contexts and breaks Connect-AzAccount. The net48-only Azure.Core preload
        # (#183) must not regress into any supported preload set.
        $BinPath = Join-Path (Split-Path -Path $BuiltModuleManifestPath -Parent) (Join-Path 'bin' $TargetFramework)

        # Packaging invariant: Azure.Core (and its isolated BCL subgraph) must not be shipped.
        Join-Path $BinPath 'Azure.Core.dll' | Should -Not -Exist
        Join-Path $BinPath 'System.ClientModel.dll' | Should -Not -Exist

        # Behavioral invariant: Import-DPLibrary must not report Azure.Core among preloaded assemblies.
        $ImportResults = @(Invoke-PackagePreload)
        @($ImportResults | Where-Object AssemblyName -EQ 'Azure.Core') | Should -BeNullOrEmpty
        @($ImportResults | Where-Object DLLName -EQ 'Azure.Core.dll') | Should -BeNullOrEmpty
    }

    It 'does not preload the Microsoft.Extensions.* BCL transitives (regression guard for #193 / Az.Resources)' {
        # These are incidental transitives of Microsoft.IdentityModel.Tokens, not part of DLLPickle's
        # identity-coordination purpose. PowerShell does not host-provide them, and preloading our own
        # copies into the default ALC collides with modules that bundle their own (Az.Resources 9.x ->
        # "Microsoft.Extensions.DependencyInjection.Abstractions ... assembly with same name is already
        # loaded"). They are excluded from the bundle via ExcludeAssets in DLLPickle.csproj.
        $BinPath = Join-Path (Split-Path -Path $BuiltModuleManifestPath -Parent) (Join-Path 'bin' $TargetFramework)

        # Packaging invariant: the Extensions BCL transitives must not be shipped.
        Join-Path $BinPath 'Microsoft.Extensions.DependencyInjection.Abstractions.dll' | Should -Not -Exist
        Join-Path $BinPath 'Microsoft.Extensions.Logging.Abstractions.dll' | Should -Not -Exist

        # Behavioral invariant: Import-DPLibrary must not report them among preloaded assemblies,
        # and Microsoft.IdentityModel.Tokens must still load successfully without them bundled.
        $ImportResults = @(Invoke-PackagePreload)
        @($ImportResults | Where-Object DLLName -Like 'Microsoft.Extensions.*') | Should -BeNullOrEmpty
        $Tokens = $ImportResults | Where-Object DLLName -EQ 'Microsoft.IdentityModel.Tokens.dll'
        $Tokens.Status | Should -Not -Be 'Failed'
    }

    It 'ships ProtectedData universally but skips the bundled copy when Windows provides it' {
        $BinPath = Join-Path (Split-Path -Path $BuiltModuleManifestPath -Parent) (Join-Path 'bin' $TargetFramework)
        Join-Path $BinPath 'System.Security.Cryptography.ProtectedData.dll' | Should -Exist

        $ImportResults = @(Invoke-PackagePreload)
        $ProtectedDataResults = @($ImportResults | Where-Object DLLName -EQ 'System.Security.Cryptography.ProtectedData.dll')
        $IsWindowsHost = [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)

        if ($IsWindowsHost) {
            $ProtectedDataResults | Should -BeNullOrEmpty
        } else {
            $ProtectedDataResults | Should -HaveCount 1
            $ProtectedDataResults[0].Status | Should -Not -Be 'Failed'
        }
    }
}
