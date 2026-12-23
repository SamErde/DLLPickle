<#
.SYNOPSIS
Builds a validated exact-patch matrix proposal from support-update discovery evidence.

.DESCRIPTION
Use a current live patch-only report. -PrepareCandidate writes a pending matrix
for archive verification only. Updated lines have no verified .NET patch yet.

To finalize, pass the same report and original matrix with -RuntimeIdentityPath.
Supply one DirectArchive identity per profile and lane, including unchanged lines
(currently three PowerShell versions across Windows, Linux and macOS x64, nine
receipts even for one patch). Each must match the exact candidate bytes
(CandidateSha256), official archive digest (ArchiveSha256), PowerShell version,
platform, architecture, TFM and CLR major. All lanes for a version must agree on
the .NET patch and preserve any existing pin. The result is a review proposal.

This command only writes local files. It never commits, pushes, opens a pull request,
or modifies an issue.
#>

[CmdletBinding(DefaultParameterSetName = 'Finalize')]
[OutputType([pscustomobject])]
param (
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$TestMatrixPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'build/powershell-test-matrix.json'),

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$UpdateReportPath,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,

    [Parameter(Mandatory, ParameterSetName = 'Prepare')]
    [switch]$PrepareCandidate,

    [Parameter(Mandatory, ParameterSetName = 'Finalize')]
    [ValidateNotNullOrEmpty()]
    [string[]]$RuntimeIdentityPath,

    [Parameter()]
    [datetime]$VerifiedAtUtc = [datetime]::UtcNow
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DLLPickle.PowerShellSupportPolicy.ps1')
. (Join-Path $PSScriptRoot 'DLLPickle.PowerShellSupportReport.ps1')
$IsPreparation = $PrepareCandidate.IsPresent
foreach ($Path in @($TestMatrixPath, $UpdateReportPath)) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Required PowerShell matrix update input was not found: $Path"
    }
}

$Matrix = Get-Content -LiteralPath $TestMatrixPath -Raw | ConvertFrom-Json -ErrorAction Stop
$Report = Get-Content -LiteralPath $UpdateReportPath -Raw | ConvertFrom-Json -ErrorAction Stop
Assert-DLLPickleSupportReport -Report $Report -TestMatrixPath $TestMatrixPath -AsOfUtc $VerifiedAtUtc -AllowPatch
$PatchUpdates = @($Report.PatchUpdates)
if ($PatchUpdates.Count -eq 0) {
    throw 'The support-update report contains no servicing patch proposal.'
}
if (-not $Report.MatrixOnlyUpdateAvailable -or $Report.SupportContractReviewRequired) {
    throw 'A patch-only matrix proposal cannot include a new or retiring support line.'
}
if (@($PatchUpdates | Where-Object { -not $_.ChecksumsComplete }).Count -gt 0) {
    throw 'Every proposed official archive must have a complete SHA-256 digest.'
}

