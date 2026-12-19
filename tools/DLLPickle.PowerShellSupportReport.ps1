function ConvertTo-DLLPickleReleaseUtc {
    <#
    .SYNOPSIS
        Require a calendar date, time and explicit zone, including on replay.
    #>
    param($Value)

    # ConvertFrom-Json can already have parsed an ISO timestamp.
    if ($Value -is [datetime] -and $Value.Kind -ne [DateTimeKind]::Unspecified) {
        return $Value.ToUniversalTime()
    }
    if ($Value -isnot [string] -or $Value -cnotmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,7})?(?:Z|[+-]\d\d:\d\d)$') {
        throw 'Expected a complete ISO release timestamp.'
    }
    return [datetimeoffset]::Parse($Value, [cultureinfo]::InvariantCulture).UtcDateTime
}

function Get-DLLPickleStableFingerprint {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]$CanonicalLine = @()
    )

    $CanonicalText = @($CanonicalLine | Sort-Object) -join [char]10
    $Bytes = [System.Text.Encoding]::UTF8.GetBytes($CanonicalText)
    return [System.BitConverter]::ToString([System.Security.Cryptography.SHA256]::HashData($Bytes)).Replace('-', '').ToLowerInvariant()
}

function Get-DLLPickleReleaseArchive {
    <#
    .SYNOPSIS
        Match the three expected official assets without relying on API ordering.
    #>
    param($Release, $Matrix, [string]$Pin)

    $Version = $Release.Version
    $Names = @{
        windows = "PowerShell-$Version-win-x64.zip"
        linux = "powershell-$Version-linux-x64.tar.gz"
        macos = "powershell-$Version-osx-x64.tar.gz"
    }
    foreach ($Lane in $Matrix.lanes) {
        $FileName = $Names[$Lane.platform]
        $Url = "https://github.com/PowerShell/PowerShell/releases/download/v$Version/$FileName"
        $Assets = @($Release.Assets | Where-Object name -EQ $FileName)
        $Existing = @($Matrix.archiveAssets | Where-Object {
                $_.powerShellVersion -eq $Pin -and $_.platform -eq $Lane.platform -and $_.architecture -eq $Lane.architecture
            })
        $Digest = $null
        if ($Assets.Count -eq 1 -and $Assets[0].name -is [string] -and $Assets[0].name -ceq $FileName -and
            $Assets[0].browser_download_url -is [string] -and $Assets[0].browser_download_url -ceq $Url -and
            $Assets[0].digest -is [string] -and $Assets[0].digest -match '^sha256:([a-f0-9]{64})$') {
            $Digest = $Matches[1].ToLowerInvariant()
        }
        $Complete = $null -ne $Digest -and $Existing.Count -eq 1
        if ($Complete -and $Version -eq $Pin) {
            $Complete = $Existing[0].sha256 -eq $Digest -and $Existing[0].fileName -ceq $FileName -and $Existing[0].downloadUrl -ceq $Url
        }
        [pscustomobject]@{
            Platform = $Lane.platform
            Architecture = $Lane.architecture
            FileName = $FileName
            DownloadUrl = $Url
            Sha256 = $Digest
            Complete = $Complete
        }
    }
}

