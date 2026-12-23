BeforeAll {
    Set-Location -Path $PSScriptRoot
    $ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:DiscoveryPath = Join-Path $ProjectRoot 'tools\Get-DLLPicklePowerShellSupportUpdate.ps1'
    $script:MatrixUpdatePath = Join-Path $ProjectRoot 'tools\Update-DLLPicklePowerShellTestMatrix.ps1'

    function Get-SupportUpdateFixture {
        param(
            [string]$Root,
            [string[]]$ReleaseVersions,
            [string]$NewLineStartDate = '1/20/2027 8:00:00 AM'
        )

        $MatrixPath = Join-Path $Root 'matrix.json'
        $ReleasePath = Join-Path $Root 'releases.json'
        $LifecyclePath = Join-Path $Root 'lifecycle.html'
        @{
            schemaVersion = 1
            lifecycleSourceUrl = 'https://learn.microsoft.com/en-us/lifecycle/products/powershell'
            evidenceFreshnessDays = 30
            retirementWarningDays = 90
            profiles = @(
                @{ powerShellVersion = '7.4.18'; powerShellMajor = 7; powerShellMinor = 4; dotnetMajor = 8; dotnetRuntimeVersion = '8.0.29'; targetFramework = 'net8.0'; lifecycleEndDate = '2026-11-10' }
                @{ powerShellVersion = '7.5.9'; powerShellMajor = 7; powerShellMinor = 5; dotnetMajor = 9; dotnetRuntimeVersion = '9.0.18'; targetFramework = 'net9.0'; lifecycleEndDate = '2026-11-10' }
                @{ powerShellVersion = '7.6.4'; powerShellMajor = 7; powerShellMinor = 6; dotnetMajor = 10; dotnetRuntimeVersion = '10.0.10'; targetFramework = 'net10.0'; lifecycleEndDate = '2028-11-14' }
            )
            lanes = @(
                @{ platform = 'windows'; architecture = 'x64' }
                @{ platform = 'linux'; architecture = 'x64' }
                @{ platform = 'macos'; architecture = 'x64' }
            )
            archiveAssets = @(
                foreach ($Version in @('7.4.18', '7.5.9', '7.6.4')) {
                    foreach ($Asset in @(
                            @{ platform = 'windows'; file = "PowerShell-$Version-win-x64.zip" }
                            @{ platform = 'linux'; file = "powershell-$Version-linux-x64.tar.gz" }
                            @{ platform = 'macos'; file = "powershell-$Version-osx-x64.tar.gz" }
                        )) {
                        @{ powerShellVersion = $Version; platform = $Asset.platform; architecture = 'x64'; fileName = $Asset.file; sha256 = ('b' * 64); downloadUrl = "https://github.com/PowerShell/PowerShell/releases/download/v$Version/$($Asset.file)" }
                    }
                }
            )
        } | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $MatrixPath -Encoding UTF8

        @(
            foreach ($Version in @(($ReleaseVersions + @('7.4.18', '7.5.9', '7.6.4')) | Sort-Object -Unique)) {
                $Assets = foreach ($FileName in @("PowerShell-$Version-win-x64.zip", "powershell-$Version-linux-x64.tar.gz", "powershell-$Version-osx-x64.tar.gz")) {
                    @{ name = $FileName; browser_download_url = "https://github.com/PowerShell/PowerShell/releases/download/v$Version/$FileName"; digest = 'sha256:' + $(if ($Version -in '7.4.18','7.5.9','7.6.4') { 'b' * 64 } else { 'a' * 64 }) }
                }
                @{ tag_name = "v$Version"; draft = $false; prerelease = $false; published_at = '2026-08-01T00:00:00Z'; html_url = "https://example.invalid/v$Version"; assets = @($Assets) }
            }
        ) | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $ReleasePath -Encoding UTF8

        $LifecycleRows = @(
            '<tr><td>PowerShell 7.4 (LTS)</td><td><local-time datetime="11/16/2023 8:00:00 AM"></local-time></td><td><local-time datetime="11/11/2026 6:59:59 AM"></local-time></td></tr>'
            '<tr><td>PowerShell 7.5</td><td><local-time datetime="1/23/2025 8:00:00 AM"></local-time></td><td><local-time datetime="11/11/2026 6:59:59 AM"></local-time></td></tr>'
            '<tr><td>PowerShell 7.6 (LTS)</td><td><local-time datetime="3/18/2026 8:00:00 AM"></local-time></td><td><local-time datetime="11/15/2028 6:59:59 AM"></local-time></td></tr>'
            if (@($ReleaseVersions | Where-Object { ([version]$_).Major -eq 7 -and ([version]$_).Minor -eq 7 }).Count -gt 0) {
                "<tr><td>PowerShell 7.7</td><td><local-time datetime=`"$NewLineStartDate`"></local-time></td><td><local-time datetime=`"5/12/2028 6:59:59 AM`"></local-time></td></tr>"
            }
            if (@($ReleaseVersions | Where-Object { ([version]$_).Major -ge 8 }).Count -gt 0) {
                '<tr><td>PowerShell 8.0 (LTS)</td><td><local-time datetime="7/20/2026 8:00:00 AM"></local-time></td><td><local-time datetime="11/14/2029 6:59:59 AM"></local-time></td></tr>'
            }
        )
        "<table>$($LifecycleRows -join '')</table>" | Set-Content -LiteralPath $LifecyclePath -Encoding UTF8

        [PSCustomObject]@{ MatrixPath = $MatrixPath; ReleasePath = $ReleasePath; LifecyclePath = $LifecyclePath }
    }

    function Add-ReviewedRetirementPolicyFixture {
        param([string]$MatrixPath)

        $Matrix = Get-Content -LiteralPath $MatrixPath -Raw | ConvertFrom-Json
        $Profile74 = @($Matrix.profiles | Where-Object powerShellMinor -EQ 4)[0]
        $Profile74 | Add-Member -NotePropertyName supportPolicy -NotePropertyValue ([PSCustomObject]@{
                retirementAction = 'retain-for-hosted-service-compatibility'
                decisionDate = '2026-10-17'
                evidenceVerifiedUtc = '2026-10-17T12:00:00Z'
                evidenceFreshnessDays = 90
                reviewTrigger = 'Revalidate the hosted-service constraint.'
                hostedServices = @(
                    [PSCustomObject]@{
                        name = 'Azure Functions Linux Consumption'
                        documentationUrl = 'https://learn.microsoft.com/en-us/azure/azure-functions/functions-versions'
                        finding = 'PowerShell 7.4 remains the last supported version on this plan.'
                    }
                )
            }) -Force
        $Profile75 = @($Matrix.profiles | Where-Object powerShellMinor -EQ 5)[0]
        $Profile75 | Add-Member -NotePropertyName supportPolicy -NotePropertyValue ([PSCustomObject]@{
                retirementAction = 'retire-at-lifecycle-end'
                decisionDate = '2026-10-17'
                reviewTrigger = 'Remove after upstream lifecycle end.'
            }) -Force
        $Matrix | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $MatrixPath -Encoding UTF8
    }
}