$IdentityRecords = @()
if (-not $IsPreparation) {
    $IdentityFiles = @(
        foreach ($IdentityPath in $RuntimeIdentityPath) {
            if (Test-Path -LiteralPath $IdentityPath -PathType Container) {
                Get-ChildItem -LiteralPath $IdentityPath -File -Filter '*.json' -Recurse
            } elseif (Test-Path -LiteralPath $IdentityPath -PathType Leaf) {
                Get-Item -LiteralPath $IdentityPath
            } else {
                throw "Runtime identity input was not found: $IdentityPath"
            }
        }
    )
    foreach ($IdentityFile in $IdentityFiles) {
        $Identity = Get-Content -LiteralPath $IdentityFile.FullName -Raw | ConvertFrom-Json -NoEnumerate -ErrorAction Stop
        $RequiredIdentityProperties = @('PowerShellVersion', 'DotNetVersion', 'Platform', 'Architecture', 'DotNetMajor', 'TargetFramework', 'Provider', 'ArchiveSha256', 'CandidateSha256')
        $MissingIdentityProperties = @($RequiredIdentityProperties | Where-Object {
                $Identity.PSObject.Properties.Name -notcontains $_ -or
                [string]::IsNullOrWhiteSpace([string]$Identity.$_)
            })
        if ($MissingIdentityProperties.Count -gt 0) {
            throw "Runtime identity file '$($IdentityFile.FullName)' is missing required value(s): $($MissingIdentityProperties -join ', ')."
        }
        if ($Identity -isnot [pscustomobject] -or $Identity -is [array] -or
            ($Identity.DotNetMajor -isnot [long] -and $Identity.DotNetMajor -isnot [int])) {
            throw 'Expected one runtime identity with an integer CLR major per file.'
        }
        foreach ($Field in $RequiredIdentityProperties) {
            if ($Field -ne 'DotNetMajor' -and $Identity.$Field -isnot [string]) {
                throw "Expected a scalar string for runtime identity field $Field."
            }
        }
        if ($Identity.CandidateSha256 -notmatch '^[a-f0-9]{64}$' -or $Identity.ArchiveSha256 -notmatch '^[a-f0-9]{64}$') {
            throw 'Malformed runtime identity SHA-256 digest.'
        }
        $IdentityRecords += $Identity
    }
}

$UpdatedLines = [System.Collections.Generic.List[object]]::new()
foreach ($PatchUpdate in $PatchUpdates) {
    $CurrentVersion = [string]$PatchUpdate.CurrentVersion
    $CandidateVersion = [string]$PatchUpdate.CandidateVersion
    $MatrixProfile = @($Matrix.profiles | Where-Object powerShellVersion -EQ $CurrentVersion)
    if ($MatrixProfile.Count -ne 1) {
        throw "The current matrix does not contain exactly one profile for PowerShell $CurrentVersion."
    }

    $CandidateArchives = @($PatchUpdate.Archives)
    if ($CandidateArchives.Count -ne @($Matrix.lanes).Count) {
        throw "PowerShell $CandidateVersion does not have one official archive for every declared lane."
    }
    foreach ($Lane in @($Matrix.lanes)) {
        $CandidateArchive = @($CandidateArchives | Where-Object {
                $_.Platform -eq $Lane.platform -and $_.Architecture -eq $Lane.architecture
            })
        if ($CandidateArchive.Count -ne 1 -or -not $CandidateArchive[0].Complete) {
            throw "PowerShell $CandidateVersion lacks one complete official archive for $($Lane.platform)/$($Lane.architecture)."
        }
        $ExistingArchive = @($Matrix.archiveAssets | Where-Object {
                $_.powerShellVersion -eq $CurrentVersion -and
                $_.platform -eq $Lane.platform -and
                $_.architecture -eq $Lane.architecture
            })
        if ($ExistingArchive.Count -ne 1) {
            throw "The current matrix lacks one archive row for PowerShell $CurrentVersion on $($Lane.platform)/$($Lane.architecture)."
        }
        $ExistingArchive[0].powerShellVersion = $CandidateVersion
        $ExistingArchive[0].fileName = [string]$CandidateArchive[0].FileName
        $ExistingArchive[0].sha256 = ([string]$CandidateArchive[0].Sha256).ToLowerInvariant()
        $ExistingArchive[0].downloadUrl = [string]$CandidateArchive[0].DownloadUrl
    }

    $MatrixProfile[0].powerShellVersion = $CandidateVersion
    $MatrixProfile[0].dotnetRuntimeVersion = $null
    $UpdatedLines.Add([PSCustomObject]@{
            ReleaseLine = [string]$PatchUpdate.ReleaseLine
            CurrentVersion = $CurrentVersion
            CandidateVersion = $CandidateVersion
            DotNetRuntimeVersion = 'pending-runtime-identity'
            RuntimeIdentityStatus = 'pending-all-lanes'
        })
}

