BeforeAll {
    $Manifest = (Resolve-Path "$PSScriptRoot/../../src/DLLPickle/DLLPickle.psd1").Path
    $Child = {
        param($Manifest, $Root, $Guard)
        $ErrorActionPreference = 'Stop'
        $env:PSModulePath = Join-Path $PSHOME Modules
        function Block-Http {
            $script:HttpAttempted = $true
            throw 'Unexpected HTTP'
        }
        Set-Alias Invoke-WebRequest Block-Http
        Set-Alias Invoke-RestMethod Block-Http
        . $Guard
        Enable-BlockedUpdateProxy
        Set-Alias New-DPUpdateHttpHandler Block-Http
        Import-Module Microsoft.PowerShell.PSResourceGet
        function Get-FixtureRecord {
            param([string]$List, $Name = 'Sample', $Version = '1.0', $Location = $Root, $Kind = 'Module')

            # PSResourceInfo has no public constructor or setters for its inventory fields.
            $Type = [Microsoft.PowerShell.PSResourceGet.UtilClasses.PSResourceInfo]
            $Package = [Activator]::CreateInstance($Type, $true)
            $Metadata = [Collections.Generic.Dictionary[string, string]]::new()
            $Metadata['FileList'] = $List
            $Fields = @{
                AdditionalMetadata = $Metadata
                Name = $Name
                Type = [Microsoft.PowerShell.PSResourceGet.UtilClasses.ResourceType]$Kind
                Version = [version]$Version
                InstalledLocation = $Location
            }
            foreach ($Key in $Fields.Keys) {
                $Type.GetField("<$Key>k__BackingField", 'Instance,NonPublic').SetValue($Package, $Fields[$Key])
            }
            $Package
        }
        function global:Get-InstalledPSResource {
            [CmdletBinding()]
            param()
            $script:Queries++
            $script:Records
            if ($script:QueryErrorId) {
                throw [Management.Automation.ErrorRecord]::new(
                    [InvalidOperationException]::new('No packages'),
                    $script:QueryErrorId, 'ObjectNotFound', $null)
            }
            if ($script:FailQuery) { Write-Error 'inventory failed' }
        }
        if (Get-Module DLLPickle -ListAvailable) { throw 'Installed DLLPickle visible' }
        # On Windows, ApplicationData can ignore APPDATA. Intercept the initializer's
        # filesystem read in this child before it can reach a real preferences file.
        function global:Get-Content {
            [CmdletBinding()]
            param($LiteralPath, [switch]$Raw, [switch]$AsByteStream)
            if (!$Raw -or !$AsByteStream -or [IO.Path]::GetFileName($LiteralPath) -ne 'config.json') { throw 'Unexpected file read' }
            $script:FixtureRead = $true
            [Text.Encoding]::UTF8.GetBytes('{"CheckForUpdates":true}')
        }
        Import-Module $Manifest -Force
        if ($script:FixtureRead) { throw 'Import read preferences' }
        if (!(Get-DPConfig -ErrorAction Stop).CheckForUpdates -or !$script:FixtureRead) { throw 'Preferences were not isolated' }
        $Library = [PSObject].Assembly.Location
        $Version = [version][Diagnostics.FileVersionInfo]::GetVersionInfo($Library).FileVersion
        $Path = Join-Path $Root 'Client.dll'
        [IO.File]::Copy($Library, $Path)
        $script:Records = Get-FixtureRecord 'readme|Client.dll' Zebra
        $script:Records = @($Records; Get-FixtureRecord 'readme|Client.dll' Alpha)
        $Rows = @('Client.dll' | Get-ModulesWithDependency)
        $Evidence = @{
            Names = $Rows.Name
            Resource = $Rows[0] -is [Microsoft.PowerShell.PSResourceGet.UtilClasses.PSResourceInfo]
            LegacyType = $Rows[0].PSObject.TypeNames[0]
            Typed = $Rows[0].DependencyVersion -is [version]
            Version = $Rows[0].DependencyVersion
            Expected = $Version
            Path = $Rows[0].DependencyPath
        }

        $script:Records = Get-FixtureRecord 'Client.dll|later/Client.dll.config|other/Client.dll'
        $First = @(Get-ModulesWithDependency Client.dll -ErrorAction SilentlyContinue)
        $Evidence.First = $First[0].DependencyPath

        $script:Records = Get-FixtureRecord 'Client.dll|Second.dll'
        [IO.File]::Copy($Library, (Join-Path $Root Second.dll))
        $Captured = @('Client.dll', 'Second.dll' | Get-ModulesWithDependency -ErrorAction SilentlyContinue)
        $Evidence.Captured = $Captured.DependencyPath
        $Evidence.Original = $Records.PSObject.Properties.Name -contains 'DependencyPath'
        $Evidence.OriginalTypes = $Records.PSObject.TypeNames -contains 'DLLPickle.PSResourceInfo'
        $Evidence.Resources = @($Captured | Where-Object { $_ -is [Microsoft.PowerShell.PSResourceGet.UtilClasses.PSResourceInfo] }).Count

        $script:Records = Get-FixtureRecord 'Client.dll'
        $script:FailQuery = $true
        $ErrorActionPreference = 'Continue'
        $Evidence.LegacyLeaks = 0
        try {
            Get-ModulesWithDependency Client.dll -ErrorAction Continue 2>$null | ForEach-Object { $Evidence.LegacyLeaks++ }
        } catch {
            $Evidence.LegacyFailure = $_.Exception.Message
        }
        $ErrorActionPreference = 'Stop'
        $script:FailQuery = $false

        $null = [IO.Directory]::CreateDirectory((Join-Path $Root 'missing1'))
        [IO.File]::Copy($Library, [IO.Path]::Combine($Root, 'missing1', 'Client.dll'))
        $script:Records = Get-FixtureRecord 'missing[1]\Client.dll|Client.dll'
        $Stale = @(Get-ModulesWithDependency Client.dll -ErrorAction SilentlyContinue -ErrorVariable Problems)
        $Evidence.StalePath = $Stale[0].DependencyPath
        $Evidence.StaleVersion = $Stale[0].DependencyVersion
        $Evidence.Target = $Problems[-1].TargetObject
        try { $null = Get-ModulesWithDependency Client.dll -ErrorAction Stop } catch { $Evidence.Stopped = $true }

        $Base = Join-Path $Root 'module'
        $null = [IO.Directory]::CreateDirectory($Base)
        [IO.File]::Copy($Library, (Join-Path $Base Client.dll))
        $Invalid = @('../Client.dll', '..\Client.dll', $Path, 'C:Client/Client.dll', 'Temp:/Client.dll', 'FileSystem::local/Client.dll', "FileSystem::$Path")
        $Evidence.Unsafe = foreach ($Relative in $Invalid) {
            $script:Records = Get-FixtureRecord "$Relative|Client.dll" -Location $Base
            $Result = @(Get-ModulesWithDependency Client.dll -ErrorAction SilentlyContinue -ErrorVariable Errors)
            $Result.Count -eq 1 -and $null -eq $Result[0].DependencyVersion -and $Errors[-1].TargetObject -eq $Relative
        }

        if (!$IsWindows) {
            $Outside = Join-Path $Root 'outside'
            $null = [IO.Directory]::CreateDirectory($Outside)
            [IO.File]::Copy($Library, (Join-Path $Outside Client.dll))
            $null = [IO.Directory]::CreateSymbolicLink((Join-Path $Base 'out'), $Outside)
            $null = [IO.File]::CreateSymbolicLink((Join-Path $Base 'linked.dll'), $Path)
            & /usr/bin/mkfifo (Join-Path $Base 'pipe.dll')
            if ($LASTEXITCODE) { throw 'Cannot create FIFO' }
            $Evidence.Redirects = foreach ($Relative in 'out/Client.dll', 'linked.dll', 'pipe.dll') {
                $script:Records = Get-FixtureRecord $Relative -Location $Base
                $Leaf = [IO.Path]::GetFileName($Relative)
                $Result = @(Get-ModulesWithDependency $Leaf -ErrorAction SilentlyContinue -ErrorVariable Errors)
                if ($Result.Count -ne 1 -or $null -ne $Result[0].DependencyVersion) { break }
                $Errors[-1].TargetObject -eq (Join-Path $Base $Relative)
            }
        }

        $script:Records = Get-FixtureRecord 'Client.dll'
        $ForDisplay = Get-ModulesWithDependency Client.dll
        $Evidence.LegacyTables = foreach ($DisplayPath in 'darwin/Client.dll', 'windows\Client.dll') {
            $ForDisplay.DependencyPath = $DisplayPath
            $ForDisplay | Out-String -Width 240
        }

        $script:Records = Get-FixtureRecord 'Desktop\Client.dll|Core/Client.dll|Client.dll.config|NotClient.dll|Core/Client.dll'
        $Rows = @(try {
            Find-DPPackageFileEntry -FileName client.dll
        } catch {
            $Evidence.LookupError = $_.Exception.Message
        })
        $Evidence.Paths = $Rows.RelativePath
        if ($Rows.Count) {
            $Evidence.EntryType = $Rows[0].PSObject.TypeNames[0]
            $Evidence.Leaf = $Rows[0].FileName
            $Evidence.Module = $Rows[0].ModuleName
            $Evidence.ModuleVersion = $Rows[0].ModuleVersion
            $Evidence.Location = $Rows[0].InstalledLocation
            $Evidence.Identity = [object]::ReferenceEquals($Rows[0].Package, $Records)
        }

        $script:Records = @(
            Get-FixtureRecord 'A[1]+.dll|A1.dll|A1.dll.config' Beta
            Get-FixtureRecord 'dir/B.dll|A[1]+.dll' Alpha '1.2'
            Get-FixtureRecord 'A[1]+.dll' Alpha '1.10' 'second'
            Get-FixtureRecord 'A[1]+.dll' Alpha '1.10' 'first'
            Get-FixtureRecord 'A[1]+.dll' Alpha '1.10' 'first'
        )
        $script:Queries = 0
        $Names = 'a[1]+.dll', 'B.dll', 'A[1]+.dll'
        $Evidence.Batch = @($Names | Find-DPPackageFileEntry | ForEach-Object {
                "$($_.ModuleName) $($_.ModuleVersion) $($_.InstalledLocation) $($_.RelativePath)"
            })
        $Evidence.Queries = $script:Queries
        $Evidence.Array = @(Find-DPPackageFileEntry -FileName $Names | ForEach-Object {
                "$($_.ModuleName) $($_.ModuleVersion) $($_.InstalledLocation) $($_.RelativePath)"
            })
        $Evidence.NoMatch = @(Find-DPPackageFileEntry -FileName '*.dll').Count

        $script:Records = @(
            Get-FixtureRecord 'Client.dll' Complete
            Get-FixtureRecord '||' Empty
            Get-FixtureRecord '' Absent
            Get-FixtureRecord '| | |' Whitespace
            Get-FixtureRecord ' file |dir/ file ' Spaces
            Get-FixtureRecord 'Client.dll' ScriptHit -Kind Script
            Get-FixtureRecord '' ScriptEmpty -Kind Script
        )
        $Records[2].AdditionalMetadata.Clear()
        $Evidence.Streams = @('Client.dll', 'no.dll' | Find-DPPackageFileEntry -Verbose 3>&1 4>&1 |
            ForEach-Object { "$($_.GetType().Name) $_" })
        $Evidence.Spaced = @(Find-DPPackageFileEntry -FileName ' file ' -WarningAction SilentlyContinue).RelativePath
        $Evidence.FinalRows = @(Find-DPPackageFileEntry -FileName Client.dll -WarningAction SilentlyContinue).Count

        $script:Records = Get-FixtureRecord 'Core/Client.dll'
        $Evidence.Table = Find-DPPackageFileEntry Client.dll | Out-String -Width 240
        $Evidence.Help = (Get-Help DLLPickle\Find-DPPackageFileEntry -Full).Synopsis
        $Evidence.LegacyHelp = (Get-Help DLLPickle\Get-ModulesWithDependency -Full).Synopsis

        $script:Records = Get-FixtureRecord 'Client.dll'
        $script:FailQuery = $true
        $ErrorActionPreference = 'Continue'
        $Evidence.InventoryLeaks = 0
        try {
            Find-DPPackageFileEntry Client.dll -ErrorAction Continue 2>$null | ForEach-Object { $Evidence.InventoryLeaks++ }
        } catch {
            $Evidence.InventoryFailure = $_.Exception.Message
        }
        $ErrorActionPreference = 'Stop'
        $script:FailQuery = $false

        $Evidence.BadNames = foreach ($Bad in 'Core/Client.dll', 'Core\Client.dll') {
            try {
                $null = Find-DPPackageFileEntry -FileName $Bad -ErrorAction Stop
                $false
            } catch [Management.Automation.ParameterBindingException] {
                $true
            }
        }

        $Evidence.LocalEntries = foreach ($Relative in '.\Client.dll', './Client.dll', '././Client.dll') {
            $script:Records = Get-FixtureRecord $Relative
            $Row = Get-ModulesWithDependency Client.dll -ErrorAction SilentlyContinue -ErrorVariable Errors
            [pscustomobject]@{
                Path = $Row.DependencyPath
                Version = $Row.DependencyVersion
                Errors = $Errors.Count
                Recorded = (Find-DPPackageFileEntry Client.dll).RelativePath
            }
        }
        if ($IsWindows) {
            $Evidence.Trailing = foreach ($Relative in 'bad./Client.dll', 'bad /Client.dll', '.. /Client.dll') {
                $script:Records = Get-FixtureRecord "$Relative|Client.dll"
                $Row = Get-ModulesWithDependency Client.dll -ErrorAction SilentlyContinue -ErrorVariable Errors
                $null -eq $Row.DependencyVersion -and $Errors[-1].TargetObject -eq $Relative
            }
        }
        $EmptyId = 'InstalledPackageNotFound,Microsoft.PowerShell.PSResourceGet.Cmdlets.GetInstalledPSResourceCommand'
        $Evidence.EmptyQueries = foreach ($Command in 'Find-DPPackageFileEntry', 'Get-ModulesWithDependency') {
            $script:QueryErrorId = $EmptyId
            $script:Records = @()
            try { @(& $Command Client.dll -ErrorAction Stop).Count } catch { $_.FullyQualifiedErrorId }
            $script:Records = Get-FixtureRecord 'Client.dll'
            $Leaks = 0
            try {
                & $Command Client.dll -ErrorAction Stop | ForEach-Object { $Leaks++ }
            } catch {
                $_.FullyQualifiedErrorId
            }
            $Leaks
            $script:QueryErrorId = 'InstalledPackageNotFound,OtherCommand'
            try { @(& $Command Client.dll -ErrorAction Stop).Count } catch { $_.FullyQualifiedErrorId }
            $script:QueryErrorId = $null
        }

        $Shared = Join-Path $Root Modules
        $Install = [IO.Path]::Combine($Shared, 'Modules', '1.2.3')
        $null = [IO.Directory]::CreateDirectory($Install)
        [IO.File]::Copy($Library, (Join-Path $Install Client.dll))
        [IO.File]::Copy($Library, (Join-Path $Shared Client.dll))
        $Evidence.Installations = foreach ($Location in "$Shared/", $Install) {
            $script:Records = Get-FixtureRecord 'Client.dll' Modules '1.2.3' $Location
            $Row = Get-ModulesWithDependency Client.dll -ErrorAction SilentlyContinue -ErrorVariable Errors
            $Row.DependencyPath -ceq (Join-Path $Install Client.dll) -and $Row.DependencyVersion -eq $Version -and
                !$Errors.Count -and (Find-DPPackageFileEntry Client.dll).InstalledLocation -ceq $Location
        }
        $script:Records = Get-FixtureRecord 'Client.dll' Modules '1.2.4' $Shared
        $Row = Get-ModulesWithDependency Client.dll -ErrorAction SilentlyContinue -ErrorVariable Errors
        $Missing = [IO.Path]::Combine($Shared, 'Modules', '1.2.4', 'Client.dll')
        $Evidence.NoFallback = $null -eq $Row.DependencyVersion -and $Errors[-1].TargetObject -ceq $Missing
        $Evidence.InvalidComponents = foreach ($Name in '.', '..', 'sub/name', 'sub\name', 'C:name', 'Sample') {
            $Number = if ($Name -eq 'Sample') { $null } else { '1.2.3' }
            $script:Records = Get-FixtureRecord 'Client.dll' $Name $Number $Shared
            $Row = Get-ModulesWithDependency Client.dll -ErrorAction SilentlyContinue -ErrorVariable Errors
            $null -eq $Row.DependencyVersion -and $Errors[-1].TargetObject -ceq 'Client.dll'
        }
        if (!$IsWindows) {
            $null = [IO.Directory]::CreateSymbolicLink((Join-Path $Shared Alias), (Join-Path $Shared Modules))
            $null = [IO.Directory]::CreateSymbolicLink((Join-Path $Shared 'Modules/1.2.5'), $Install)
            $Evidence.LinkedComponents = foreach ($Name in 'Alias', 'Modules') {
                $Number = if ($Name -eq 'Alias') { '1.2.3' } else { '1.2.5' }
                $script:Records = Get-FixtureRecord 'Client.dll' $Name $Number $Shared
                $Row = Get-ModulesWithDependency Client.dll -ErrorAction SilentlyContinue -ErrorVariable Errors
                $null -eq $Row.DependencyVersion -and $Errors[-1].TargetObject -ceq [IO.Path]::Combine($Shared, $Name, $Number, 'Client.dll')
            }
        }

        $Evidence.Colons = foreach ($Relative in 'Core/Build:Client.dll', 'Build:Core/Client.dll', 'Build:Client.dll') {
            $Target = [IO.Path]::Combine($Root, $Relative)
            if (!$IsWindows) {
                $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Target))
                [IO.File]::Copy($Library, $Target)
            }
            $script:Records = Get-FixtureRecord $Relative
            $Leaf = [IO.Path]::GetFileName($Relative)
            $Row = Get-ModulesWithDependency $Leaf -ErrorAction SilentlyContinue -ErrorVariable Errors
            if ($IsWindows) {
                $null -eq $Row.DependencyVersion -and $Errors[-1].TargetObject -ceq $Relative
            } else {
                !$Errors.Count -and $Row.DependencyVersion -eq $Version -and $Row.DependencyPath -ceq $Target
            }
        }

        $NoVersion = [IO.Path]::Combine($Root, 'plain', 'Client.dll')
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($NoVersion))
        [IO.File]::WriteAllText($NoVersion, 'No version resource')
        $script:Records = Get-FixtureRecord 'plain/Client.dll|Client.dll'
        $Row = Get-ModulesWithDependency Client.dll -ErrorAction SilentlyContinue -ErrorVariable Errors
        $Evidence.Unversioned = $Row.DependencyPath -ceq $NoVersion -and $null -eq $Row.DependencyVersion -and
            $Errors[-1].TargetObject -ceq $NoVersion
        try { $null = Get-ModulesWithDependency Client.dll -ErrorAction Stop } catch {
            $Evidence.UnversionedStop = $_.TargetObject -ceq $NoVersion
        }

        $Evidence.Contradictions = foreach ($Mismatch in 'Module', 'Version') {
            $script:Records = if ($Mismatch -eq 'Module') {
                Get-FixtureRecord 'Client.dll' Other '1.2.3' $Install
            } else {
                Get-FixtureRecord 'Client.dll' Modules '1.2.4' $Install
            }
            $ExpectedPath = Join-Path $Install Client.dll
            $Row = Get-ModulesWithDependency Client.dll -ErrorAction SilentlyContinue -ErrorVariable Errors
            $Row.DependencyPath -ceq $ExpectedPath -and $null -eq $Row.DependencyVersion -and
                $Errors[-1].TargetObject -ceq $ExpectedPath
            try {
                $null = Get-ModulesWithDependency Client.dll -ErrorAction Stop
                $false
            } catch {
                $_.TargetObject -ceq $ExpectedPath
            }
        }
        $Direct = Join-Path $Shared Simple
        $null = [IO.Directory]::CreateDirectory($Direct)
        [IO.File]::Copy($Library, (Join-Path $Direct Client.dll))
        $script:Records = Get-FixtureRecord 'Client.dll' Simple '1.2.3' $Direct
        $Evidence.UnversionedFolder = (Get-ModulesWithDependency Client.dll -ErrorAction SilentlyContinue).DependencyVersion

        if ($script:HttpAttempted) { throw 'Update check attempted HTTP' }
        $Evidence | Export-Clixml -LiteralPath "$Root/result.xml" -Depth 5
    }

    $ScriptPath = Join-Path $TestDrive 'package.ps1'
    Set-Content -LiteralPath $ScriptPath -Value $Child.ToString()
    $Start = [Diagnostics.ProcessStartInfo]::new([Environment]::ProcessPath)
    $Start.UseShellExecute = $false
    foreach ($Argument in '-NoProfile', '-NonInteractive', '-File', $ScriptPath, $Manifest, $TestDrive, "$PSScriptRoot/../UpdateGuard.ps1") {
        $Start.ArgumentList.Add($Argument)
    }
    foreach ($Key in 'HOME', 'USERPROFILE', 'APPDATA', 'LOCALAPPDATA', 'XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_CACHE_HOME') {
        $Start.Environment[$Key] = $TestDrive
    }
    $Start.Environment['PSModulePath'] = Join-Path $PSHOME Modules
    $Process = [Diagnostics.Process]::Start($Start)
    try {
        # Include cold module imports in the same hard limit as the other FIFO fixtures.
        if (!$Process.WaitForExit(120000)) {
            $Process.Kill($true)
            $null = $Process.WaitForExit(5000)
            throw 'Package lookup timed out'
        }
        $Process.ExitCode | Should -Be 0
    } finally {
        $Process.Dispose()
    }
    $Evidence = Import-Clixml -LiteralPath "$TestDrive/result.xml"
}