Describe 'PowerShell support update discovery' -Tag 'Unit' {
    It 'passes release-current validation when exact pins are newest' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.9', '7.6.4')
        $Report = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'current.json') -AsOfUtc '2026-08-08T00:00:00Z' -RequireCurrent

        @($Report.PatchUpdates) | Should -HaveCount 0
        @($Report.NewLines) | Should -HaveCount 0
        $Report.ProposalPublishingStatus | Should -Be 'pending-workflow-publication'
        $Report.PatchProposalFingerprint | Should -Match '^[a-f0-9]{64}$'
        $Report.SupportContractFingerprint | Should -Match '^[a-f0-9]{64}$'
    }

    It 'produces a checksum-complete matrix-only patch proposal' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.10', '7.6.4')
        $Report = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'patch.json') -AsOfUtc '2026-08-08T00:00:00Z'

        @($Report.PatchUpdates) | Should -HaveCount 1
        $Report.PatchUpdates[0].CandidateVersion | Should -Be '7.5.10'
        @($Report.PatchUpdates[0].Archives) | Should -HaveCount 3
        $Report.PatchUpdates[0].ChecksumsComplete | Should -BeTrue
        $Report.MatrixOnlyUpdateAvailable | Should -BeTrue
        $Report.PatchProposalMarker | Should -Be "<!-- dllpickle-finding-fingerprint:$($Report.PatchProposalFingerprint) -->"
    }

    It 'finalizes a patch-only matrix proposal only after every lane reports one consistent runtime' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.10', '7.6.4')
        $ReportPath = Join-Path $TestDrive 'patch-report.json'
        $null = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath $ReportPath -AsOfUtc '2026-08-08T00:00:00Z'
        # Simulate the trusted workflow's live source mode for offline consumer tests.
        $Live = Get-Content $ReportPath -Raw | ConvertFrom-Json
        $Live.Observations.SourceMode = 'Live'
        $Live | ConvertTo-Json -Depth 30 | Set-Content $ReportPath
        $CandidatePath = Join-Path $TestDrive 'candidate-matrix.json'
        foreach ($Case in 'cross-line','downgrade','wrong digest','source matrix','spoofed approval','unresolved review') {
            $Altered = $Live | ConvertTo-Json -Depth 30 | ConvertFrom-Json
            switch ($Case) {
                'cross-line' { $Altered.PatchUpdates[0].CandidateVersion = '7.6.10' }
                'downgrade' { $Altered.PatchUpdates[0].CandidateVersion = '7.5.8' }
                'wrong digest' { $Altered.PatchUpdates[0].Archives[0].Sha256 = 'c' * 64 }
                'source matrix' { $Altered.MatrixSha256 = 'd' * 64 }
                'spoofed approval' { $Altered.Observations.Issues = @('NoLifecycleRows') }
                'unresolved review' { $Altered.SupportContractReviewRequired = $true }
            }
            $Altered | ConvertTo-Json -Depth 30 | Set-Content $ReportPath
            { & $script:MatrixUpdatePath -TestMatrixPath $Fixture.MatrixPath -UpdateReportPath $ReportPath -OutputPath $CandidatePath -PrepareCandidate -VerifiedAtUtc '2026-08-08T01:00:00Z' } | Should -Throw '*source matrix*'
            $CandidatePath | Should -Not -Exist
        }
        $Live | ConvertTo-Json -Depth 30 | Set-Content $ReportPath
        $Preparation = & $script:MatrixUpdatePath -TestMatrixPath $Fixture.MatrixPath -UpdateReportPath $ReportPath -OutputPath $CandidatePath -PrepareCandidate -VerifiedAtUtc '2026-08-08T01:00:00Z'
        $Preparation.Mode | Should -Be 'CandidatePreparation'
        $PreparedMatrix = Get-Content -LiteralPath $CandidatePath -Raw | ConvertFrom-Json
        $PreparedMatrix.candidateValidationPending | Should -BeTrue
        @($PreparedMatrix.profiles | Where-Object powerShellVersion -EQ '7.5.10')[0].dotnetRuntimeVersion | Should -BeNullOrEmpty
        $Preparation.UpdatedLines[0].DotNetRuntimeVersion | Should -Be 'pending-runtime-identity'

        $IdentityDirectory = Join-Path $TestDrive 'identities'
        $null = New-Item -Path $IdentityDirectory -ItemType Directory
        $CandidateText = [IO.File]::ReadAllText($CandidatePath)
        $CandidateText.Contains([char]13) | Should -BeFalse
        $CandidateText.EndsWith([string][char]10) | Should -BeTrue
        [IO.File]::ReadAllBytes($CandidatePath)[0] | Should -Be 123
        $CandidateHash = (Get-FileHash $CandidatePath).Hash
        foreach ($Archive in $PreparedMatrix.archiveAssets) {
            $RuntimeProfile = $PreparedMatrix.profiles | Where-Object powerShellVersion -EQ $Archive.powerShellVersion
            @{
                PowerShellVersion = $RuntimeProfile.powerShellVersion
                DotNetVersion = $RuntimeProfile.dotnetRuntimeVersion ?? '9.0.19'
                DotNetMajor = $RuntimeProfile.dotnetMajor
                Platform = $Archive.platform
                Architecture = 'x64'
                TargetFramework = $RuntimeProfile.targetFramework
                Provider = 'DirectArchive'
                CandidateSha256 = $CandidateHash
                ArchiveSha256 = $Archive.sha256
            } | ConvertTo-Json | Set-Content (Join-Path $IdentityDirectory "$($Archive.fileName).json")
        }
        $FinalPath = Join-Path $TestDrive 'final-matrix.json'
        $Finalize = @{
            TestMatrixPath = $Fixture.MatrixPath
            UpdateReportPath = $ReportPath
            OutputPath = $FinalPath
            RuntimeIdentityPath = $IdentityDirectory
            VerifiedAtUtc = '2026-08-08T12:34:56Z'
        }
        $ChangedOnly = $Finalize.Clone()
        $ChangedOnly.RuntimeIdentityPath = @(Get-ChildItem $IdentityDirectory -Filter '*7.5.10*json' | Select-Object -ExpandProperty FullName)
        $ChangedOnly.RuntimeIdentityPath | Should -HaveCount 3
        { & $script:MatrixUpdatePath @ChangedOnly } | Should -Throw '*every profile and lane*'
        $FinalPath | Should -Not -Exist
        $Malformed = Join-Path $IdentityDirectory 'malformed.json'
        @{ PowerShellVersion = '7.5.10'; Platform = 'windows' } | ConvertTo-Json | Set-Content $Malformed
        { & $script:MatrixUpdatePath @Finalize } | Should -Throw '*malformed.json*DotNetVersion*Architecture*'
        Remove-Item -LiteralPath $Malformed
        $CellPath = (Get-ChildItem $IdentityDirectory -Filter '*7.4.18*json')[0].FullName
        $Cell = Get-Content $CellPath -Raw | ConvertFrom-Json
        foreach ($Field in 'CandidateSha256','ArchiveSha256') {
            $Bad = $Cell.PSObject.Copy()
            $Bad.$Field = if ($Cell.$Field -eq ('0' * 64)) { '1' * 64 } else { '0' * 64 }
            $Bad | ConvertTo-Json | Set-Content $CellPath
            { & $script:MatrixUpdatePath @Finalize } | Should -Throw '*mismatched runtime identity*'
        }
        foreach ($Field in 'CandidateSha256','ArchiveSha256','Provider','DotNetVersion','TargetFramework','Platform') {
            $Bad = $Cell.PSObject.Copy()
            $Bad.$Field = 'invalid'
            $Bad | ConvertTo-Json | Set-Content $CellPath
            { & $script:MatrixUpdatePath @Finalize } | Should -Throw '*runtime identity*'
        }
        foreach ($Field in 'CandidateSha256','ArchiveSha256','Provider','Platform','DotNetMajor','Architecture','PowerShellVersion','TargetFramework') {
            $Bad = $Cell.PSObject.Copy()
            $Bad.$Field = $true
            $Bad | ConvertTo-Json | Set-Content $CellPath
            { & $script:MatrixUpdatePath @Finalize } | Should -Throw '*runtime identity*'
        }
        ConvertTo-Json -InputObject @($Cell) | Set-Content $CellPath
        { & $script:MatrixUpdatePath @Finalize } | Should -Throw
        Remove-Item -LiteralPath $CellPath
        { & $script:MatrixUpdatePath @Finalize } | Should -Throw '*every profile and lane*'
        $FinalPath | Should -Not -Exist
        $Cell | ConvertTo-Json | Set-Content $CellPath
        $Final = & $script:MatrixUpdatePath @Finalize
        $Final.Mode | Should -Be 'VerifiedProposal'
        $Updated = Get-Content -LiteralPath $FinalPath -Raw | ConvertFrom-Json
        @($Updated.profiles | Where-Object powerShellVersion -EQ '7.5.10') | Should -HaveCount 1
        @($Updated.profiles | Where-Object powerShellVersion -EQ '7.5.10')[0].dotnetRuntimeVersion | Should -Be '9.0.19'
        @($Updated.archiveAssets | Where-Object powerShellVersion -EQ '7.5.10') | Should -HaveCount 3
        ([datetime]$Updated.lastVerifiedUtc).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') | Should -Be '2026-08-08T12:34:56Z'
        $Updated.PSObject.Properties.Name | Should -Not -Contain 'candidateValidationPending'
    }

    It 'routes a new GA minor line to support-contract review and fails release-current validation' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.9', '7.6.4', '7.7.0') -NewLineStartDate '7/20/2026 8:00:00 AM'
        $Parameters = @{
            TestMatrixPath = $Fixture.MatrixPath
            ReleaseDataPath = $Fixture.ReleasePath
            LifecycleDataPath = $Fixture.LifecyclePath
            OutputPath = Join-Path $TestDrive 'new-line.json'
            AsOfUtc = '2026-08-08T00:00:00Z'
            RequireCurrent = $true
        }

        { & $script:DiscoveryPath @Parameters } | Should -Throw '*new GA PowerShell lines: 7.7*'
        $Report = Get-Content -LiteralPath $Parameters.OutputPath -Raw | ConvertFrom-Json
        $Report.SupportContractReviewRequired | Should -BeTrue
        $Report.NewLines[0].RequiredDecision | Should -Match 'CLR/TFM'
        $Report.SupportContractMarker | Should -Be "<!-- dllpickle-finding-fingerprint:$($Report.SupportContractFingerprint) -->"
    }

    It 'routes a hypothetical next-major GA line to support-contract review' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.9', '7.6.4', '8.0.0')
        $Parameters = @{
            TestMatrixPath = $Fixture.MatrixPath
            ReleaseDataPath = $Fixture.ReleasePath
            LifecycleDataPath = $Fixture.LifecyclePath
            OutputPath = Join-Path $TestDrive 'next-major-line.json'
            AsOfUtc = '2026-08-08T00:00:00Z'
            RequireCurrent = $true
        }

        { & $script:DiscoveryPath @Parameters } | Should -Throw '*new GA PowerShell lines: 8.0*'
        $Report = Get-Content -LiteralPath $Parameters.OutputPath -Raw | ConvertFrom-Json
        @($Report.NewLines).ReleaseLine | Should -Be @('8.0')
        $Report.SupportContractReviewRequired | Should -BeTrue
    }

    It 'authenticates GitHub discovery and retries transient release and lifecycle failures' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.9', '7.6.4')
        $StateKey = 'DLLPickle.PowerShellSupportUpdate.HttpTestState'
        $State = [pscustomobject]@{
            ReleaseAttempts = 0
            LifecycleAttempts = 0
            Authorization = $null
            ReleaseData = @(Get-Content -LiteralPath $Fixture.ReleasePath -Raw | ConvertFrom-Json)
            LifecycleContent = Get-Content -LiteralPath $Fixture.LifecyclePath -Raw
        }
        [System.AppDomain]::CurrentDomain.SetData($StateKey, $State)
        Mock Invoke-WebRequest {
            $Current = [System.AppDomain]::CurrentDomain.GetData('DLLPickle.PowerShellSupportUpdate.HttpTestState')
            $Current.ReleaseAttempts++
            $Current.Authorization = [string]$Headers.Authorization
            if ($Current.ReleaseAttempts -eq 1) {
                throw 'transient GitHub failure'
            }
            [pscustomobject]@{ Content = ConvertTo-Json -InputObject $Current.ReleaseData -Depth 10; Headers = @{} }
        } -ParameterFilter { $Uri -like 'https://api.github.com/*' }
        Mock Invoke-WebRequest {
            $Current = [System.AppDomain]::CurrentDomain.GetData('DLLPickle.PowerShellSupportUpdate.HttpTestState')
            $Current.LifecycleAttempts++
            if ($Current.LifecycleAttempts -eq 1) {
                throw 'transient lifecycle failure'
            }
            [pscustomobject]@{ Content = $Current.LifecycleContent }
        }
        Mock Start-Sleep {}

        $OriginalToken = $env:GH_TOKEN
        try {
            $env:GH_TOKEN = 'test-token'
            $Report = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -OutputPath (Join-Path $TestDrive 'retried-live.json') -AsOfUtc '2026-08-08T00:00:00Z'
        } finally {
            $env:GH_TOKEN = $OriginalToken
            $CapturedState = [System.AppDomain]::CurrentDomain.GetData($StateKey)
            [System.AppDomain]::CurrentDomain.SetData($StateKey, $null)
        }

        $CapturedState.ReleaseAttempts | Should -Be 2
        $CapturedState.LifecycleAttempts | Should -Be 2
        $CapturedState.Authorization | Should -BeExactly 'Bearer test-token'
        @($Report.PatchUpdates) | Should -HaveCount 0
        Should -Invoke Start-Sleep -Times 2 -Exactly
    }

    It 'does not treat a published preview with a future lifecycle start as a supported GA line' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.9', '7.6.4', '7.7.0')
        $Releases = Get-Content $Fixture.ReleasePath -Raw | ConvertFrom-Json
        ($Releases | Where-Object tag_name -EQ 'v7.7.0').prerelease = $true
        $Releases | ConvertTo-Json -Depth 10 | Set-Content $Fixture.ReleasePath
        $Report = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'future-line.json') -AsOfUtc '2026-08-08T00:00:00Z'

        @($Report.NewLines) | Should -HaveCount 0
        @($Report.UndeclaredSupportedLines) | Should -HaveCount 0
        $Report.SupportContractReviewRequired | Should -BeFalse
    }

    It 'keeps a retirement-warning fingerprint stable while the remaining day count changes' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.9', '7.6.4')
        $First = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'retirement-first.json') -AsOfUtc '2026-08-15T00:00:00Z'
        $Second = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'retirement-second.json') -AsOfUtc '2026-08-16T00:00:00Z'

        $First.SupportContractReviewRequired | Should -BeTrue
        @($First.Lifecycle | Where-Object Status -EQ 'RetiringSoon') | Should -HaveCount 2
        $First.SupportContractFingerprint | Should -BeExactly $Second.SupportContractFingerprint
    }

    It 'fails release-current validation while a retiring line awaits support-contract review' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.9', '7.6.4')
        $Parameters = @{
            TestMatrixPath = $Fixture.MatrixPath
            ReleaseDataPath = $Fixture.ReleasePath
            LifecycleDataPath = $Fixture.LifecyclePath
            OutputPath = Join-Path $TestDrive 'retirement-review-required.json'
            AsOfUtc = '2026-08-15T00:00:00Z'
            RequireCurrent = $true
        }

        { & $script:DiscoveryPath @Parameters } | Should -Throw '*support-contract review required*'
        $Report = Get-Content -LiteralPath $Parameters.OutputPath -Raw | ConvertFrom-Json
        $Report.SupportContractReviewRequired | Should -BeTrue
    }

    It 'allows servicing proposals after reviewed retirement decisions are recorded' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.19', '7.5.10', '7.6.5')
        Add-ReviewedRetirementPolicyFixture -MatrixPath $Fixture.MatrixPath

        $Report = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'reviewed-retirement.json') -AsOfUtc '2026-10-18T00:00:00Z'

        $Report.SupportContractReviewRequired | Should -BeFalse
        $Report.MatrixOnlyUpdateAvailable | Should -BeTrue
        @($Report.Lifecycle | Where-Object Status -EQ 'RetiringSoon') | Should -HaveCount 2
        @($Report.Lifecycle | Where-Object RetirementDecisionRecorded) | Should -HaveCount 2
    }

    It 'rejects an invalid retirement decision calendar date' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.9', '7.6.4')
        Add-ReviewedRetirementPolicyFixture -MatrixPath $Fixture.MatrixPath
        $Matrix = Get-Content -LiteralPath $Fixture.MatrixPath -Raw | ConvertFrom-Json
        @($Matrix.profiles | Where-Object powerShellMinor -EQ 5)[0].supportPolicy.decisionDate = '2026-99-99'
        $Matrix | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Fixture.MatrixPath -Encoding UTF8

        {
            & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'invalid-decision-date.json') -AsOfUtc '2026-10-18T00:00:00Z'
        } | Should -Throw '*decision date*'
    }

    It 'rejects a retirement decision dated after the evaluation date' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.9', '7.6.4')
        Add-ReviewedRetirementPolicyFixture -MatrixPath $Fixture.MatrixPath
        $Matrix = Get-Content -LiteralPath $Fixture.MatrixPath -Raw | ConvertFrom-Json
        @($Matrix.profiles | Where-Object powerShellMinor -EQ 5)[0].supportPolicy.decisionDate = '2026-10-19'
        $Matrix | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Fixture.MatrixPath -Encoding UTF8

        {
            & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'future-decision-date.json') -AsOfUtc '2026-10-18T23:59:59Z'
        } | Should -Throw '*decision date*'
    }

    It 'retains only the fresh hosted-service holdover after upstream retirement' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.9', '7.6.4')
        Add-ReviewedRetirementPolicyFixture -MatrixPath $Fixture.MatrixPath

        $Report = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'post-retirement.json') -AsOfUtc '2026-11-11T08:00:00Z'

        @($Report.Lifecycle | Where-Object Status -EQ 'CompatibilityHoldover').ReleaseLine | Should -Be @('7.4')
        @($Report.Lifecycle | Where-Object Status -EQ 'Expired').ReleaseLine | Should -Be @('7.5')
        $Report.SupportContractReviewRequired | Should -BeTrue
    }

    It 'marks a release line expired on the first unsupported Pacific date' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.18', '7.5.9', '7.6.4')
        $ReportPath = Join-Path $TestDrive 'first-unsupported-day.json'
        $Parameters = @{
            TestMatrixPath = $Fixture.MatrixPath
            ReleaseDataPath = $Fixture.ReleasePath
            LifecycleDataPath = $Fixture.LifecyclePath
            OutputPath = $ReportPath
            AsOfUtc = '2026-11-11T08:00:00Z'
            RequireCurrent = $true
        }

        { & $script:DiscoveryPath @Parameters } | Should -Throw '*expired lines: 7.4, 7.5*'
        $Report = Get-Content -LiteralPath $ReportPath -Raw | ConvertFrom-Json
        $Expired = @($Report.Lifecycle | Where-Object Status -EQ 'Expired')
        @($Expired.ReleaseLine) | Should -Be @('7.4', '7.5')
        @($Expired.DaysRemaining | Sort-Object -Unique) | Should -Be @(0)
    }

    It 'discovers 7.7 independently of the lifecycle table at <AsOf>' -ForEach @(
        @{ AsOf = '2026-11-16T12:00:00Z'; Latest = '7.7.0' }
        @{ AsOf = '2026-12-18T12:00:00Z'; Latest = '7.7.1' }
    ) {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.4.19','7.5.10','7.6.11','7.7.0','7.7.1')
        Add-ReviewedRetirementPolicyFixture -MatrixPath $Fixture.MatrixPath
        $Rows = Get-Content $Fixture.ReleasePath -Raw | ConvertFrom-Json
        ($Rows | Where-Object tag_name -EQ 'v7.7.0').published_at = '2026-11-10T20:00:00Z'
        ($Rows | Where-Object tag_name -EQ 'v7.7.1').published_at = '2026-12-08T19:29:32Z'
        $Rows | ConvertTo-Json -Depth 10 | Set-Content $Fixture.ReleasePath
        (Get-Content $Fixture.LifecyclePath -Raw) -replace '<tr><td>PowerShell 7\.7.*?</tr>', '' | Set-Content $Fixture.LifecyclePath
        $Params = @{
            TestMatrixPath = $Fixture.MatrixPath
            ReleaseDataPath = $Fixture.ReleasePath
            LifecycleDataPath = $Fixture.LifecyclePath
            OutputPath = Join-Path $TestDrive 'missing.json'
            AsOfUtc = $AsOf
        }
        { & $script:DiscoveryPath @Params -RequireCurrent } | Should -Throw '*new GA PowerShell lines: 7.7*expired lines: 7.5*'
        $Report = Get-Content $Params.OutputPath -Raw | ConvertFrom-Json
        $Report.NewLines | Should -HaveCount 1
        $Report.NewLines[0].LatestVersion | Should -BeExactly $Latest
        $Report.NewLines[0].LifecycleEndDate | Should -BeNullOrEmpty
        $Report.NewLines[0].ProposedMapping.DotNetMajor | Should -BeNullOrEmpty
        $Report.Findings | Should -Contain 'GaWithoutLifecycle|7.7'
        $Report.UndeclaredSupportedLines | Should -BeNullOrEmpty
        $Report.Lifecycle.Status | Should -Be @('CompatibilityHoldover','Expired','Supported')
        $Report.PatchUpdates | Should -HaveCount 3
        $Report.MatrixOnlyUpdateAvailable | Should -BeFalse
        $Report.SupportContractReviewRequired | Should -BeTrue
    }

    It 'blocks unsafe source combinations for <Case>' -ForEach @(
        @{ Case = 'future start'; Reason = 'FutureLifecycleStart|7.7*' }
        @{ Case = 'missing pin'; Reason = 'MissingOrAmbiguousPin|7.4.18' }
        @{ Case = 'duplicate'; Reason = 'DuplicateRelease|7.4.18' }
        @{ Case = 'missing timestamp'; Reason = 'InvalidReleaseMetadata' }
        @{ Case = 'boolean URL'; Reason = 'IncompleteArchives|7.5.10' }
        @{ Case = 'bad URL'; Reason = 'IncompleteArchives|7.5.10' }
        @{ Case = 'bad hash'; Reason = 'IncompleteArchives|7.5.10' }
        @{ Case = 'empty assets'; Reason = 'IncompleteArchives|7.5.10' }
        @{ Case = 'duplicate assets'; Reason = 'IncompleteArchives|7.5.10' }
        @{ Case = 'time only release'; Reason = 'InvalidReleaseMetadata' }
        @{ Case = 'time only lifecycle'; Reason = 'MalformedLifecycleRow|7.4' }
        @{ Case = 'bad dates'; Reason = 'MalformedLifecycleRow|7.4' }
        @{ Case = 'missing feed'; Reason = 'LifecycleSourceUnavailable' }
        @{ Case = 'invalid feed'; Reason = 'ReleaseSourceUnavailable' }
    ) {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.5.10','7.7.0')
        $Rows = Get-Content $Fixture.ReleasePath -Raw | ConvertFrom-Json
        $Next = $Rows | Where-Object tag_name -EQ 'v7.5.10'
        if ($Case -ne 'future start') { ($Rows | Where-Object tag_name -EQ 'v7.7.0').draft = $true }
        switch ($Case) {
            'missing pin' { $Rows = $Rows | Where-Object tag_name -NE 'v7.4.18' }
            'duplicate' { $Rows += ($Rows | Where-Object tag_name -EQ 'v7.4.18') }
            'missing timestamp' { $Next.published_at = $null }
            'boolean URL' { $Next.assets[0].browser_download_url = $true }
            'bad URL' { $Next.assets[0].browser_download_url = 'https://example.invalid/asset' }
            'bad hash' { $Next.assets[0].digest = 'sha256:bad' }
            'empty assets' { $Next.assets = @() }
            'duplicate assets' { $Next.assets += $Next.assets[0] }
            'time only release' { $Next.published_at = '00:00' }
            'time only lifecycle' { (Get-Content $Fixture.LifecyclePath -Raw).Replace('11/16/2023 8:00:00 AM','00:00') | Set-Content $Fixture.LifecyclePath }
            'bad dates' { (Get-Content $Fixture.LifecyclePath -Raw).Replace('11/16/2023','bad') | Set-Content $Fixture.LifecyclePath }
            'missing feed' { Remove-Item -LiteralPath $Fixture.LifecyclePath }
        }
        $Rows | ConvertTo-Json -Depth 10 | Set-Content $Fixture.ReleasePath
        if ($Case -eq 'invalid feed') { 'broken{' | Set-Content $Fixture.ReleasePath }
        $Report = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'conflict.json') -AsOfUtc '2026-08-08T00:00:00Z'
        @($Report.Findings | Where-Object { $_ -like $Reason }).Count | Should -BeGreaterThan 0
        $Report.SupportContractReviewRequired | Should -BeTrue
        $Report.MatrixOnlyUpdateAvailable | Should -BeFalse
        if ($Case -eq 'future start') { $Report.NewLines[0].ReleaseLine | Should -Be '7.7' }
    }

    It 'honors rel=next on short pages without following an arbitrary URL' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.7.0')
        Mock Invoke-WebRequest {
            if ($Uri -like '*page=1') {
                [pscustomobject]@{
                    Headers = @{ Link = '<https://example.invalid>; rel="next"' }
                    Content = '[{"tag_name":"v8.0.0-preview.1","draft":false,"prerelease":true}]'
                }
            } elseif ($Uri -eq 'https://api.github.com/repos/PowerShell/PowerShell/releases?per_page=100&page=2') {
                [pscustomobject]@{
                    Headers = @{}
                    Content = '[{"tag_name":"v7.7.0","draft":false,"prerelease":false,"published_at":"2026-08-01T00:00:00Z"}]'
                }
            } else { throw 'Unexpected URL.' }
        }
        $Report = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'short.json') -AsOfUtc '2026-08-08T00:00:00Z'
        $Report.NewLines[0].ReleaseLine | Should -Be '7.7'
    }

    It 'keeps GA observations from later pages and blocks on incomplete pagination' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.7.0')
        Mock Invoke-WebRequest {
            $Records = if ($Uri -like '*page=1') {
                1..100 | ForEach-Object { @{ tag_name = "v8.0.0-preview.$_"; draft = $false; prerelease = $true } }
            } else {
                [pscustomobject]@{ tag_name = 'v7.7.0'; draft = $false; prerelease = $false; published_at = '2026-08-01T00:00:00Z' }
            }
            [pscustomobject]@{ Headers = @{}; Content = ConvertTo-Json -InputObject @($Records) }
        }
        $Params = @{
            TestMatrixPath = $Fixture.MatrixPath
            LifecycleDataPath = $Fixture.LifecyclePath
            OutputPath = Join-Path $TestDrive 'paginated.json'
            AsOfUtc = '2026-08-08T00:00:00Z'
        }
        $Report = & $script:DiscoveryPath @Params
        $Report.NewLines[0].ReleaseLine | Should -Be '7.7'
        Mock Start-Sleep {}
        Mock Invoke-WebRequest { throw 'timeout' } -ParameterFilter { $Uri -like '*page=2' }
        $Partial = & $script:DiscoveryPath @Params
        $Partial.Findings | Should -Contain 'ReleaseSourceUnavailable'
        $Partial.MatrixOnlyUpdateAvailable | Should -BeFalse
    }

    It 'retains source observations without inventing absences on incomplete feeds' {
        . (Join-Path (Split-Path $script:DiscoveryPath) 'DLLPickle.PowerShellSupportPolicy.ps1')
        . (Join-Path (Split-Path $script:DiscoveryPath) 'DLLPickle.PowerShellSupportReport.ps1')
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.2.1','7.4.17','7.7.0')
        Remove-Item -LiteralPath $Fixture.LifecyclePath
        $Outage = @{
            TestMatrixPath = $Fixture.MatrixPath
            ReleaseDataPath = $Fixture.ReleasePath
            LifecycleDataPath = $Fixture.LifecyclePath
            OutputPath = Join-Path $TestDrive 'outage.json'
            AsOfUtc = '2026-08-08T00:00:00Z'
        }
        { & $script:DiscoveryPath @Outage -RequireCurrent } | Should -Throw '*LifecycleSourceUnavailable*support-contract review required*'
        $Report = Get-Content $Outage.OutputPath -Raw | ConvertFrom-Json
        $Report.SupportContractReviewRequired | Should -BeTrue
        $Report.Lifecycle | Where-Object Status -EQ 'Expired' | Should -BeNullOrEmpty
        $Report.Findings | Should -Contain 'LifecycleSourceUnavailable'
        $Report.NewLines | Should -BeNullOrEmpty
        $Report.Observations.Releases.ReleaseLine | Should -Contain '7.7'
        $Report.Observations.Releases.ReleaseLine | Should -Contain '7.2'
        $InputData = $Report.Observations
        $InputData.Releases = @($InputData.Releases | Where-Object Version -EQ '7.4.17')
        $InputData.Issues += 'ReleasePaginationIncomplete'
        $Partial = Get-DLLPickleSupportReport -Observations $InputData -TestMatrixPath $Fixture.MatrixPath
        $Partial.Findings | Should -Contain 'ReleasePaginationIncomplete'
        @($Partial.Findings -match 'MissingStableRelease|MissingOrAmbiguousPin|RegressedRelease') | Should -HaveCount 0
        $Partial.MatrixOnlyUpdateAvailable | Should -BeFalse
        $Partial.SupportContractReviewRequired | Should -BeTrue
    }

    It 'keeps a missing intermediate GA visible while excluding known retired history' {
        $Fixture = Get-SupportUpdateFixture -Root $TestDrive -ReleaseVersions @('7.2.1','7.3.1')
        $Rows = Get-Content $Fixture.ReleasePath -Raw | ConvertFrom-Json
        $Historical = $Rows | Where-Object tag_name -EQ 'v7.2.1'
        $Historical.published_at = '2022-08-01T00:00:00Z'
        $Rows | ConvertTo-Json -Depth 10 | Set-Content $Fixture.ReleasePath
        $History = '<tr><td>PowerShell 7.2</td><td><local-time datetime="1/1/2022 8:00:00 AM"></local-time></td><td><local-time datetime="1/1/2024 8:00:00 AM"></local-time></td></tr>'
        Add-Content -LiteralPath $Fixture.LifecyclePath -Value $History
        $Report = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'gap.json') -AsOfUtc '2026-08-08T00:00:00Z'
        $Report.NewLines.ReleaseLine | Should -Be @('7.3')
        $Historical.published_at = '2026-08-01T00:00:00Z'
        $Rows | ConvertTo-Json -Depth 10 | Set-Content $Fixture.ReleasePath
        $Conflict = & $script:DiscoveryPath -TestMatrixPath $Fixture.MatrixPath -ReleaseDataPath $Fixture.ReleasePath -LifecycleDataPath $Fixture.LifecyclePath -OutputPath (Join-Path $TestDrive 'after-end.json') -AsOfUtc '2026-08-08T00:00:00Z'
        $Conflict.NewLines.ReleaseLine | Should -Contain '7.2'
        $Conflict.Findings | Should -Contain 'GaAfterLifecycleEnd|7.2|2026-07-31|2024-01-01'
        $Conflict.MatrixOnlyUpdateAvailable | Should -BeFalse
    }

    It 'starts retirement review at the 90-day threshold' {
        . (Join-Path (Split-Path $script:DiscoveryPath) 'DLLPickle.PowerShellSupportPolicy.ps1')
        $End = [datetime]'2026-11-11T08:00:00Z'
        $RuntimeProfile = [pscustomobject]@{ powerShellMajor = 7; powerShellMinor = 5 }
        foreach ($Days in 91,90,89) {
            $State = Get-DLLPicklePowerShellSupportState -RuntimeProfile $RuntimeProfile -LifecycleEndExclusiveUtc $End -AsOfUtc $End.AddDays(-$Days) -RetirementWarningDays 90
            $State.Status | Should -Be ($Days -gt 90 ? 'Supported' : 'RetiringSoon')
        }
    }
}