$Matrix | Add-Member -NotePropertyName candidateValidationPending -NotePropertyValue $true
# Hash exactly the bytes written at preparation, regardless of the host's newline.
$CandidateJson = ($Matrix | ConvertTo-Json -Depth 30).ReplaceLineEndings([string][char]10) + [char]10
$CandidateBytes = [Text.Encoding]::UTF8.GetBytes($CandidateJson)
if (!$IsPreparation) {
    $CandidateHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($CandidateBytes))
    if ($IdentityRecords.Count -ne ($Matrix.profiles.Count * $Matrix.lanes.Count)) {
        throw 'Finalization requires exactly one runtime identity for every profile and lane.'
    }
    foreach ($RuntimeProfile in $Matrix.profiles) {
        $Version = $RuntimeProfile.powerShellVersion
        $RuntimeVersions = foreach ($Lane in $Matrix.lanes) {
            $Rows = @($IdentityRecords | Where-Object {
                    $_.PowerShellVersion -eq $Version -and $_.Platform -eq $Lane.platform -and $_.Architecture -eq $Lane.architecture
                })
            $Archive = @($Matrix.archiveAssets | Where-Object {
                    $_.powerShellVersion -eq $Version -and $_.platform -eq $Lane.platform -and $_.architecture -eq $Lane.architecture
                })
            $Row = $Rows[0]
            if ($Rows.Count -ne 1 -or $Archive.Count -ne 1 -or $Row.Provider -ne 'DirectArchive' -or
                $Row.CandidateSha256 -ne $CandidateHash -or $Row.ArchiveSha256 -ne $Archive[0].sha256 -or
                $Row.TargetFramework -ne $RuntimeProfile.targetFramework -or $Row.DotNetMajor -ne $RuntimeProfile.dotnetMajor -or
                $Row.DotNetVersion -notmatch '^\d+\.\d+\.\d+$' -or ([version]$Row.DotNetVersion).Major -ne $RuntimeProfile.dotnetMajor -or
                ($RuntimeProfile.dotnetRuntimeVersion -and $Row.DotNetVersion -ne $RuntimeProfile.dotnetRuntimeVersion)) {
                throw "Missing, duplicate or mismatched runtime identity for $Version on $($Lane.platform)/$($Lane.architecture)."
            }
            $Row.DotNetVersion
        }
        if (@($RuntimeVersions | Sort-Object -Unique).Count -ne 1) {
            throw "PowerShell $Version archives disagree on the bundled .NET runtime."
        }
        $Update = $UpdatedLines | Where-Object CandidateVersion -EQ $Version
        if ($Update) {
            $RuntimeProfile.dotnetRuntimeVersion = $RuntimeVersions[0]
            $Update.DotNetRuntimeVersion = $RuntimeVersions[0]
            $Update.RuntimeIdentityStatus = 'verified-all-lanes'
        }
    }
    $VerifiedTimestamp = $VerifiedAtUtc.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    $Matrix | Add-Member -NotePropertyName lastVerifiedUtc -NotePropertyValue $VerifiedTimestamp -Force
    if ($Matrix.PSObject.Properties.Name -contains 'candidateValidationPending') {
        $Matrix.PSObject.Properties.Remove('candidateValidationPending')
    }
}

$OutputDirectory = Split-Path -Path $OutputPath -Parent
if ($OutputDirectory -and -not (Test-Path -LiteralPath $OutputDirectory -PathType Container)) {
    $null = New-Item -Path $OutputDirectory -ItemType Directory -Force
}
if ($IsPreparation) {
    [IO.File]::WriteAllBytes($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath), $CandidateBytes)
} else {
    $Matrix | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $OutputPath -Encoding UTF8
}

[PSCustomObject]@{
    Mode = if ($IsPreparation) { 'CandidatePreparation' } else { 'VerifiedProposal' }
    OutputPath = (Resolve-Path -LiteralPath $OutputPath).Path
    UpdatedLines = @($UpdatedLines)
}