function Get-DLLPickleSupportReport {
    <#
    .SYNOPSIS
        Derive review findings and servicing eligibility from independent source observations.
    #>
    param($Observations, [string]$TestMatrixPath)

    $TestMatrix = Get-Content -LiteralPath $TestMatrixPath -Raw | ConvertFrom-Json
    $Findings = [System.Collections.Generic.List[string]]::new()
    foreach ($Issue in $Observations.Issues) { $Findings.Add($Issue) }
    $AsOfUtc = ([datetimeoffset]$Observations.AsOfUtc).UtcDateTime
    $PacificTimeZone = [TimeZoneInfo]::FindSystemTimeZoneById('America/Los_Angeles')
    $StableReleases = @($Observations.Releases)
    $LiveLifecycleRows = @(
        foreach ($Group in $Observations.LifecycleRows | Group-Object ReleaseLine) {
            if ($Group.Count -ne 1) {
                $Findings.Add("DuplicateLifecycle|$($Group.Name)")
                continue
            }
            $Group.Group[0]
        }
    )
    foreach ($Group in $StableReleases | Group-Object Version) {
        if ($Group.Count -gt 1) { $Findings.Add("DuplicateRelease|$($Group.Name)") }
    }
    $AsOfPacificDate = [System.TimeZoneInfo]::ConvertTimeFromUtc($AsOfUtc.ToUniversalTime(), $PacificTimeZone).Date
    $SupportedLifecycleLines = @($LiveLifecycleRows | Where-Object {
            $StartDate = [datetime]::ParseExact(
                [string]$_.StartDate,
                'yyyy-MM-dd',
                [System.Globalization.CultureInfo]::InvariantCulture
            )
            $EndDate = [datetime]::ParseExact(
                [string]$_.EndDate,
                'yyyy-MM-dd',
                [System.Globalization.CultureInfo]::InvariantCulture
            )
            $StartDate -le $AsOfPacificDate -and $EndDate -ge $AsOfPacificDate
        } | ForEach-Object ReleaseLine)

    $DeclaredLines = @($TestMatrix.profiles | ForEach-Object { '{0}.{1}' -f $_.powerShellMajor, $_.powerShellMinor })
    # A partial source cannot prove that a line is absent. Keep positive observations
    # visible and surface transport failures separately from missing product rows.
    $LifecycleUnavailable = @($Findings -match '^(NoLifecycleRows|LifecycleSourceUnavailable|MalformedLifecycleRow|DuplicateLifecycle)').Count -gt 0
    $ReleaseUnavailable = @($Findings -match '^(ReleaseSourceUnavailable|NoStableReleases|ReleasePaginationIncomplete|InvalidReleaseMetadata|InvalidStableTag)').Count -gt 0
    $Latest = @(
        foreach ($Group in $StableReleases | Group-Object ReleaseLine) {
            $Group.Group | Sort-Object { [version]$_.Version } -Descending | Select-Object -First 1
        }
    )
    foreach ($Line in @($DeclaredLines + $SupportedLifecycleLines | Sort-Object -Unique)) {
        if (!$ReleaseUnavailable -and $Line -notin $Latest.ReleaseLine) { $Findings.Add("MissingStableRelease|$Line") }
    }
    foreach ($Row in $LiveLifecycleRows) {
        if ($Row.StartDate -gt $AsOfPacificDate.ToString('yyyy-MM-dd') -and $Row.ReleaseLine -in $Latest.ReleaseLine) {
            $Findings.Add("FutureLifecycleStart|$($Row.ReleaseLine)|$($Row.StartDate)")
        }
    }
    $Lanes = @($TestMatrix.lanes | ForEach-Object { "$($_.platform)-$($_.architecture)" } | Sort-Object)
    if (($Lanes -join ',') -ne 'linux-x64,macos-x64,windows-x64' -or
        !$DeclaredLines.Count -or @($DeclaredLines | Sort-Object -Unique).Count -ne $DeclaredLines.Count -or
        $TestMatrix.PSObject.Properties.Name -contains 'candidateValidationPending') {
        throw 'Expected a canonical test matrix with unique profiles and three exact x64 lanes.'
    }

    $PatchUpdates = @(
        foreach ($MatrixProfile in $TestMatrix.profiles) {
            $ReleaseLine = '{0}.{1}' -f $MatrixProfile.powerShellMajor, $MatrixProfile.powerShellMinor
            $Pin = $MatrixProfile.powerShellVersion
            $Current = @($StableReleases | Where-Object Version -EQ $Pin)
            if ($Current.Count -ne 1 -or $Current[0].ReleaseLine -ne $ReleaseLine) {
                if (!$ReleaseUnavailable) { $Findings.Add("MissingOrAmbiguousPin|$Pin") }
            } else {
                $PinnedArchives = @(Get-DLLPickleReleaseArchive -Release $Current[0] -Matrix $TestMatrix -Pin $Pin)
                if (@($PinnedArchives | Where-Object { !$_.Complete }).Count) {
                    $Findings.Add("PinnedArchiveMismatch|$Pin")
                }
            }
            $NewestRelease = $Latest | Where-Object ReleaseLine -EQ $ReleaseLine
            if (!$NewestRelease) { continue }
            if (!$ReleaseUnavailable -and [version]$NewestRelease.Version -lt [version]$Pin) { $Findings.Add("RegressedRelease|$Pin") }
            if ([version]$NewestRelease.Version -le [version]$Pin) { continue }
            $ArchiveCandidates = @(Get-DLLPickleReleaseArchive -Release $NewestRelease -Matrix $TestMatrix -Pin $Pin)
            if (@($ArchiveCandidates | Where-Object { !$_.Complete }).Count) {
                $Findings.Add("IncompleteArchives|$($NewestRelease.Version)")
            }
            [PSCustomObject]@{
                ReleaseLine       = $ReleaseLine
                CurrentVersion    = [string]$MatrixProfile.powerShellVersion
                CandidateVersion  = $NewestRelease.Version.ToString()
                ReleaseUrl        = $NewestRelease.HtmlUrl
                Archives          = @($ArchiveCandidates)
                ChecksumsComplete = @($ArchiveCandidates | Where-Object { -not $_.Complete }).Count -eq 0
            }
        }
    )

    $NewLines = @(
        foreach ($Release in $Latest | Sort-Object { [version]$_.Version }) {
            $Line = $Release.ReleaseLine
            if ($Line -in $DeclaredLines) { continue }
            $Lifecycle = $LiveLifecycleRows | Where-Object ReleaseLine -EQ $Line
            if (!$Lifecycle -and $LifecycleUnavailable) { continue }
            if ($Lifecycle -and $Lifecycle.EndDate -lt $AsOfPacificDate.ToString('yyyy-MM-dd')) {
                $First = $StableReleases | Where-Object ReleaseLine -EQ $Line | Sort-Object PublishedAt | Select-Object -First 1
                $FirstUtc = ([datetimeoffset]$First.PublishedAt).UtcDateTime
                $FirstDate = [TimeZoneInfo]::ConvertTimeFromUtc($FirstUtc, $PacificTimeZone).ToString('yyyy-MM-dd')
                if ($ReleaseUnavailable -or $FirstDate -le $Lifecycle.EndDate) { continue }
                $Findings.Add("GaAfterLifecycleEnd|$Line|$FirstDate|$($Lifecycle.EndDate)")
            }
            if (!$Lifecycle) { $Findings.Add("GaWithoutLifecycle|$Line") }
            [pscustomobject]@{
                ReleaseLine = $Line
                LatestVersion = $Release.Version
                PublishedAtUtc = $Release.PublishedAt
                ReleaseUrl = $Release.HtmlUrl
                LifecycleEndDate = $Lifecycle.EndDate
                ProposedMapping  = [PSCustomObject]@{
                    DotNetMajor = $null
                    TargetFramework = $null
                    Status = 'pending checksum-verified runtime identity and maintainer support-contract review'
                }
                PackageSizeEstimate = 'not-run-pending-reviewed-mapping'
                BuildResults = 'not-run-pending-reviewed-mapping'
                InitialUpstreamConflictEvidence = 'not-run-pending-reviewed-mapping'
                RequiredDecision = 'Map PowerShell line to CLR/TFM, estimate artifact size, and collect initial profile-aware conflict evidence.'
            }
        }
    )

    $LifecycleRows = @(
        foreach ($MatrixProfile in @($TestMatrix.profiles)) {
            $ReleaseLine = '{0}.{1}' -f $MatrixProfile.powerShellMajor, $MatrixProfile.powerShellMinor
            $LiveLifecycle = @($LiveLifecycleRows | Where-Object ReleaseLine -EQ $ReleaseLine)
            if ($LiveLifecycle.Count -ne 1) {
                continue
            }
            $EndDate = [datetime]::ParseExact([string]$LiveLifecycle[0].EndDate, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
            $EndExclusivePacific = [datetime]::SpecifyKind($EndDate.Date.AddDays(1), [System.DateTimeKind]::Unspecified)
            $EndExclusiveUtc = [System.TimeZoneInfo]::ConvertTimeToUtc($EndExclusivePacific, $PacificTimeZone)
            $SupportState = Get-DLLPicklePowerShellSupportState -RuntimeProfile $MatrixProfile -LifecycleEndExclusiveUtc $EndExclusiveUtc -AsOfUtc $AsOfUtc -RetirementWarningDays ([int]$TestMatrix.retirementWarningDays)
            [PSCustomObject]@{
                ReleaseLine   = $ReleaseLine
                LifecycleEnd  = [string]$LiveLifecycle[0].EndDate
                MatrixLifecycleEnd = [string]$MatrixProfile.lifecycleEndDate
                DaysRemaining = $SupportState.DaysRemaining
                Status        = $SupportState.Status
                RetirementAction = $SupportState.RetirementAction
                RetirementDecisionRecorded = $SupportState.RetirementDecisionRecorded
                HoldoverEvidenceAgeDays = $SupportState.HoldoverEvidenceAgeDays
            }
        }
    )

    $IncompletePatchUpdates = @($PatchUpdates | Where-Object { -not $_.ChecksumsComplete })
    $LifecycleMissingLines = @($DeclaredLines | Where-Object { !$LifecycleUnavailable -and $_ -notin $LiveLifecycleRows.ReleaseLine })
    $LifecycleDateChanges = @($LifecycleRows | Where-Object { $_.LifecycleEnd -ne $_.MatrixLifecycleEnd })
    $UndeclaredSupportedLines = @($SupportedLifecycleLines | Where-Object { $_ -notin $DeclaredLines })
    $SupportContractReviewRequired =
        $Findings.Count -gt 0 -or
        $NewLines.Count -gt 0 -or
        $UndeclaredSupportedLines.Count -gt 0 -or
        $LifecycleDateChanges.Count -gt 0 -or
        $LifecycleMissingLines.Count -gt 0 -or
        @($LifecycleRows | Where-Object {
                ($_.Status -eq 'RetiringSoon' -and -not $_.RetirementDecisionRecorded) -or
                $_.Status -in @('Expired', 'HoldoverReviewDue')
            }).Count -gt 0
    $PatchCanonicalLines = @(
        foreach ($PatchUpdate in @($PatchUpdates | Sort-Object ReleaseLine)) {
            'patch|{0}|{1}|{2}' -f $PatchUpdate.ReleaseLine, $PatchUpdate.CurrentVersion, $PatchUpdate.CandidateVersion
            foreach ($Archive in @($PatchUpdate.Archives | Sort-Object Platform, Architecture)) {
                'archive|{0}|{1}|{2}|{3}|{4}' -f $PatchUpdate.CandidateVersion, $Archive.Platform, $Archive.Architecture, $Archive.FileName, $Archive.Sha256
            }
        }
    )
    $SupportContractCanonicalLines = @(
        $Findings
        foreach ($NewLine in @($NewLines | Sort-Object ReleaseLine)) {
            'new-line|{0}|{1}|{2}' -f $NewLine.ReleaseLine, $NewLine.LatestVersion, $NewLine.LifecycleEndDate
        }
        foreach ($LifecycleChange in @($LifecycleDateChanges | Sort-Object ReleaseLine)) {
            'lifecycle-date|{0}|{1}|{2}' -f $LifecycleChange.ReleaseLine, $LifecycleChange.MatrixLifecycleEnd, $LifecycleChange.LifecycleEnd
        }
        foreach ($MissingLine in @($LifecycleMissingLines | Sort-Object)) {
            'lifecycle-missing|{0}' -f $MissingLine
        }
        foreach ($UndeclaredLine in @($UndeclaredSupportedLines | Sort-Object)) {
            'undeclared-supported|{0}' -f $UndeclaredLine
        }
        foreach ($LifecycleState in @($LifecycleRows | Where-Object {
                    ($_.Status -eq 'RetiringSoon' -and -not $_.RetirementDecisionRecorded) -or
                    $_.Status -in @('Expired', 'HoldoverReviewDue')
                } | Sort-Object ReleaseLine)) {
            'lifecycle-state|{0}|{1}|{2}' -f $LifecycleState.ReleaseLine, $LifecycleState.Status, $LifecycleState.LifecycleEnd
        }
    )
    $PatchProposalFingerprint = Get-DLLPickleStableFingerprint -CanonicalLine $PatchCanonicalLines
    $SupportContractFingerprint = Get-DLLPickleStableFingerprint -CanonicalLine $SupportContractCanonicalLines
    [PSCustomObject]@{
        SchemaVersion                 = 2
        MatrixSha256                  = (Get-FileHash -LiteralPath $TestMatrixPath -Algorithm SHA256).Hash
        Observations                  = $Observations
        Findings                      = @($Findings | Sort-Object -Unique)
        GeneratedAtUtc                = $AsOfUtc
        ReleaseSource                 = 'https://api.github.com/repos/PowerShell/PowerShell/releases'
        LifecycleSource               = [string]$TestMatrix.lifecycleSourceUrl
        PatchUpdates                  = @($PatchUpdates)
        NewLines                      = @($NewLines)
        Lifecycle                     = @($LifecycleRows)
        LifecycleDateChanges          = @($LifecycleDateChanges)
        LifecycleMissingLines         = @($LifecycleMissingLines)
        UndeclaredSupportedLines      = @($UndeclaredSupportedLines)
        PatchProposalFingerprint      = $PatchProposalFingerprint
        PatchProposalMarker           = '<!-- dllpickle-finding-fingerprint:{0} -->' -f $PatchProposalFingerprint
        SupportContractFingerprint    = $SupportContractFingerprint
        SupportContractMarker         = '<!-- dllpickle-finding-fingerprint:{0} -->' -f $SupportContractFingerprint
        MatrixOnlyUpdateAvailable     = $PatchUpdates.Count -gt 0 -and $IncompletePatchUpdates.Count -eq 0 -and -not $SupportContractReviewRequired
        SupportContractReviewRequired = $SupportContractReviewRequired
        ProposalPublishingStatus      = 'pending-workflow-publication'
    }
}

function Assert-DLLPickleSupportReport {
    <#
    .SYNOPSIS
        Validate same-run observations and reproduce the entire decision before consuming it.
    #>
    param($Report, [string]$TestMatrixPath, [datetime]$AsOfUtc, [switch]$AllowPatch)

    $InputData = $Report.Observations
    if ($Report.SchemaVersion -ne 2 -or !$InputData.AsOfUtc -or
        $InputData.SourceMode -isnot [string] -or $InputData.SourceMode -cne 'Live' -or $InputData.Issues -isnot [array] -or
        $InputData.Releases -isnot [array] -or $InputData.LifecycleRows -isnot [array]) {
        throw 'Expected schema 2 live discovery evidence with independent release and lifecycle coverage.'
    }
    $Observed = ConvertTo-DLLPickleReleaseUtc $InputData.AsOfUtc
    $Age = ($AsOfUtc.ToUniversalTime() - $Observed).TotalDays
    $Matrix = Get-Content -LiteralPath $TestMatrixPath -Raw | ConvertFrom-Json
    if ($Age -lt 0 -or $Age -gt $Matrix.evidenceFreshnessDays) { throw 'Future or stale support-update observations.' }
    foreach ($Release in $InputData.Releases) {
        if ($Release.Version -isnot [string] -or $Release.ReleaseLine -isnot [string] -or $Release.Version -notmatch '^\d+\.\d+\.\d+$' -or ([version]$Release.Version).ToString(2) -ne $Release.ReleaseLine -or
            !$Release.PublishedAt -or (ConvertTo-DLLPickleReleaseUtc $Release.PublishedAt) -gt $Observed) {
            throw 'Invalid release observation.'
        }
    }
    foreach ($Row in $InputData.LifecycleRows) {
        if ($Row.ReleaseLine -isnot [string] -or $Row.StartDate -isnot [string] -or $Row.EndDate -isnot [string] -or
            $Row.ReleaseLine -notmatch '^\d+\.\d+$' -or $Row.StartDate -notmatch '^\d{4}-\d\d-\d\d$' -or
            $Row.EndDate -notmatch '^\d{4}-\d\d-\d\d$' -or [datetime]$Row.StartDate -gt [datetime]$Row.EndDate) {
            throw 'Invalid lifecycle observation.'
        }
    }
    $Expected = Get-DLLPickleSupportReport -Observations $InputData -TestMatrixPath $TestMatrixPath
    if (($Expected | ConvertTo-Json -Depth 30 -Compress) -cne ($Report | ConvertTo-Json -Depth 30 -Compress)) {
        throw 'Support report no longer matches its observations or source matrix.'
    }
    # Verification can cross a Pacific lifecycle boundary or the independent
    # holdover freshness limit after discovery, even within a single job.
    $CurrentInputs = $InputData.PSObject.Copy()
    $CurrentInputs.AsOfUtc = $AsOfUtc.ToUniversalTime()
    $Current = Get-DLLPickleSupportReport -Observations $CurrentInputs -TestMatrixPath $TestMatrixPath
    if ($Current.SupportContractReviewRequired -or $Expected.SupportContractReviewRequired -or (!$AllowPatch -and $Expected.PatchUpdates.Count)) {
        throw 'Support evidence requires review or servicing before use.'
    }
}