Describe 'Installed package file entries' {
    It 'keeps one enriched resource per module, typed file versions and descending names for equal versions' {
        $Evidence.Names | Should -Be @('Zebra', 'Alpha')
        $Evidence.Resource | Should -BeTrue
        $Evidence.LegacyType | Should -BeExactly 'DLLPickle.PSResourceInfo'
        $Evidence.Typed | Should -BeTrue
        $Evidence.Version | Should -Be $Evidence.Expected
        $Evidence.Path | Should -BeExactly (Join-Path $TestDrive Client.dll)
    }

    It 'selects the first exact leaf even before the first delimiter and ignores sidecars' {
        $Evidence.First | Should -BeExactly (Join-Path $TestDrive Client.dll)
    }

    It 'keeps earlier results and the original resource independent across legacy requests' {
        $Evidence.Resources | Should -Be 2
        $Evidence.Captured | Should -Be @((Join-Path $TestDrive Client.dll), (Join-Path $TestDrive Second.dll))
        $Evidence.Original | Should -BeFalse
        $Evidence.OriginalTypes | Should -BeFalse
    }

    It 'stops a failed legacy query without emitting the earlier record' {
        $Evidence.LegacyFailure | Should -Match 'inventory failed'
        $Evidence.LegacyLeaks | Should -Be 0
    }

    It 'reports a stale first path without substituting a later file and honors Stop' {
        $Missing = [IO.Path]::Combine($TestDrive, 'missing[1]', 'Client.dll')
        $Evidence.StalePath | Should -BeExactly $Missing
        $Evidence.StaleVersion | Should -BeNullOrEmpty
        $Evidence.Target | Should -BeExactly $Missing
        $Evidence.Stopped | Should -BeTrue
    }

    It 'rejects traversal, absolute, drive and provider entries before consulting a later copy' {
        $Evidence.Unsafe | Should -Be @($true, $true, $true, $true, $true, $true, $true)
    }

    if (!$IsWindows) {
        It 'rejects linked files, linked ancestors and FIFOs without opening them' {
            $Evidence.Redirects | Should -Be @($true, $true, $true)
        }
    }

    It 'renders the legacy filename column for either path separator' {
        foreach ($Table in $Evidence.LegacyTables) {
            $Table | Should -Match 'Name\s+Version\s+DependencyFileName\s+DependencyVersion'
            $Table | Should -Match '\sClient\.dll\s'
            $Table | Should -Not -Match 'darwin|windows'
        }
    }

    It 'returns all distinct recorded paths, including stale entries, with the typed version and original package' {
        $Evidence.LookupError | Should -BeNullOrEmpty
        $Evidence.Paths | Should -BeExactly @('Core/Client.dll', 'Desktop\Client.dll')
        $Evidence.EntryType | Should -BeExactly 'DLLPickle.PackageFileEntry'
        $Evidence.Module | Should -BeExactly 'Sample'
        $Evidence.ModuleVersion | Should -BeOfType version
        $Evidence.ModuleVersion | Should -Be ([version]'1.0')
        $Evidence.Leaf | Should -BeExactly 'Client.dll'
        $Evidence.Location | Should -BeExactly $TestDrive
        $Evidence.Identity | Should -BeTrue
    }

    It 'uses one snapshot for repeated pipeline requests and orders literal matches by module, numeric version, path and installation' {
        $Evidence.Queries | Should -Be 1
        $Evidence.Batch | Should -BeExactly @(
            'Alpha 1.10 first A[1]+.dll'
            'Alpha 1.10 second A[1]+.dll'
            "Alpha 1.2 $TestDrive A[1]+.dll"
            "Alpha 1.2 $TestDrive dir/B.dll"
            "Beta 1.0 $TestDrive A[1]+.dll"
        )
        $Evidence.Array | Should -BeExactly $Evidence.Batch
        $Evidence.NoMatch | Should -Be 0
    }

    It 'warns once about incomplete coverage and identifies each missing list through verbose output' {
        $Evidence.FinalRows | Should -Be 1
        @($Evidence.Streams -like 'WarningRecord *') | Should -HaveCount 1
        $Evidence.Streams -like 'VerboseRecord *Empty*' | Should -Not -BeNullOrEmpty
        $Evidence.Streams -like 'VerboseRecord *Absent*' | Should -Not -BeNullOrEmpty
        $Evidence.Streams -like 'VerboseRecord *Whitespace*' | Should -Not -BeNullOrEmpty
        $Evidence.Streams -like 'VerboseRecord *Spaces*' | Should -BeNullOrEmpty
        $Evidence.Spaced | Should -BeExactly @(' file ', 'dir/ file ')
        $Evidence.Streams -like 'VerboseRecord *ScriptEmpty*' | Should -BeNullOrEmpty
    }

    It 'imports the package table and explains migration in both help pages' {
        $Evidence.Table | Should -Match 'ModuleName\s+ModuleVersion\s+RelativePath\s*\r?\n'
        $Evidence.Table | Should -Match 'Sample\s+1\.0\s+Core/Client\.dll'
        $Evidence.Table | Should -Not -Match 'InstalledLocation|FileName|Package\s*:'
        $Evidence.Help | Should -Match 'PSResourceGet'
        $Evidence.LegacyHelp | Should -Match 'Deprecated.*Find-DPPackageFileEntry'
    }

    It 'does not report a partial snapshot after a nonterminating retrieval error' {
        $Evidence.InventoryFailure | Should -Match 'inventory failed'
        $Evidence.InventoryLeaks | Should -Be 0
    }

    It 'requires a filename rather than a relative path' {
        $Evidence.BadNames | Should -Be @($true, $true)
    }

    It 'resolves standalone dot components while preserving the recorded path and rejecting Windows suffix aliases' {
        $Evidence.LocalEntries.Recorded | Should -BeExactly @('.\Client.dll', './Client.dll', '././Client.dll')
        foreach ($Entry in $Evidence.LocalEntries) {
            $Entry.Path | Should -BeExactly (Join-Path $TestDrive Client.dll)
            $Entry.Version | Should -BeOfType version
            $Entry.Version | Should -Be $Evidence.Expected
            $Entry.Errors | Should -Be 0
        }
        if ($IsWindows) { $Evidence.Trailing | Should -Be @($true, $true, $true) }
    }

    It 'treats only the exact empty inventory error as zero rows and never emits a partial query' {
        $EmptyId = 'InstalledPackageNotFound,Microsoft.PowerShell.PSResourceGet.Cmdlets.GetInstalledPSResourceCommand'
        $Evidence.EmptyQueries | Should -BeExactly @(0, $EmptyId, 0, 'InstalledPackageNotFound,OtherCommand', 0, $EmptyId, 0, 'InstalledPackageNotFound,OtherCommand')
    }

    It 'checks only the selected version under a shared Modules root and preserves direct locations' {
        $Evidence.Installations | Should -Be @($true, $true)
        $Evidence.NoFallback | Should -BeTrue
        $Evidence.InvalidComponents | Should -Be @($true, $true, $true, $true, $true, $true)
        if (!$IsWindows) { $Evidence.LinkedComponents | Should -Be @($true, $true) }
    }

    It 'allows literal colons in Unix filenames and directories while rejecting them on Windows' {
        $Evidence.Colons | Should -Be @($true, $true, $true)
    }

    It 'reports a missing numeric file version without trying another copy and honors Stop' {
        $Evidence.Unversioned | Should -BeTrue
        $Evidence.UnversionedStop | Should -BeTrue
    }

    It 'rejects conflicting module names or versions in standard direct locations and keeps unversioned folders' {
        $Evidence.Contradictions | Should -Be @($true, $true, $true, $true)
        $Evidence.UnversionedFolder | Should -Be $Evidence.Expected
    }
}
