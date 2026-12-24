BeforeAll {
    $script:RepositoryRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    $script:ToolPath = Join-Path -Path $script:RepositoryRoot -ChildPath 'tools/Test-DLLPickleProfileConflictBaseline.ps1'

    function Get-ProfileBaselineFixture {
        param(
            [string]$Status = 'accepted',
            [string]$BaselineFingerprint = ('a' * 64),
            [string]$CurrentFingerprint = ('a' * 64),
            [string]$BaselineScenarioFingerprint = ('b' * 64),
            [string]$CurrentScenarioFingerprint = ('b' * 64)
        )

        $root = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('n'))
        $null = New-Item -Path $root -ItemType Directory -Force
        $policyPath = Join-Path $root 'policy.json'
        $matrixPath = Join-Path $root 'matrix.json'
        $scenarioPath = Join-Path $root 'scenario.json'
        $normalizedPath = Join-Path $root 'candidate-evidence.json'
        $committedEvidencePath = Join-Path $root 'accepted-evidence.json'

        $EvidenceContent = [ordered]@{
            profile = [ordered]@{ profileKey = 'ps7.6-net10.0-windows-x64' }
            validation = [ordered]@{
                deterministicImportNoAuth = [ordered]@{
                    status = 'passed'
                    writesPerformed = $false
                    conflictSurfaceFingerprint = $CurrentFingerprint
                    scenarioFingerprint = $CurrentScenarioFingerprint
                }
                authenticatedReadOnly = [ordered]@{
                    status = 'not-run-no-approved-credentials'
                    writesPerformed = $false
                }
            }
            marker = 'stable-evidence'
        }
        $CanonicalEvidence = $EvidenceContent | ConvertTo-Json -Depth 100 -Compress
        $EvidenceBytes = [System.Text.Encoding]::UTF8.GetBytes($CanonicalEvidence)
        $EvidenceFingerprint = [System.BitConverter]::ToString([System.Security.Cryptography.SHA256]::HashData($EvidenceBytes)).Replace('-', '').ToLowerInvariant()
        $Evidence = [ordered]@{
            schemaVersion = 1
            contentFingerprint = $EvidenceFingerprint
            provenance = [ordered]@{ sourceRunId = 'fixture' }
            content = $EvidenceContent
        }
        $Evidence | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $normalizedPath -Encoding utf8
        $Evidence | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $committedEvidencePath -Encoding utf8

        [ordered]@{
            runtimeProfiles = @(
                [ordered]@{
                    powerShellLine = '7.6'
                    targetFramework = 'net10.0'
                    baselines = [ordered]@{
                        windows = [ordered]@{
                            status = $Status
                            conflictSurfaceFingerprint = $BaselineFingerprint
                            scenarioFingerprint = $BaselineScenarioFingerprint
                            evidencePath = 'accepted-evidence.json'
                            evidenceFingerprint = $EvidenceFingerprint
                        }
                    }
                }
            )
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $policyPath -Encoding utf8
        [ordered]@{
            ProfileKey = 'ps7.6-net10.0-windows-x64'
            Profile = [ordered]@{
                PowerShellLine = '7.6'
                TargetFramework = 'net10.0'
                Platform = 'windows'
                Architecture = 'x64'
            }
            Fingerprint = $CurrentFingerprint
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $matrixPath -Encoding utf8

        [ordered]@{
            ProfileKey = 'ps7.6-net10.0-windows-x64'
            Profile = [ordered]@{
                PowerShellLine = '7.6'
                TargetFramework = 'net10.0'
                Platform = 'windows'
                Architecture = 'x64'
            }
            ValidationTier = 'deterministic-import-no-auth'
            WritesPerformed = $false
            Passed = $true
            ScenarioFingerprint = $CurrentScenarioFingerprint
            Scenarios = @(
                [ordered]@{
                    Assemblies = @(
                        [ordered]@{
                            Name = 'Microsoft.Identity.Client'
                            Platform = 'windows'
                            Architecture = 'x64'
                        }
                    )
                }
            )
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $scenarioPath -Encoding utf8

        [pscustomobject]@{
            PolicyPath = $policyPath
            MatrixPath = $matrixPath
            ScenarioPath = $scenarioPath
            NormalizedPath = $normalizedPath
            CommittedEvidencePath = $committedEvidencePath
        }
    }
}

Describe 'Profile-specific conflict baseline enforcement' -Tag 'Unit' {
    It 'rejects a matching baseline with no required consumer evidence' {
        $Fixture = Get-ProfileBaselineFixture
        $Policy = Get-Content $Fixture.PolicyPath -Raw | ConvertFrom-Json
        $Policy | Add-Member -Force NoteProperty monitoredModules @(@{ name = 'ExchangeOnlineManagement' })
        $Policy | ConvertTo-Json -Depth 40 | Set-Content $Fixture.PolicyPath
        $Inputs = @{
            PolicyPath = $Fixture.PolicyPath
            ConflictMatrixPath = $Fixture.MatrixPath
            ScenarioEvidencePath = $Fixture.ScenarioPath
            NormalizedEvidencePath = $Fixture.NormalizedPath
        }
        { & $script:ToolPath @Inputs -Collection } | Should -Throw '*Missing or failed consumer evidence*'
        $Scenario = Get-Content $Fixture.ScenarioPath -Raw | ConvertFrom-Json
        $Scenario | Add-Member -Force NoteProperty SchemaVersion 1
        $Scenario | ConvertTo-Json -Depth 40 | Set-Content $Fixture.scenarioPath
        (& $script:ToolPath @Inputs -PassThru).Status | Should -BeExactly 'AcceptedUnchanged'
        $Scenario.SchemaVersion = 2
        $Scenario | ConvertTo-Json -Depth 40 | Set-Content $Fixture.scenarioPath
        { & $script:ToolPath @Inputs } | Should -Throw '*Missing or failed consumer evidence*'
    }

    It 'passes only an accepted unchanged exact-profile baseline' {
        $fixture = Get-ProfileBaselineFixture

        $result = & $script:ToolPath -PolicyPath $fixture.PolicyPath -ConflictMatrixPath $fixture.MatrixPath -ScenarioEvidencePath $fixture.ScenarioPath -NormalizedEvidencePath $fixture.NormalizedPath -PassThru

        $result.Status | Should -Be 'AcceptedUnchanged'
        $result.ProfileKey | Should -Be 'ps7.6-net10.0-windows-x64'
    }

    It 'fails closed when profile evidence has not been accepted' {
        $fixture = Get-ProfileBaselineFixture -Status 'requires-profile-refresh' -BaselineFingerprint $null

        { & $script:ToolPath -PolicyPath $fixture.PolicyPath -ConflictMatrixPath $fixture.MatrixPath -ScenarioEvidencePath $fixture.ScenarioPath -NormalizedEvidencePath $fixture.NormalizedPath } |
            Should -Throw '*not accepted*requires-profile-refresh*'
    }

    It 'fails closed when the accepted profile fingerprint drifts' {
        $fixture = Get-ProfileBaselineFixture -CurrentFingerprint ('b' * 64)

        { & $script:ToolPath -PolicyPath $fixture.PolicyPath -ConflictMatrixPath $fixture.MatrixPath -ScenarioEvidencePath $fixture.ScenarioPath -NormalizedEvidencePath $fixture.NormalizedPath } |
            Should -Throw '*drift*baseline*current*'
    }

    It 'fails closed when deterministic import-order evidence drifts' {
        $fixture = Get-ProfileBaselineFixture -CurrentScenarioFingerprint ('c' * 64)

        { & $script:ToolPath -PolicyPath $fixture.PolicyPath -ConflictMatrixPath $fixture.MatrixPath -ScenarioEvidencePath $fixture.ScenarioPath -NormalizedEvidencePath $fixture.NormalizedPath } |
            Should -Throw '*profile evidence drift*'
    }

    It 'fails closed when normalized evidence content drifts independently' {
        $fixture = Get-ProfileBaselineFixture
        $Candidate = Get-Content -LiteralPath $fixture.NormalizedPath -Raw | ConvertFrom-Json
        $Candidate.content.marker = 'changed-evidence'
        $CanonicalContent = $Candidate.content | ConvertTo-Json -Depth 100 -Compress
        $Bytes = [System.Text.Encoding]::UTF8.GetBytes($CanonicalContent)
        $Candidate.contentFingerprint = [System.BitConverter]::ToString([System.Security.Cryptography.SHA256]::HashData($Bytes)).Replace('-', '').ToLowerInvariant()
        $Candidate | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $fixture.NormalizedPath -Encoding UTF8

        { & $script:ToolPath -PolicyPath $fixture.PolicyPath -ConflictMatrixPath $fixture.MatrixPath -ScenarioEvidencePath $fixture.ScenarioPath -NormalizedEvidencePath $fixture.NormalizedPath } |
            Should -Throw '*profile evidence drift*baseline evidence*current evidence*'
    }

    It 'rejects normalized candidate evidence whose content fingerprint was tampered' {
        $fixture = Get-ProfileBaselineFixture
        $Candidate = Get-Content -LiteralPath $fixture.NormalizedPath -Raw | ConvertFrom-Json
        $Candidate.content.marker = 'tampered-without-rehash'
        $Candidate | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $fixture.NormalizedPath -Encoding UTF8

        { & $script:ToolPath -PolicyPath $fixture.PolicyPath -ConflictMatrixPath $fixture.MatrixPath -ScenarioEvidencePath $fixture.ScenarioPath -NormalizedEvidencePath $fixture.NormalizedPath } |
            Should -Throw '*does not recompute*'
    }

    It 'rejects a tampered committed snapshot even when the candidate is unchanged' {
        $fixture = Get-ProfileBaselineFixture
        $OutputPath = Join-Path $TestDrive 'invalid-committed-comparison.json'
        $Committed = Get-Content -LiteralPath $fixture.CommittedEvidencePath -Raw | ConvertFrom-Json
        $Committed.content.marker = 'tampered-committed-evidence'
        $Committed | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $fixture.CommittedEvidencePath -Encoding UTF8

        { & $script:ToolPath -PolicyPath $fixture.PolicyPath -ConflictMatrixPath $fixture.MatrixPath -ScenarioEvidencePath $fixture.ScenarioPath -NormalizedEvidencePath $fixture.NormalizedPath -OutputPath $OutputPath } |
            Should -Throw '*accepted evidence*does not recompute*policy fingerprint*'
        $Result = Get-Content -LiteralPath $OutputPath -Raw | ConvertFrom-Json
        $Result.Status | Should -Be 'InvalidCommittedEvidence'
        $Result.FailureDetail | Should -Match 'does not recompute to the policy fingerprint'
        $Result.FindingFingerprint | Should -Match '^[a-f0-9]{64}$'
    }

    It 'writes a structured result before a missing accepted snapshot fails closed' {
        $fixture = Get-ProfileBaselineFixture
        $OutputPath = Join-Path $TestDrive 'missing-committed-comparison.json'
        Remove-Item -LiteralPath $fixture.CommittedEvidencePath

        { & $script:ToolPath -PolicyPath $fixture.PolicyPath -ConflictMatrixPath $fixture.MatrixPath -ScenarioEvidencePath $fixture.ScenarioPath -NormalizedEvidencePath $fixture.NormalizedPath -OutputPath $OutputPath } |
            Should -Throw '*accepted evidence*was not found*'
        $Result = Get-Content -LiteralPath $OutputPath -Raw | ConvertFrom-Json
        $Result.Status | Should -Be 'InvalidCommittedEvidence'
        $Result.FailureDetail | Should -Match 'was not found'
        $Result.FindingFingerprint | Should -Match '^[a-f0-9]{64}$'
    }

    It 'rejects a conflict matrix whose key does not match its profile fields' {
        $fixture = Get-ProfileBaselineFixture
        $Matrix = Get-Content -LiteralPath $fixture.MatrixPath -Raw | ConvertFrom-Json
        $Matrix.ProfileKey = 'ps7.6-net10.0-linux-x64'
        $Matrix | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $fixture.MatrixPath -Encoding UTF8

        { & $script:ToolPath -PolicyPath $fixture.PolicyPath -ConflictMatrixPath $fixture.MatrixPath -ScenarioEvidencePath $fixture.ScenarioPath -NormalizedEvidencePath $fixture.NormalizedPath } |
            Should -Throw '*does not match derived profile key*'
    }

    It 'rejects scenario metadata whose key does not match its profile fields' {
        $fixture = Get-ProfileBaselineFixture
        $Scenario = Get-Content -LiteralPath $fixture.ScenarioPath -Raw | ConvertFrom-Json
        $Scenario.Profile.Platform = 'linux'
        $Scenario | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $fixture.ScenarioPath -Encoding UTF8

        { & $script:ToolPath -PolicyPath $fixture.PolicyPath -ConflictMatrixPath $fixture.MatrixPath -ScenarioEvidencePath $fixture.ScenarioPath -NormalizedEvidencePath $fixture.NormalizedPath } |
            Should -Throw '*does not match derived profile key*'
    }

    It 'rejects scenario rows observed on a different platform or architecture' {
        $fixture = Get-ProfileBaselineFixture
        $Scenario = Get-Content -LiteralPath $fixture.ScenarioPath -Raw | ConvertFrom-Json
        $Scenario.Scenarios[0].Assemblies[0].Platform = 'linux'
        $Scenario.Scenarios[0].Assemblies[0].Architecture = 'arm64'
        $Scenario | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $fixture.ScenarioPath -Encoding UTF8

        { & $script:ToolPath -PolicyPath $fixture.PolicyPath -ConflictMatrixPath $fixture.MatrixPath -ScenarioEvidencePath $fixture.ScenarioPath -NormalizedEvidencePath $fixture.NormalizedPath } |
            Should -Throw '*observed on*linux/arm64*expected*windows/x64*'
    }

    It 'writes a stable finding before an unaccepted baseline fails closed' {
        $fixture = Get-ProfileBaselineFixture -Status 'requires-profile-refresh' -BaselineFingerprint $null
        $OutputPath = Join-Path $TestDrive 'baseline-comparison.json'

        $Parameters = @{
            PolicyPath = $fixture.PolicyPath
            ConflictMatrixPath = $fixture.MatrixPath
            ScenarioEvidencePath = $fixture.ScenarioPath
            NormalizedEvidencePath = $fixture.NormalizedPath
            OutputPath = $OutputPath
        }
        { & $script:ToolPath @Parameters } | Should -Throw '*not accepted*'
        $Result = Get-Content -LiteralPath $OutputPath -Raw | ConvertFrom-Json
        $Result.Status | Should -Be 'RequiresAcceptance'
        $Result.FindingFingerprint | Should -Match '^[a-f0-9]{64}$'
    }
}

Describe 'Scheduled upstream evidence coverage' -Tag 'Unit' {
    It 'reproduces the #311 finding when no profile artifacts were downloaded' {
        # Preserve the original fingerprint even when the supported profiles change.
        $MatrixPath = Join-Path $TestDrive 'issue-311-matrix.json'
        @{
            profiles = @(
                @{ powerShellMajor = 7; powerShellMinor = 4; targetFramework = 'net8.0' }
                @{ powerShellMajor = 7; powerShellMinor = 5; targetFramework = 'net9.0' }
                @{ powerShellMajor = 7; powerShellMinor = 6; targetFramework = 'net10.0' }
            )
            lanes = @(
                @{ platform = 'windows'; architecture = 'x64' }
                @{ platform = 'linux'; architecture = 'x64' }
                @{ platform = 'macos'; architecture = 'x64' }
            )
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $MatrixPath -Encoding UTF8

        $Parameters = @{
            EvidenceRoot = Join-Path $TestDrive 'not-downloaded'
            TestMatrixPath = $MatrixPath
            OutputPath = Join-Path $TestDrive 'issue-311-summary.json'
        }
        $ScriptPath = Join-Path $script:RepositoryRoot 'tools/New-DLLPickleProfileEvidenceSummary.ps1'
        $Summary = & $ScriptPath @Parameters

        $Summary.Comparisons | Should -HaveCount 0
        $Summary.MissingProfileKeys | Should -HaveCount 9
        $Summary.DuplicateProfileKeys | Should -HaveCount 0
        $Summary.UnexpectedProfileKeys | Should -HaveCount 0
        $Summary.Findings | Should -HaveCount 0
        $Summary.AllProfileEvidencePresent | Should -BeFalse
        $Summary.ReadyForCandidateUpdate | Should -BeFalse
        $Summary.AggregateFindingFingerprint | Should -BeExactly 'cdd8caab74d5fccf150451553666212afa7b67947732ec752a87a2f1d676fc48'
    }

    It 'evaluates candidate readiness for <Case> evidence' -ForEach @(
        @{ Case = 'unchanged'; Complete = $true; Ready = $true }
        @{ Case = 'drifted'; Complete = $true; Ready = $false }
        @{ Case = 'missing'; Complete = $false; Ready = $false }
        @{ Case = 'duplicate'; Complete = $false; Ready = $false }
        @{ Case = 'unexpected'; Complete = $false; Ready = $false }
    ) {
        $Root = Join-Path $TestDrive $Case
        $Matrix = & (Join-Path $script:RepositoryRoot 'tools/New-DLLPicklePowerShellTestMatrix.ps1') -Compress | ConvertFrom-Json
        $Keys = @($Matrix.include | ForEach-Object { 'ps{0}-{1}-{2}-{3}' -f $_.powerShellLine, $_.targetFramework, $_.platform, $_.architecture })
        # Substitute one key to exercise duplicate/unexpected detection even at the expected count.
        if ($Case -eq 'duplicate') { $Keys[0] = $Keys[1] }
        if ($Case -eq 'unexpected') { $Keys[0] = 'ps7.6-net10.0-linux-arm64' }
        for ($Index = 0; $Index -lt $Keys.Count; $Index++) {
            if ($Index -eq 0 -and $Case -eq 'missing') { continue }
            $Directory = New-Item -Path (Join-Path $Root $Index) -ItemType Directory -Force
            $Status = if ($Index -eq 0 -and $Case -eq 'drifted') { 'Drifted' } else { 'AcceptedUnchanged' }
            @{ ProfileKey = $Keys[$Index]; Status = $Status } | ConvertTo-Json |
                Set-Content -LiteralPath (Join-Path $Directory.FullName 'baseline-comparison.json') -Encoding UTF8
        }

        $ScriptPath = Join-Path $script:RepositoryRoot 'tools/New-DLLPickleProfileEvidenceSummary.ps1'
        $Summary = & $ScriptPath -EvidenceRoot $Root -OutputPath (Join-Path $Root 'summary.json')
        $Summary.AllProfileEvidencePresent | Should -Be $Complete
        $Summary.ReadyForCandidateUpdate | Should -Be $Ready
        if ($Case -eq 'duplicate') { $Summary.DuplicateProfileKeys | Should -Be @($Keys[0]) }
        if ($Case -eq 'unexpected') { $Summary.UnexpectedProfileKeys | Should -Be @($Keys[0]) }
        if ($Case -eq 'missing') { $Summary.MissingProfileKeys | Should -Be @($Keys[0]) }
        if ($Case -eq 'drifted') { $Summary.Findings.ProfileKey | Should -Be $Keys[0] }
    }
}

Describe 'Finding fingerprint report deduplication' -Tag 'Unit' {
    It 'matches only the exact stable marker' {
        $ScriptPath = Join-Path $script:RepositoryRoot 'tools\Test-DLLPickleFindingFingerprintReported.ps1'
        $Fingerprint = 'a' * 64
        & $ScriptPath -Fingerprint $Fingerprint -Text @('ordinary text', "<!-- dllpickle-finding-fingerprint:$Fingerprint -->") | Should -BeTrue
        & $ScriptPath -Fingerprint $Fingerprint -Text @('ordinary text', '<!-- dllpickle-finding-fingerprint:bbbb -->') | Should -BeFalse
    }

    It 'aggregates profile findings into one deterministic marker' {
        $SummaryScriptPath = Join-Path $script:RepositoryRoot 'tools\New-DLLPickleProfileEvidenceSummary.ps1'
        $MatrixPath = Join-Path $TestDrive 'summary-matrix.json'
        $EvidenceRoot = Join-Path $TestDrive 'summary-evidence'
        $null = New-Item -Path $EvidenceRoot -ItemType Directory
        @{
            profiles = @(@{ powerShellMajor = 7; powerShellMinor = 6; targetFramework = 'net10.0' })
            lanes = @(@{ platform = 'windows'; architecture = 'x64' })
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $MatrixPath -Encoding UTF8
        @{
            ProfileKey = 'ps7.6-net10.0-windows-x64'
            Status = 'RequiresAcceptance'
            BaselineStatus = 'requires-profile-refresh'
            BaselineFingerprint = $null
            CurrentFingerprint = 'b' * 64
            BaselineEvidenceFingerprint = $null
            CurrentEvidenceFingerprint = 'd' * 64
            FindingFingerprint = 'c' * 64
        } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $EvidenceRoot 'baseline-comparison.json') -Encoding UTF8

        $First = & $SummaryScriptPath -EvidenceRoot $EvidenceRoot -TestMatrixPath $MatrixPath -OutputPath (Join-Path $TestDrive 'first-summary.json')
        $Second = & $SummaryScriptPath -EvidenceRoot $EvidenceRoot -TestMatrixPath $MatrixPath -OutputPath (Join-Path $TestDrive 'second-summary.json')

        $First.AllProfileEvidencePresent | Should -BeTrue
        $First.ReadyForCandidateUpdate | Should -BeFalse
        $First.AggregateFindingFingerprint | Should -BeExactly $Second.AggregateFindingFingerprint
        $First.FindingMarker | Should -Be "<!-- dllpickle-finding-fingerprint:$($First.AggregateFindingFingerprint) -->"
    }
}
