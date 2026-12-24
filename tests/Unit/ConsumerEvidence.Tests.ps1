BeforeAll {
    $script:Tools = Join-Path $PSScriptRoot '../../tools'
    . "$script:Tools/DLLPickle.ConsumerEvidence.ps1"
    . "$script:Tools/DLLPickle.ProfileEvidence.ps1"

    function Add-TestRequest {
        <# .SYNOPSIS
        Builds a synthetic provider for one real 3.11.1 metadata request.
        #>
        param([string]$TypeName, [string]$Requester, [string]$RequesterHash, [string]$Requested)
        $Rows.Add([pscustomobject]@{
            Stage = 'Exchange'
            Requester = $Requester
            RequesterHash = $RequesterHash
            Requested = $Requested
            TypeName = $TypeName
            Context = 'Default'
            ActualContext = 'Default'
            Resolved = $Requested
            Asset = "bundle/$(($Requested -split ',')[0]).dll"
            Hash = 'a' * 64
            Forwarded = $false
            Failure = $null
        })
    }
}

Describe 'Credential-free consumer evidence' -Tag Unit {
    It 'requires twenty Exchange controls plus four companion processes' {
        $Cases = @(Get-DLLPickleConsumerCase)
        @($Cases.Id | Sort-Object -Unique).Count | Should -Be 24
        foreach ($Order in 'GE', 'EG', 'E', 'TE', 'AE') {
            $Expected = if ($Order -in 'GE', 'EG') { 8 } elseif ($Order -eq 'E') { 4 } else { 2 }
            @($Cases | Where-Object Order -EQ $Order).Count | Should -Be $Expected
        }
    }

    It 'rejects an unverified archive before execution' {
        'invalid' | Set-Content "$TestDrive/ExchangeOnlineManagement.3.10.1.nupkg"
        $ArgsForSuite = @{
            Inventory = @{ Modules = @() }
            PowerShellExecutable = (Get-Process -Id $PID).Path
            Manifest = 'unused'
            OutputPath = "$TestDrive/result.json"
            ArchiveRoot = $TestDrive
        }
        { & "$script:Tools/Invoke-DLLPickleConsumerSuite.ps1" @ArgsForSuite } | Should -Throw '*Unverified archive*'
    }

    It 'fails on absent or stale evidence even with a passing import flag' {
        { Test-DLLPickleConsumerReport @{ Passed = $true } @{} } | Should -Throw '*Missing or failed*'
        { Assert-DLLPickleConsumerSuite @{ Cases = @() } @{} } | Should -Throw '*Incomplete*'
        $Digest = Get-DLLPickleConsumerDigest @{ Pass = $true }
        foreach ($Invalid in $Digest.ToUpperInvariant(), ($Digest + [char]10)) {
            { Get-DLLPickleScenarioFingerprint -ProfileKey example -Scenario @() -ConsumerDigest $Invalid } | Should -Throw
        }
        $First = Get-DLLPickleScenarioFingerprint -ProfileKey example -Scenario @() -ConsumerDigest $Digest
        $First | Should -Not -Be (Get-DLLPickleScenarioFingerprint -ProfileKey example -Scenario @())
        $First | Should -Not -Be (Get-DLLPickleScenarioFingerprint -ProfileKey example -Scenario @() -ConsumerDigest ('b' * 64))
    }

    It 'fails on worker <Kind>' -ForEach @(
        @{ Kind = 'timeout'; Body = 'Start-Sleep -Seconds 10'; Wait = 1; Message = '*Timed out*' }
        @{ Kind = 'late'; Body = '"{}" | Set-Content $args[1]; exit 8'; Wait = 30; Message = '*exit 8*' }
        @{ Kind = 'after-file'; Body = '"{}" | Set-Content $args[1]; Start-Sleep 10'; Wait = 2; Message = '*Timed out*' }
        @{ Kind = 'duplicate'; Body = '''{"Mode":"active","mode":"original"}'' | Set-Content $args[1]'; Wait = 30; Message = '*duplicate*' }
        @{ Kind = 'large'; Body = '"x" * 5MB | Set-Content $args[1]'; Wait = 30; Message = '*Oversized*' }
        @{ Kind = 'crash'; Body = 'exit 7'; Wait = 30; Message = '*exit 7*' }
    ) {
        $Work = (New-Item -ItemType Directory "$TestDrive/$Kind").FullName
        Copy-Item "$script:Tools/DLLPickle.ConsumerEvidence.ps1" $Work
        $Body | Set-Content "$Work/Invoke-DLLPickleConsumerProbe.ps1"
        . "$Work/DLLPickle.ConsumerEvidence.ps1"
        $Engine = (Get-Process -Id $PID).Path
        { Invoke-DLLPickleConsumerChild -Request @{} -Work $Work -Executable $Engine -TimeoutSeconds $Wait } | Should -Throw $Message
    }

    It 'rejects substituted, incomplete or failed bindings after a valid control' {
        $Rows = [Collections.Generic.List[object]]::new()
        $Requester = 'exchange/Microsoft.Exchange.Management.AdminApiProvider.dll'
        $RequesterHash = 'E8A0C92793547618A81A3FE8B202852186EA1BB8F6D104C339AAE93C89105223'
        $Metadata = @{ Requester = $Requester; RequesterHash = $RequesterHash; Requested = 'Microsoft.Identity.Client, Version=4.90.0.0, Culture=neutral, PublicKeyToken=0a613f4dd989e8ae' }
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.MsalException' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.MsalServiceException' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.IPublicClientApplication' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.IConfidentialClientApplication' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.AuthenticationResult' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.ConfidentialClientApplicationBuilder' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.BrokerOptions' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.PublicClientApplicationBuilder' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.LogLevel' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.IAccount' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.DeviceCodeResult' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.MsalUiRequiredException' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.MsalClientException' @Metadata
        $Requester = 'exchange/Microsoft.Exchange.Management.AdminApiProvider.dll'
        $RequesterHash = 'E8A0C92793547618A81A3FE8B202852186EA1BB8F6D104C339AAE93C89105223'
        $Metadata = @{ Requester = $Requester; RequesterHash = $RequesterHash; Requested = 'System.IdentityModel.Tokens.Jwt, Version=8.22.0.0, Culture=neutral, PublicKeyToken=31bf3856ad364e35' }
        Add-TestRequest -TypeName 'System.IdentityModel.Tokens.Jwt.JwtSecurityToken' @Metadata
        $Requester = 'exchange/Microsoft.Exchange.Management.AdminApiProvider.dll'
        $RequesterHash = 'E8A0C92793547618A81A3FE8B202852186EA1BB8F6D104C339AAE93C89105223'
        $Metadata = @{ Requester = $Requester; RequesterHash = $RequesterHash; Requested = 'Microsoft.Identity.Client, Version=4.90.0.0, Culture=neutral, PublicKeyToken=0a613f4dd989e8ae' }
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.IClientApplicationBase' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.AcquireTokenSilentParameterBuilder' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.BaseAbstractAcquireTokenParameterBuilder`1' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.AcquireTokenInteractiveParameterBuilder' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.AbstractApplicationBuilder`1' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.LogCallback' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.BaseAbstractApplicationBuilder`1' @Metadata
        $Requester = 'exchange/Microsoft.Exchange.Management.AdminApiProvider.dll'
        $RequesterHash = 'E8A0C92793547618A81A3FE8B202852186EA1BB8F6D104C339AAE93C89105223'
        $Metadata = @{ Requester = $Requester; RequesterHash = $RequesterHash; Requested = 'Microsoft.Identity.Client.Broker, Version=4.85.2.0, Culture=neutral, PublicKeyToken=0a613f4dd989e8ae' }
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.Broker.BrokerExtension' @Metadata
        $Requester = 'exchange/Microsoft.Exchange.Management.AdminApiProvider.dll'
        $RequesterHash = 'E8A0C92793547618A81A3FE8B202852186EA1BB8F6D104C339AAE93C89105223'
        $Metadata = @{ Requester = $Requester; RequesterHash = $RequesterHash; Requested = 'Microsoft.Identity.Client, Version=4.90.0.0, Culture=neutral, PublicKeyToken=0a613f4dd989e8ae' }
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.AcquireTokenForClientParameterBuilder' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.AbstractAcquireTokenParameterBuilder`1' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.Prompt' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.AcquireTokenWithDeviceCodeParameterBuilder' @Metadata
        Add-TestRequest -TypeName 'Microsoft.Identity.Client.AcquireTokenByUsernamePasswordParameterBuilder' @Metadata
        $Requester = 'exchange/Microsoft.Exchange.Management.ExoPowershellGalleryModule.dll'
        $RequesterHash = 'E1666974B90628F1ACC619803A47B9119F0157C3217EEC0C6CD4427126FCDE47'
        $Metadata = @{ Requester = $Requester; RequesterHash = $RequesterHash; Requested = 'System.IdentityModel.Tokens.Jwt, Version=8.22.0.0, Culture=neutral, PublicKeyToken=31bf3856ad364e35' }
        Add-TestRequest -TypeName 'System.IdentityModel.Tokens.Jwt.JwtSecurityTokenHandler' @Metadata
        $Requester = 'exchange/Microsoft.Exchange.Management.ExoPowershellGalleryModule.dll'
        $RequesterHash = 'E1666974B90628F1ACC619803A47B9119F0157C3217EEC0C6CD4427126FCDE47'
        $Metadata = @{ Requester = $Requester; RequesterHash = $RequesterHash; Requested = 'Microsoft.IdentityModel.Tokens, Version=8.22.0.0, Culture=neutral, PublicKeyToken=31bf3856ad364e35' }
        Add-TestRequest -TypeName 'Microsoft.IdentityModel.Tokens.SecurityTokenHandler' @Metadata
        $Case = Get-DLLPickleConsumerCase | Where-Object Id -EQ '3.11.1-none-E-True'
        $HostInfo = @{ Platform = 'linux'; Architecture = 'x64'; PowerShellVersion = '7.6.7'; DotNetVersion = '10.0.13'; TargetFramework = 'net10.0' }
        $Loaded = @(
            foreach ($Name in 'Microsoft.Identity.Client', 'Microsoft.Identity.Client.Broker', 'Microsoft.Identity.Client.Extensions.Msal',
                'Microsoft.Identity.Client.NativeInterop', 'Microsoft.IdentityModel.Abstractions', 'Microsoft.IdentityModel.Logging',
                'Microsoft.IdentityModel.JsonWebTokens', 'Microsoft.IdentityModel.Tokens', 'System.IdentityModel.Tokens.Jwt') {
                $File = "bundle/$Name.dll"
                $Match = $Rows | Where-Object Asset -EQ $File | Select-Object -First 1
                @{ Asset = $File; Context = 'Default'; Hash = 'a' * 64; Identity = $Match.Requested }
            }
        )
        $Pkcs = @{ Asset = 'runtime/System.Security.Cryptography.Pkcs.dll'; Context = 'Default'; Hash = 'a' * 64 }
        $Record = @{
            Id = $Case.Id
            Platform = 'linux'
            Architecture = 'x64'
            PowerShell = '7.6.7'
            Clr = '10.0.13'
            Failures = @()
            Rows = $Rows.ToArray()
            Pkcs = $Pkcs.Asset
            PkcsHash = $Pkcs.Hash
            NativePaths = @('bundle/runtimes/linux-x64/native')
            NativeAsset = 'bundle/runtimes/linux-x64/native/libmsalruntime.so'
            NativeHash = 'a' * 64
            InteropHash = 'a' * 64
            Preloaded = @($Loaded.Asset -replace '^bundle/', '')
            Snapshots = @(@{ Step = 'start' }, @{ Step = 'preload'; Assets = $Loaded }, @{ Step = 'E'; Assets = $Loaded + @($Pkcs) })
        }
        Assert-DLLPickleConsumerCoverage -Result $Record -Case $Case -RuntimeProfile $HostInfo
        foreach ($Tfm in 'net8.0','net9.0') {
            $HostInfo.TargetFramework = $Tfm
            { Assert-DLLPickleDirectShape $Record $Case $HostInfo } | Should -Throw '*Bcl.Cryptography coverage*'
        }
        $HostInfo.TargetFramework = 'net10.0'
        $DeferredCase = @{ Id = $Case.Id; Graph = $Case.Graph; Order = $Case.Order; Preload = $Case.Preload; Exchange = $Case.Exchange; Mode = 'deferred' }
        $Final = $Record.Snapshots[-1].Assets
        $Record.Snapshots[-1].Assets = $Loaded
        { Assert-DLLPickleConsumerCoverage $Record $DeferredCase $HostInfo } | Should -Throw '*final transition*'
        $Record.Transitions = @(@{ Step = 'final'; Assets = $Final })
        Assert-DLLPickleConsumerCoverage $Record $DeferredCase $HostInfo
        $Record.Transitions[-1].Assets = $Loaded
        { Assert-DLLPickleConsumerCoverage $Record $DeferredCase $HostInfo } | Should -Throw '*PKCS*'
        $Record.Snapshots[-1].Assets = $Final
        foreach ($Key in 'Requester', 'RequesterHash', 'Asset', 'Hash', 'ActualContext', 'TypeName', 'Resolved', 'Failure') {
            $Old = $Record.Rows[0].$Key
            $Record.Rows[0].$Key = if ($Key -eq 'Hash') { 'b' * 64 } elseif ($Key -eq 'Resolved') { $Old.Replace('4.90.', '4.84.') } else { 'wrong' }
            { Assert-DLLPickleConsumerCoverage -Result $Record -Case $Case -RuntimeProfile $HostInfo } | Should -Throw
            $Record.Rows[0].$Key = $Old
        }
        $Record.Rows[1].Failure = 'FileLoadException 0x80131040'
        $Record.Failures = @('deliberate failure')
        { Assert-DLLPickleConsumerCoverage $Record $Case $HostInfo } | Should -Throw
        Assert-DLLPickleDirectShape $Record $Case $HostInfo
        $Record.Rows[0].ActualContext = 'shadow'
        { Assert-DLLPickleDirectShape $Record $Case $HostInfo } | Should -Throw
        $Record.Rows[0] = $Record.Rows[1]
        { Assert-DLLPickleDirectShape $Record $Case $HostInfo } | Should -Throw '*coverage*'
        { Assert-DLLPickleConsumerCoverage -Result $Record -Case $Case -RuntimeProfile $HostInfo } | Should -Throw '*coverage*'
        $Record.Rows = @()
        { Assert-DLLPickleConsumerCoverage -Result $Record -Case $Case -RuntimeProfile $HostInfo } | Should -Throw '*coverage*'
        $Record.Platform = 'windows'
        { Assert-DLLPickleConsumerCoverage -Result $Record -Case $Case -RuntimeProfile $HostInfo } | Should -Throw '*profile*'
    }
}

Describe 'Blocked collection contract' -Tag Unit {
    BeforeAll {
        . "$script:Tools/DLLPickle.Collection.ps1"
        $Plan = @(Get-DLLPickleWorkerPlan '7.6')
    }

    It 'predeclares the full ledger including four distinct #174 workers' {
        $Plan.Count | Should -Be 56
        @($Plan.Id | Sort-Object -Unique).Count | Should -Be 32
        @($Plan.Key | Sort-Object -Unique).Count | Should -Be 56
        @($Plan | Where-Object Id -Like '*174-*').Count | Should -Be 4
        @($Plan | Where-Object Mode -EQ deferred).Count | Should -Be 24
    }

    It 'rejects invalid or over-budget transport times' {
        foreach ($Duration in -1, 0, 60000, 0.5, '5', '100000', $null) {
            { Assert-DLLPickleTransportTime $Duration } | Should -Throw
        }
        Assert-DLLPickleTransportTime 59999L
    }

    It 'rejects a hidden or mixed error even after an expected Teams error' {
        $Expected = 'must call the Connect-MicrosoftTeams cmdlet before calling any other cmdlets'
        { Assert-DLLPickleCommandError 'Get-Team' @($Expected) } | Should -Not -Throw
        { Assert-DLLPickleCommandError 'Get-Team' @($Expected,'unrelated') } | Should -Throw
        { Assert-DLLPickleCommandError 'Get-ConnectionInformation' @($Expected) } | Should -Throw
    }

    It 'rejects same-count substitution, missing scan, wrong owner and wrong scope' {
        $Expected = @{ path = 'az/a'; sha256 = 'a'; scope = @('identity'); parentScope = @{ '1' = 10 }; typeList = @('one'); memberList = @('two'); special = @(); exports = @() }
        $Scan = $Expected.Clone()
        $Scan.Scanned = $true
        $Scan.SameContext = $true
        { Assert-DLLPickleScan $Expected $Scan } | Should -Not -Throw
        foreach ($Field in 'path','sha256','scope','parentScope','typeList','memberList','special','exports','Scanned','SameContext') {
            $Bad = $Scan.Clone()
            $Bad[$Field] = @('wrong')
            { Assert-DLLPickleScan $Expected $Bad } | Should -Throw
        }
        $Expected.typeList = $Expected.memberList = @()
        { Assert-DLLPickleScan $Expected $null } | Should -Throw
    }

    It 'binds imported format and type data to the module digest' {
        $Root = (New-Item -ItemType Directory "$TestDrive/format").FullName
        'module' | Set-Content "$Root/Module.psd1"
        $Original = Get-DLLPickleModuleDigest $Root
        'format' | Set-Content "$Root/Module.Format.ps1xml"
        $Format = Get-DLLPickleModuleDigest $Root
        $Format | Should -Not -BeExactly $Original
        'changed' | Set-Content "$Root/Module.Format.ps1xml"
        Get-DLLPickleModuleDigest $Root | Should -Not -BeExactly $Format
        'format' | Set-Content "$Root/Module.Format.ps1xml"
        'types' | Set-Content "$Root/Module.Types.ps1xml"
        Get-DLLPickleModuleDigest $Root | Should -Not -BeExactly $Format
    }

    It 'requires both exact Exchange prerequisites but keeps the live inventory at six' {
        $Root = Join-Path $TestDrive 'gallery'
        $Names = @('Microsoft.Graph.Authentication/2.42.0','ExchangeOnlineManagement/3.11.1','Az.Storage/9.8.0',
            'Az.Accounts/5.5.5','MicrosoftTeams/8.1.0','Az.Resources/10.2.3')
        foreach ($Name in $Names) { $null = New-Item -ItemType Directory (Join-Path $Root $Name) -Force }
        { Get-DLLPickleLiveInput $Root } | Should -Throw '*Unexpected module root*'
        foreach ($Name in 'PowerShellGet/2.2.6','PackageManagement/1.4.8.1') {
            $null = New-Item -ItemType Directory (Join-Path $Root $Name) -Force
        }
        Mock Get-DLLPickleModuleDigest {
            if ($Root -like '*PowerShellGet*' -and (Test-Path (Join-Path $Root 'changed.dll'))) { return 'changed' }
            $AllPins[$Pin.Key]
        }
        $Live = Get-DLLPickleLiveInput $Root
        $Live.Count | Should -Be 6
        $Live.Contains('PowerShellGet/2.2.6') | Should -BeFalse
        'mutated' | Set-Content "$Root/PowerShellGet/2.2.6/changed.dll"
        { Get-DLLPickleLiveInput $Root } | Should -Throw '*Unknown live module PowerShellGet*'
        $null = New-Item -ItemType Directory "$Root/unexpected"
        { Get-DLLPickleLiveInput $Root } | Should -Throw '*Unexpected module root*'
    }

    It 'retains all unfinished keys on setup failure and rejects a reused ledger' {
        $Path = "$TestDrive/ledger.json"
        Initialize-DLLPickleLedger '7.6' 'profile' $Path ([datetime]::UtcNow)
        $Ledger = Read-DLLPickleReceipt $Path
        @($Ledger.Workers | Where-Object Status -EQ unfinished).Count | Should -Be 56
        { Assert-DLLPickleLedger $Ledger $Plan 'profile' } | Should -Not -Throw
        { Initialize-DLLPickleLedger '7.6' 'profile' $Path ([datetime]::UtcNow) } | Should -Throw
        $Ledger.Workers[8].Nonce = $Ledger.Workers[9].Nonce
        { Assert-DLLPickleLedger $Ledger $Plan 'profile' } | Should -Throw
    }

    It 'never accepts legacy comparisons, stale attempts or late failures in collection mode' {
        $Folder = (New-Item -ItemType Directory "$TestDrive/old").FullName
        $Parameters = @{
            EvidenceRoot = $Folder; OutputPath = "$TestDrive/summary.json"; Collection = $true; JobStatus = 'success'
        }
        $Tool = "$script:Tools/New-DLLPickleProfileEvidenceSummary.ps1"
        $First = & $Tool @Parameters
        foreach ($Key in $First.ExpectedProfileKeys) {
            $Dir = New-Item -ItemType Directory "$Folder/$Key"
            @{ ProfileKey = $Key; Status = 'AcceptedUnchanged' } | ConvertTo-Json | Set-Content "$Dir/baseline-comparison.json"
        }
        $Repeated = & $Tool @Parameters
        $Repeated.MissingProfileKeys.Count | Should -Be 9
        $Repeated.ReadyForCandidateUpdate | Should -BeFalse
        $Repeated.AggregateFindingFingerprint | Should -BeExactly $First.AggregateFindingFingerprint
        $Parameters.JobStatus = 'failure'
        $Late = & $Tool @Parameters
        $Late.ReadyForCandidateUpdate | Should -BeFalse
        $Late.AggregateFindingFingerprint | Should -Not -Be $First.AggregateFindingFingerprint
    }

    It 'selects exactly one platform-specific PKCS file for each declared runtime' {
        . "$script:Tools/DLLPickle.ConsumerScopes.ps1"
        $Scopes = Get-DLLPickleScope
        foreach ($Version in '7.4.21','7.5.12','7.6.7') {
            foreach ($Platform in 'windows','linux','macos') {
                $Request = @{ Profile = @{ PowerShellVersion = $Version; Platform = $Platform; Architecture = 'x64' } }
                $Spec = Get-DLLPickleRuntimeScope $Scopes $Request.Profile
                $Spec.path | Should -BeExactly "runtime/$Version-$Platform-x64/System.Security.Cryptography.Pkcs.dll"
                Get-DLLPickleAssetKey 'runtime/System.Security.Cryptography.Pkcs.dll' | Should -BeExactly $Spec.path
                $Spec.refs.Count | Should -Be 0
                $Spec.typeList.Count | Should -Be 0
            }
        }
        $Request.Profile.Architecture = 'arm64'
        { Get-DLLPickleRuntimeScope $Scopes $Request.Profile } | Should -Throw
        $Request.Profile.Architecture = 'x64'
        $Scopes['copy'] = $Spec
        { Get-DLLPickleRuntimeScope $Scopes $Request.Profile } | Should -Throw
    }

    It 'rejects a different RID even with matching PKCS identity and self-consistent final hash' {
        . "$script:Tools/DLLPickle.ConsumerScopes.ps1"
        $Scopes = Get-DLLPickleScope
        $Spec = $Scopes['7.4.21-linux-x64-host']
        $Other = $Scopes['7.4.21-macos-x64-host']
        $Spec.sha256 | Should -Not -Be $Other.sha256
        $Identity = 'System.Security.Cryptography.Pkcs, Version=8.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a'
        $Asset = @{ Context = 'Default'; Identity = $Identity; Hash = $Spec.sha256; Asset = 'runtime/System.Security.Cryptography.Pkcs.dll' }
        $Result = @{ Pkcs = $Asset.Asset; PkcsHash = $Asset.Hash; Transitions = @(@{ Step = 'final'; Assets = @($Asset) }) }
        $Record = @{ Hash = $Spec.sha256; Identity = $Identity; Context = 'Default' }
        { Assert-DLLPickleRuntimeOwner $Result $Record $Spec } | Should -Not -Throw
        $Record.Hash = $Other.sha256
        { Assert-DLLPickleRuntimeOwner $Result $Record $Spec } | Should -Throw
        $Record.Hash = $Spec.sha256
        $Result.PkcsHash = $Other.sha256
        $Asset.Hash = $Other.sha256
        { Assert-DLLPickleRuntimeOwner $Result $Record $Spec } | Should -Throw
    }

    It 'keeps all 34 original files plus six platform PKCS files, including shared bytes and nested ASN.1' {
        . "$script:Tools/DLLPickle.ConsumerScopes.ps1"
        $Scopes = Get-DLLPickleScope
        $Scopes.Count | Should -Be 40
        @($Scopes.Values.sha256 | Sort-Object -Unique).Count | Should -Be 38
        $Bcl = $Scopes['3.11.1-Microsoft.Bcl.Cryptography']
        $Bcl.typeList.Count | Should -Be 10
        $Bcl.memberList.Count | Should -Be 57
        @($Bcl.typeList | Where-Object { $_ -like '*+Scope' }).Count | Should -Be 1
    }

    It 'recomputes original commands, source and slot state under the exact attempt' {
        $Folder = (New-Item -ItemType Directory "$TestDrive/current").FullName
        $Key = 'ps7.6-net10.0-windows-x64'
        $Path = "$Folder/scenario-evidence.json"
        Initialize-DLLPickleLedger '7.6' $Key $Path ([datetime]::UtcNow)
        $Ledger = Read-DLLPickleReceipt $Path
        $Ledger.Stage = 'workers'
        $Runtime = [ordered]@{ Platform = 'windows'; Architecture = 'x64'; PowerShellVersion = '7.6.7'; DotNetVersion = '10.0.13'; TargetFramework = 'net10.0' }
        $Ledger.Inputs = [ordered]@{
            Profile = $Key; Runtime = $Runtime; Commit = $Ledger.Commit; Lock = 'old'
            Live = [ordered]@{ 'Az.Storage/9.8.0' = 'one'; 'ExchangeOnlineManagement/3.11.1' = 'two' }
        }
        $Ledger.Source = Get-DLLPickleConsumerDigest $Ledger.Inputs
        Assert-DLLPickleLedger $Ledger $Plan $Key
        foreach ($Property in 'Platform','Architecture','PowerShellVersion','DotNetVersion','TargetFramework') {
            $Saved = $Runtime[$Property]
            $Runtime[$Property] = if ($Property -eq 'Platform') { 'linux' } else { 'unexpected' }
            $Ledger.Source = Get-DLLPickleConsumerDigest $Ledger.Inputs
            { Assert-DLLPickleLedger $Ledger $Plan $Key } | Should -Throw '*runtime*'
            $Runtime[$Property] = $Saved
        }
        $Ledger.Source = Get-DLLPickleConsumerDigest $Ledger.Inputs
        $Slot = $Ledger.Workers[4]
        $Slot.Status = 'observed'
        $Slot.TransportMilliseconds = 5
        $Slot.DirectFailures = 0
        $Slot.Exit = 0
        $Evidence = [ordered]@{
            Id = $Plan[4].Id; PowerShell = '7.6.7'; Platform = 'windows'; Architecture = 'x64'; Clr = '10.0.13'
            Failures = @(); Phases = @('host','import/Az.Storage','import/ExchangeOnlineManagement','complete')
            Tracked = @(@{ Name = 'a'; FullName = 'a'; Alc = 'Default'; Sha256 = 'a' * 64; Platform = 'windows'; Architecture = 'x64' })
            Transitions = @('import/Az.Storage','import/ExchangeOnlineManagement','command/Get-AzStorageAccount','command/Get-ConnectionInformation','final' |
                ForEach-Object { @{ Step = $_ } })
            Commands = @(
                @{ Module = 'Az.Storage'; Source = 'Az.Storage'; Target = 'Get-AzStorageAccount'; Version = '9.8.0'; Activated = $false; State = 'complete'; Errors = @(); InRoot = $true }
                @{ Module = 'ExchangeOnlineManagement'; Source = 'ExchangeOnlineManagement'; Target = 'Get-ConnectionInformation'; Version = '3.11.1'; Activated = $false; State = 'complete'; Errors = @(); InRoot = $true }
            )
        }
        $Receipt = [ordered]@{ Key = $Slot.Key; Mode = 'original'; Nonce = $Slot.Nonce; Source = $Ledger.Source; Evidence = $Evidence }
        $Evidence.Phases = @('host|import/Az.Storage','import/ExchangeOnlineManagement','complete')
        { Get-DLLPickleDiagnosticStatus $Evidence $Plan[4] $Ledger.Inputs } | Should -Throw '*phase coverage*'
        $Evidence.Phases = @('host','import/Az.Storage','import/ExchangeOnlineManagement','complete')
        # Recomputed transport hashes must not hide forged command or status information.
        foreach ($Mutation in 'none','status','lookup','stage','inputs','attempt') {
            $Slot.Status = if ($Mutation -eq 'status') { 'binding-failure' } else { 'observed' }
            $Evidence.Commands[0].Target = if ($Mutation -eq 'lookup') { 'Get-Team' } else { 'Get-AzStorageAccount' }
            $Evidence.Phases[1] = if ($Mutation -eq 'stage') { 'complete' } else { 'import/Az.Storage' }
            $Ledger.Inputs.Lock = if ($Mutation -eq 'inputs') { 'wrong' } else { 'old' }
            if ($Mutation -eq 'attempt') { $Ledger.Attempt = 'different-attempt' }
            $Receipt | ConvertTo-Json -Depth 16 | Set-Content "$Folder/worker-4.json"
            $Parsed = Read-DLLPickleReceipt "$Folder/worker-4.json"
            $Slot.Digest = Get-DLLPickleConsumerDigest $Parsed
            $Slot.Observation = Get-DLLPickleObservationDigest $Parsed.Evidence
            Save-DLLPickleLedger $Ledger $Path
            $Finding = Get-DLLPickleBlockedFinding $Folder $Key '7.6' 'failure'
            $Expected = switch ($Mutation) { 'none' { 'BlockedCollection' } 'inputs' { 'InvalidCell' } 'attempt' { 'InvalidCell' } default { 'InvalidWorker' } }
            $Finding.Status | Should -BeExactly $Expected -Because $Mutation
            if ($Mutation -eq 'lookup') { $FirstInvalid = $Finding.FindingFingerprint }
            if ($Mutation -eq 'stage') { $Finding.FindingFingerprint | Should -Not -Be $FirstInvalid }
        }
    }

    It 'reads real nested references, generic members, exports and empty scopes on a synthetic PE' {
        # Use a fresh process so the synthetic assemblies cannot affect later tests or lock the test drive.
        $Path = Join-Path $TestDrive 'scan.ps1'
        @'
param($Tools, $Root)
$ErrorActionPreference = 'Stop'
. "$Tools/DLLPickle.Collection.ps1"
. "$Tools/DLLPickle.ConsumerScopes.ps1"
$ProviderPath = Join-Path $Root 'Provider.dll'
$File = Join-Path $Root 'Consumer.dll'
Add-Type -OutputAssembly $ProviderPath -TypeDefinition 'namespace Fixture { public class Outer { public class Inner {} } public class Box<T> { public void Take(T value) {} } public class Moved {} }'
Add-Type -OutputAssembly $File -ReferencedAssemblies $ProviderPath -TypeDefinition @"
using Fixture;
[assembly:System.Runtime.CompilerServices.TypeForwardedTo(typeof(Moved))]
public class Reader { public Outer.Inner Read(Box<int> b) { b.Take(1); return null; } }
"@
$Default = [Runtime.Loader.AssemblyLoadContext]::Default
$Library = $Default.LoadFromAssemblyPath($ProviderPath)
$Consumer = $Default.LoadFromAssemblyPath($File)
$Family = $Library.GetName().Name
$Target = "$Family/0.0.0.0"
$Request = @{ Profile = @{ TargetFramework = 'test'; PowerShellVersion = '7.4.21'; Platform = 'linux'; Architecture = 'x64' }; Order = 'E' }
$Expected = @{
    path = 'bundle/test/Consumer.dll'; sha256 = (Get-FileHash $File).Hash
    assembly = @($Consumer.GetName().Name, '0.0.0.0'); scope = $Family
    parentScope = [ordered]@{ '16777223' = 10; '16777224' = 31; '16777225' = 10 }
    typeList = @("16777223 $Target/Fixture.Outer", "16777224 $Target/Fixture.Outer+Inner", ('16777225 {0}/Fixture.Box`1' -f $Target))
    memberList = @()
    special = @(,@(167772165,452984833,($Target + '/Fixture.Box`1'),'1512250108','Take','2001011300'))
    exports = @(,@('Fixture.Moved',2097152,$Target))
}
function Get-BindingAsset($Path) {
    if ($Path -eq $File) { return 'bundle/Consumer.dll' }
    if ($Path -eq $ProviderPath) { return 'bundle/Provider.dll' }
    throw 'Not selected.'
}
function Get-BindingHash($Path) { (Get-FileHash $Path).Hash }
$HostScope = (Get-DLLPickleScope)['7.4.21-linux-x64-host']
function Get-DLLPickleScope { [ordered]@{ synthetic = $Expected; '7.4.21-linux-x64-host' = $HostScope } }
$Evidence = @{ Scopes = [Collections.Generic.List[object]]::new() }
$Failures = [Collections.Generic.List[string]]::new()
Get-DLLPickleScopeScan $Consumer $Expected
Read-DLLPickleEdge 'walk'
$Scan = $Evidence.Scopes[0]
if ($Failures.Count -or $Scan.State -ne 'scanned' -or $Scan.Edges.Count -ne 4 -or $Scan.Edges[3].Signature -notlike '*Take*') {
    throw "Unexpected scoped results $Failures"
}
$Expected.scope = 'Absent'
$Expected.typeList = $Expected.special = @()
$Expected.parentScope = [ordered]@{}
Get-DLLPickleScopeScan $Consumer $Expected
$Other = [Runtime.Loader.AssemblyLoadContext]::new('Default', $true)
try {
    $Rejected = $false
    try { Get-DLLPickleScopeScan ($Other.LoadFromAssemblyPath($File)) $Expected } catch { $Rejected = $true }
    if (!$Rejected) { throw 'Accepted a second context.' }
} finally { $Other.Unload() }
$Expected.sha256 = '0' * 64
$Rejected = $false
try { Get-DLLPickleScopeScan $Consumer $Expected } catch { $Rejected = $true }
if (!$Rejected) { throw 'Accepted a substituted requester.' }
'@ | Set-Content -LiteralPath $Path
        $Log = & ([Environment]::ProcessPath) -NoProfile -NonInteractive -File $Path $script:Tools $TestDrive 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($Log | Out-String)
    }

    It 'rejects a missing downstream scan despite a direct or passive provider' {
        foreach ($Pair in @(
            @{ Scope = 'Microsoft.Graph.Authentication/2.42.0/Microsoft.Graph.Authentication.dll'; Asset = 'graph/Microsoft.Graph.Authentication.dll' }
            @{ Scope = 'Az.Accounts/5.5.5/Microsoft.Azure.PowerShell.Authentication.dll'; Asset = 'az/Microsoft.Azure.PowerShell.Authentication.dll' }
        )) {
            $Record = @{ Phase = 'walk'; Path = $Pair.Scope }
            $Result = @{ Transitions = @(@{ Step = 'pre-walk'; Assets = @(@{ Asset = $Pair.Asset }) }); Rows = @() }
            { Assert-DLLPickleAbsentRequester $Record $Result } | Should -Throw '*Contradictory*'
        }
        $Record = @{ Phase = 'walk'; Path = 'ExchangeOnlineManagement/3.11.1/netCore/Microsoft.Bcl.Cryptography.dll' }
        $Result = @{ Transitions = @(@{ Step = 'pre-walk'; Assets = @() }); Rows = @() }
        Assert-DLLPickleAbsentRequester $Record $Result
        $Result.Rows = @(@{ Asset = 'exchange/Microsoft.Bcl.Cryptography.dll' })
        { Assert-DLLPickleAbsentRequester $Record $Result } | Should -Throw '*Contradictory*'
        $Result.Transitions[0].Assets = $Result.Rows
        $Result.Rows = @()
        { Assert-DLLPickleAbsentRequester $Record $Result } | Should -Throw '*Contradictory*'
    }

    It 'rejects incomplete walks even with a recomputed receipt digest' {
        $Evidence = @{ Scopes = @() }
        $Receipt = @{ Key = $Plan[8].Key; Mode = 'active'; Source = 'b'; Nonce = 'a'; Evidence = $Evidence }
        $Digest = Get-DLLPickleConsumerDigest $Receipt
        Assert-DLLPickleReceipt $Receipt $Plan[8] a b $Digest
        { Assert-DLLPickleWalk $Evidence $Plan[8] @{ TargetFramework = 'net10.0'; PowerShellVersion = '7.6.7'; Platform = 'linux'; Architecture = 'x64' } } | Should -Throw '*Missing walk*'
    }

    It 'isolates the predeclared ledger from PrepareModuleOutput cleanup' {
        $Yaml = Get-Content "$script:Tools/../.github/workflows/Upstream-Compatibility.yml" -Raw
        $Yaml | Should -Match ([regex]::Escape("Join-Path `$env:RUNNER_TEMP 'collection/scenario-evidence.json'"))
        $Yaml | Should -Match ([regex]::Escape('path: ${{ runner.temp }}/collection'))
        $Yaml | Should -Match 'WaitForExit\(\[int\]\$Remaining.TotalMilliseconds\)'
        $Yaml | Should -Match 'changed_files'
        $Yaml | Should -Match 'Unstable or truncated file set'
        $Yaml | Should -Match 'Inconsistent detection outputs'
        $Yaml | Should -Match 'Collection = \$true'
    }

    It 'rejects mode or nonce swaps, stale source, wrong type and tampering' {
        $Worker = $Plan[8]
        $Receipt = @{ Key = $Worker.Key; Mode = $Worker.Mode; Nonce = 'a'; Source = 'b'; Evidence = @{ Checked = $false } }
        $Digest = Get-DLLPickleConsumerDigest $Receipt
        { Assert-DLLPickleReceipt $Receipt $Worker a b $Digest } | Should -Not -Throw
        foreach ($Field in 'Mode','Key','Nonce','Source','Evidence') {
            $Bad = $Receipt.Clone()
            $Bad[$Field] = 'other'
            { Assert-DLLPickleReceipt $Bad $Worker a b $Digest } | Should -Throw
        }
    }
}

Describe 'Real consumer probe' -Tag Unit {
    BeforeAll {
        . "$script:Tools/DLLPickle.Collection.ps1"
        $Modules = @{ S = 'Az.Storage'; E = 'ExchangeOnlineManagement'; T = 'MicrosoftTeams'; G = 'Microsoft.Graph.Authentication'; A = 'Az.Accounts' }
        $Targets = @{ S = 'Get-AzStorageAccount'; E = 'Get-ConnectionInformation'; T = 'Get-Team'; G = 'Connect-MgGraph'; A = 'Get-AzContext' }
        $Probe = Join-Path $script:Tools 'Invoke-DLLPickleConsumerProbe.ps1'
        $Runtime = @{
            PowerShellVersion = $PSVersionTable.PSVersion.ToString()
            DotNetVersion = [Environment]::Version.ToString()
            TargetFramework = "net$([Environment]::Version.Major).0"
            Architecture = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString().ToLowerInvariant()
            Platform = if ($IsWindows) { 'windows' } elseif ($IsLinux) { 'linux' } else { 'macos' }
        }

        function Write-TestManifest {
            <# .SYNOPSIS
            Writes one private script module. Only fixed event labels cross the fixture boundary.
            #>
            param($Directory, $Name, $Body)
            $null = [IO.Directory]::CreateDirectory($Directory)
            $Body | Set-Content -LiteralPath "$Directory/$Name.psm1"
            "@{ RootModule = '$Name.psm1'; ModuleVersion = '1.2.3'; FunctionsToExport = '*'; AliasesToExport = @() }" |
                Set-Content -LiteralPath "$Directory/$Name.psd1"
            Join-Path $Directory "$Name.psd1"
        }

        function Initialize-TestFixture {
            <# .SYNOPSIS
            Emit independent import and invocation markers. Graph and Storage are lookup-only tripwires.
            #>
            param($Directory, $Id, $Fault, $Mode)
            $Action = if ($Mode -eq 'original') { 'SilentlyContinue' } else { 'Stop' }
            $Allowed = 'must call the Connect-MicrosoftTeams cmdlet before calling any other cmdlets'
            $Effect = switch ("$Id/$Fault") {
                'E/denied' { "Mark denied; Write-Error '$Allowed'" }
                'E/halt' { "Mark halt; throw 'fixture-private'" }
                'T/allowed' { "Mark allowed; Write-Error '$Allowed'" }
                'T/mixed' { "Mark allowed; Write-Error '$Allowed'; Mark unexpected; Write-Error 'fixture-private'" }
                default { '' }
            }
            $Body = @"
function Mark([string]`$Label) { [IO.File]::AppendAllText([IO.Path]::GetFullPath('../../events.txt', `$PSScriptRoot), "`$Label ") }
Mark i$Id
function $($Targets[$Id]) {
    [CmdletBinding()] param()
    if (`$PSBoundParameters['ErrorAction'] -ne '$Action') { Mark mismatch; throw 'fixture-private' }
    Mark c$Id
    $Effect
}
"@
            if ($Id -eq 'E' -and $Fault -eq 'import') { $Body += "`nthrow 'fixture-private'" }
            if ($Id -eq 'E' -and $Mode -eq 'original' -and !$Effect) {
                # A new named context distinguishes a stale import snapshot even when Default already holds both files.
                $Body = $Body.Replace('Mark cE', @"
Mark cE
    `$Context = [Runtime.Loader.AssemblyLoadContext]::new('probe-test', `$false)
    foreach (`$File in 'System.Security.Cryptography.Pkcs.dll','System.Diagnostics.DiagnosticSource.dll') {
        `$null = `$Context.LoadFromAssemblyPath((Join-Path `$PSHOME `$File))
    }
"@)
            }
            $Shadow = "function Get-ConnectionInformation { [IO.File]::AppendAllText([IO.Path]::GetFullPath('../../events.txt', `$PSScriptRoot), 'shadow ') }"
            if ($Id -eq 'S' -and $Fault -eq 'source') { $Body += "`n$Shadow" }
            if ($Id -eq 'S' -and $Fault -eq 'root') {
                $null = Write-TestManifest -Directory "$Directory/../decoy" -Name $Modules.E -Body $Shadow
                $Body += "`nImport-Module `"`$PSScriptRoot/../decoy/ExchangeOnlineManagement.psd1`" -Global -Force"
            }
            Write-TestManifest -Directory $Directory -Name $Modules[$Id] -Body "$Body`nExport-ModuleMember -Function Get-*, Connect-*"
        }

        function Get-TestWorkRoot {
            <# .SYNOPSIS
            Use a single spelling of the owned macOS directory without assuming that /var is an alias.
            #>
            param([string]$Original)
            if (!$IsMacOS -or !$Original.StartsWith('/var/', [StringComparison]::Ordinal)) { return $Original }
            try {
                $Target = [IO.Directory]::ResolveLinkTarget('/var', $true)
                if ($Target.FullName -cne '/private/var') { throw }
                $Candidate = "/private$Original"
                $Proof = [guid]::NewGuid().ToString('N')
                [IO.File]::WriteAllText("$Original/$Proof", $Proof)
                if ([IO.DirectoryInfo]::new($Candidate).LinkTarget -or
                    [IO.FileInfo]::new("$Candidate/$Proof").LinkTarget -or
                    [IO.File]::ReadAllText("$Candidate/$Proof") -cne $Proof) { throw }
                $Candidate
            } catch { throw 'Unverified fixture root.' }
        }

        function Get-TestTraceFailure {
            <# .SYNOPSIS
            Report only a bounded hint when a parsed receipt precedes the first fixture marker.
            #>
            param($Data, $Nonce)
            if ($Data.Id -isnot [string] -or $Data.Id -cne $Nonce -or
                $Data.Failures -isnot [array] -or $Data.Failures.Count -ne 1 -or
                $Data.Failures[0] -isnot [string] -or $Data.Failures[0] -cnotmatch '\ALine ([0-9]+) RuntimeException 0x[0-9A-F]{8}\z' -or
                $Data.Phases -isnot [array]) { return 'unknown' }
            $Line = $Matches[1]
            foreach ($Field in 'Commands','Transitions','Rows','Scopes','Snapshots') {
                if ($Data[$Field] -isnot [array] -or $Data[$Field].Count) { return 'unknown' }
            }
            $Guards = @{
                executable = 'Wrong executable.'
                profile = 'Unexpected stock host.'
                home = 'The host did not isolate its application data.'
                identity = 'Child started with identity assemblies loaded.'
            }
            foreach ($Key in $Guards.Keys) {
                $Hit = @(Select-String -LiteralPath $Probe -SimpleMatch "throw '$($Guards[$Key])'")
                if ($Hit.Count -ne 1 -or [string]$Hit[0].LineNumber -cne $Line) { continue }
                if ($Key -eq 'executable' -and !$Data.Phases.Count) { return 'executable' }
                if ($Key -ne 'executable' -and $Data.Phases.Count -eq 1 -and
                    $Data.Phases[0] -is [string] -and $Data.Phases[0] -ceq 'host') { return $Key }
            }
            'unknown'
        }

        function Invoke-TestProbe {
            <# .SYNOPSIS
            Exercise the actual probe, transport and diagnostic reader in a fresh child for each case.
            #>
            param($Mode, $Steps, $Fault, $Events)
            $Original = [IO.Directory]::CreateTempSubdirectory().FullName
            try {
                $Work = Get-TestWorkRoot $Original
                $Cache = Join-Path $Work 'modules'
                $Manifests = @{}
                $Live = @{}
                $Names = foreach ($Char in $Steps.ToCharArray()) {
                    $Id = [string]$Char
                    $Name = $Modules[$Id]
                    $Root = if ($Fault -eq 'source') { "$Cache/shared" } else { "$Cache/$Id" }
                    $Manifests[$Name] = Initialize-TestFixture -Directory $Root -Id $Id -Fault $Fault -Mode $Mode
                    $Live["$Name/1.2.3"] = $true
                    $Name
                }
                $Nonce = [guid]::NewGuid().ToString('N')
                $Source = (Get-FileHash $Probe).Hash
                $Case = @{
                    Key = "test/$Nonce"; Mode = $Mode; Id = $Nonce; Preload = $false
                    Order = if ($Mode -eq 'original') { $Names } else { $Steps }
                    Exchange = '1.2.3'; Graph = '1.2.3'
                }
                $Request = $Case + @{
                    Profile = $Runtime; Executable = [Environment]::ProcessPath; ModuleCache = $Cache
                    Nonce = $Nonce; Source = $Source; Manifest = "$Work/bundle/DLLPickle.psd1"; Manifests = $Manifests
                    ExchangeRoot = "$Cache/E"; GraphRoot = "$Cache/G"; AzRoot = "$Cache/A"; TeamsRoot = "$Cache/T"
                }
                $Receipt = Invoke-DLLPickleConsumerChild -Request $Request -Work $Work -Executable $Request.Executable
                Assert-DLLPickleTransportTime $Request.TransportMilliseconds
                $Digest = Get-DLLPickleConsumerDigest $Receipt
                Assert-DLLPickleReceipt $Receipt $Case $Nonce $Source $Digest
                $Data = $Receipt.Evidence
                if (($Receipt | ConvertTo-Json -Depth 20 -Compress) -match 'fixture-private') { throw 'Private fixture text in receipt.' }
                if (![IO.File]::Exists("$Work/events.txt")) {
                    $Category = Get-TestTraceFailure $Data $Nonce
                    throw "Missing fixture trace ($Category)."
                }
                try { $Trace = [IO.File]::ReadAllText("$Work/events.txt").TrimEnd() }
                catch { throw 'Unreadable fixture trace.' }
                if ($Trace -cne $Events) { throw 'Unexpected fixture trace.' }
                $Data.Id | Should -BeExactly $Nonce
                $Data.PowerShell | Should -BeExactly $Runtime.PowerShellVersion
                $Data.Clr | Should -BeExactly $Runtime.DotNetVersion
                $Data.Platform | Should -BeExactly $Runtime.Platform
                $Data.Architecture | Should -BeExactly $Runtime.Architecture
                foreach ($Field in 'Rows','Scopes','Failures','Commands','Phases','Snapshots','Transitions') {
                    if ($Data[$Field] -isnot [array]) { throw "Missing or malformed $Field array." }
                }
                $Data.Rows.Count | Should -Be 0
                $Data.Scopes.Count | Should -Be 0
                $Inputs = @{ Runtime = $Runtime; Live = $Live }
                $Status = Get-DLLPickleDiagnosticStatus $Data $Case $Inputs
                if (!$Fault -or $Fault -eq 'allowed') {
                    $Status | Should -BeExactly 'observed'
                    $Data.Failures.Count | Should -Be 0
                    if ($Steps -eq 'SE') {
                        { Assert-DLLPickleReceipt $Receipt $Case 'stale' $Source $Digest } | Should -Throw '*Stale*'
                        $Copy = $Receipt | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable
                        $Copy.Evidence.Commands[0].InRoot = $false
                        { Assert-DLLPickleReceipt $Copy $Case $Nonce $Source $Digest } | Should -Throw '*Stale*'
                        { Get-DLLPickleDiagnosticStatus $Copy.Evidence $Case $Inputs } | Should -Throw '*Unverified probe*'
                        $Copy.Evidence.Commands[0].InRoot = $true
                        $Copy.Evidence.Transitions[-1].Assets = $Copy.Evidence.Transitions[1].Assets
                        { Assert-TestFinal $Copy.Evidence } | Should -Throw '*stale final*'
                        $Copy.Evidence.Transitions = $Copy.Evidence.Transitions[0..3]
                        { Get-DLLPickleDiagnosticStatus $Copy.Evidence $Case $Inputs } | Should -Throw '*Incomplete phase*'
                    }
                } else {
                    $Status | Should -BeExactly 'incomplete'
                    $Data.Failures.Count | Should -Be 1
                    $Data.Failures[0] | Should -Match '^Line [0-9]+ RuntimeException 0x[0-9A-F]{8}$'
                    $Anchor = switch ($Fault) {
                        'context' { 'throw "Missing or ambiguous $ContextName.' }
                        'requester' { 'throw "Missing or substituted requester' }
                        { $_ -in 'source','root' } { "throw 'Shadowed command.'" }
                    }
                    if ($Anchor) {
                        $Hit = @(Select-String -LiteralPath $Probe -SimpleMatch $Anchor)
                        $Hit.Count | Should -Be 1
                        $Data.Failures[0] | Should -BeLike "Line $($Hit[0].LineNumber) *"
                    }
                }
                $Data
            } finally {
                Remove-Item -LiteralPath $Original -Recurse -Force
            }
        }

        function Assert-TestSequence {
            <# .SYNOPSIS
            Check every entry even when the diagnostic reader short-circuits on an incomplete receipt.
            #>
            param($Actual, [string[]]$Expected, [switch]$Snapshot)
            if ($Actual -isnot [array] -or $Actual.Count -ne $Expected.Count) { throw 'Wrong sequence length.' }
            for ($Index = 0; $Index -lt $Expected.Count; $Index++) {
                $Value = $Actual[$Index]
                if ($Snapshot) {
                    if ($Value.Assets -isnot [array]) { throw 'Missing snapshot assets.' }
                    $Value = $Value.Step
                }
                if ($Value -isnot [string] -or $Value -cne $Expected[$Index]) { throw "Unexpected entry at $Index." }
            }
        }

        function Assert-TestFinal {
            <# .SYNOPSIS
            Distinguish actual post-command content from relabeled earlier snapshots.
            #>
            param($Data)
            $Final = @($Data.Transitions[-1].Assets | Where-Object Context -CEQ 'probe-test')
            if ($Final.Count -ne 1) { throw 'Missing or stale final assets.' }
            $Before = @($Data.Snapshots[0]) + @($Data.Transitions | Where-Object Step -Like 'import/*')
            @($Before.Assets | Where-Object Context -CEQ 'probe-test').Count | Should -Be 0
            $Command = $Data.Transitions | Where-Object Step -CEQ 'command/Get-ConnectionInformation'
            $Seen = @($Command.Assets | Where-Object Context -CEQ 'probe-test')
            $Seen.Count | Should -Be 1
            $Pkcs = Join-Path $PSHOME 'System.Security.Cryptography.Pkcs.dll'
            foreach ($Asset in $Final[0], $Seen[0]) {
                $Asset.Identity | Should -BeExactly ([Reflection.AssemblyName]::GetAssemblyName($Pkcs).FullName)
                $Asset.Asset | Should -BeExactly 'runtime/System.Security.Cryptography.Pkcs.dll'
                $Asset.Hash | Should -BeExactly (Get-FileHash $Pkcs).Hash
            }
            $File = Join-Path $PSHOME 'System.Diagnostics.DiagnosticSource.dll'
            ($Data.Tracked -is [array]) | Should -BeTrue
            $Tracked = @($Data.Tracked | Where-Object Alc -CEQ 'probe-test')
            $Tracked.Count | Should -Be 1
            $Tracked[0].FullName | Should -BeExactly ([Reflection.AssemblyName]::GetAssemblyName($File).FullName)
            $Tracked[0].Sha256 | Should -BeExactly (Get-FileHash $File).Hash.ToLowerInvariant()
            $Tracked[0].Platform | Should -BeExactly $Runtime.Platform
            $Tracked[0].Architecture | Should -BeExactly $Runtime.Architecture
        }

        function Assert-TestCommand {
            <# .SYNOPSIS
            Check each command up to the exact boundary at which it was rejected.
            #>
            param($Item, $Id, $Fault, [switch]$Activated)
            $Item.Module | Should -BeExactly $Modules[$Id]
            $Item.Target | Should -BeExactly $Targets[$Id]
            $Item.Activated | Should -BeOfType [bool]
            $Item.Activated | Should -Be $Activated.IsPresent
            $Item.Version | Should -BeExactly '1.2.3'
            $Source = if ($Fault -eq 'source') { $Modules.S } else { $Modules[$Id] }
            $Item.Source | Should -BeExactly $Source
            $Item.InRoot | Should -BeOfType [bool]
            $Item.InRoot | Should -Be ($Fault -ne 'root')
            if ($Fault -in 'root','source') {
                $Item.State | Should -BeExactly 'lookup'
                $Item.Contains('Errors') | Should -BeFalse
                return
            }
            $TeamsError = $Id -eq 'T' -and $Fault -in 'allowed','mixed'
            $Rejected = $Fault -in 'denied','halt' -or ($Id -eq 'T' -and $Fault -eq 'mixed')
            ($Item.Errors -is [array]) | Should -BeTrue
            if ($TeamsError -or $Rejected) {
                $Item.Errors.Count | Should -BeGreaterThan 0
                foreach ($Entry in $Item.Errors) { $Entry | Should -Match '^\w+:0x[0-9A-F]{8}$' }
            } else {
                $Item.Errors.Count | Should -Be 0
            }
            if ($Rejected) {
                $Item.State | Should -BeExactly 'execute'
                $Item.Contains('ErrorDisposition') | Should -BeFalse
            } else {
                $Item.State | Should -BeExactly 'complete'
                $Disposition = if ($TeamsError) { 'teams-not-connected' } else { 'none' }
                $Item.ErrorDisposition | Should -BeExactly $Disposition
            }
        }
    }

    # S = Storage, E = Exchange, T = Teams, G = Graph, A = Accounts. Expectations are independent of the worker plan.
    It '<CaseName>' -ForEach @(
        @{ CaseName = '#174 Storage then Exchange'; Order = 'SE'; Events = 'iS iE cE' }
        @{ CaseName = '#174 Exchange then Storage'; Order = 'ES'; Events = 'iE iS cE' }
        @{ CaseName = '#174 rejects suppressed Exchange error'; Order = 'ES'; Events = 'iE iS cE denied'; Fault = 'denied' }
        @{ CaseName = '#174 stops on import error'; Order = 'SE'; Events = 'iS iE'; Fault = 'import' }
        @{ CaseName = '#174 rejects wrong source in same root'; Order = 'ES'; Events = 'iE iS'; Fault = 'source' }
        @{ CaseName = '#174 rejects same source outside root'; Order = 'ES'; Events = 'iE iS'; Fault = 'root' }
        @{ CaseName = 'original clean profile'; Order = 'ETGA'; Events = 'iE iT iG iA cE cT cA' }
        @{ CaseName = 'original permits disconnected Teams'; Order = 'ETGA'; Events = 'iE iT iG iA cE cT allowed cA'; Fault = 'allowed' }
        @{ CaseName = 'original rejects mixed Teams errors'; Order = 'ETGA'; Events = 'iE iT iG iA cE cT allowed unexpected'; Fault = 'mixed' }
    ) {
        $Fault = $_.Fault
        $Result = Invoke-TestProbe -Mode original -Steps $Order -Fault $Fault -Events $Events
        $Imports = @($Order.ToCharArray() | ForEach-Object { "import/$($Modules[[string]$_])" })
        $Phases = @('host') + $Imports
        if (!$Fault -or $Fault -eq 'allowed') { $Phases += 'complete' }
        Assert-TestSequence -Actual $Result.Phases -Expected $Phases
        Assert-TestSequence -Actual $Result.Snapshots -Expected 'start' -Snapshot
        $Steps = @($Imports)
        if ($Fault -eq 'import') {
            $Steps = @($Imports[0])
            $Result.Commands.Count | Should -Be 0
        } else {
            $Calls = switch ([string]$Fault) {
                'mixed' { 'ET' }
                { $_ -in 'denied','source','root' } { 'E' }
                default { $Order }
            }
            $Result.Commands.Count | Should -Be $Calls.Length
            foreach ($Index in 0..($Calls.Length - 1)) {
                $Id = [string]$Calls[$Index]
                $Command = $Result.Commands[$Index]
                Assert-TestCommand -Item $Command -Id $Id -Fault $Fault
                if ($Command.State -eq 'complete') { $Steps += "command/$($Targets[$Id])" }
            }
        }
        if (!$Fault -or $Fault -eq 'allowed') {
            $Steps += 'final'
            Assert-TestFinal $Result
        }
        Assert-TestSequence -Actual $Result.Transitions -Expected $Steps -Snapshot
    }

    It '<CaseName>' -ForEach @(
        @{ CaseName = 'active GE stops at private context'; Mode = 'active'; Order = 'GE'; Events = 'iG'; First = 'G'; Fault = 'context' }
        @{ CaseName = 'active EG stops at requester'; Mode = 'active'; Order = 'EG'; Events = 'iE cE'; First = 'E'; Fault = 'requester' }
        @{ CaseName = 'deferred GE probes Exchange first'; Mode = 'deferred'; Order = 'GE'; Events = 'iG iE cE'; First = 'E'; Fault = 'requester' }
        @{ CaseName = 'deferred GE rejects terminating error'; Mode = 'deferred'; Order = 'GE'; Events = 'iG iE cE halt'; First = 'E'; Fault = 'halt' }
    ) {
        $Result = Invoke-TestProbe -Mode $Mode -Steps $Order -Fault $Fault -Events $Events
        $Imports = @("import/$First")
        $Snapshots = @('start')
        if ($Mode -eq 'deferred') {
            $Imports = @('import/G','import/E')
            $Snapshots += 'G','E'
        }
        Assert-TestSequence -Actual $Result.Phases -Expected (@('host') + $Imports + "probe/$First")
        Assert-TestSequence -Actual $Result.Snapshots -Expected $Snapshots -Snapshot
        $Result.Commands.Count | Should -Be 1
        Assert-TestCommand -Item $Result.Commands[0] -Id $First -Fault $Fault -Activated
        if ($Fault -ne 'halt') { $Imports += "command/$($Targets[$First])" }
        Assert-TestSequence -Actual $Result.Transitions -Expected $Imports -Snapshot
        if ($Mode -eq 'deferred' -and $Fault -eq 'requester') {
            $Collapsed = @(@{ Step = 'start G E'; Assets = @() })
            { Assert-TestSequence -Actual $Collapsed -Expected $Snapshots -Snapshot } | Should -Throw '*sequence length*'
        }
    }
}
