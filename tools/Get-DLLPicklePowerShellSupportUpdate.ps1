<#
.SYNOPSIS
    Discovers PowerShell servicing and support-contract update candidates.

.DESCRIPTION
    Compares the canonical exact test matrix with stable releases from the official
    PowerShell GitHub repository. Patch candidates include the required platform
    archives and GitHub-published SHA-256 digests when available. New GA minor lines,
    approaching retirement, and expired lines are reported separately. The tool is
    read-only; publishing a proposal is a distinct workflow action. Stable patch and
    support-contract fingerprints allow that workflow to suppress duplicate PRs,
    issues, and comments without using timestamps as publication identities.

.PARAMETER ReleaseDataPath
    Optional JSON fixture or captured GitHub releases response. When omitted, query
    the official PowerShell/PowerShell releases API.

.PARAMETER LifecycleDataPath
    Optional captured Microsoft Lifecycle HTML fixture. When omitted, query the
    official Microsoft PowerShell lifecycle page.

.PARAMETER RequireCurrent
    Write the report to OutputPath before throwing on newer patches, incomplete
    checksums, new GA or undeclared supported lines, missing or changed lifecycle
    entries, expired lines, overdue holdover reviews, any finding or required
    support-contract review. Unavailable or incomplete sources require review.
    Consult Observations and Findings. Missing observations cannot establish
    expiry, absence of a release or eligibility for a matrix-only update.
#>

[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$TestMatrixPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'build/powershell-test-matrix.json'),

    [Parameter()]
    [string]$ReleaseDataPath,

    [Parameter()]
    [string]$LifecycleDataPath,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'artifacts/lifecycle/powershell-support-update.json'),

    [Parameter()]
    [datetime]$AsOfUtc = [datetime]::UtcNow,

    [Parameter()]
    [switch]$RequireCurrent
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DLLPickle.PowerShellSupportPolicy.ps1')

. (Join-Path $PSScriptRoot 'DLLPickle.PowerShellSupportReport.ps1')

function Invoke-DLLPickleHttpOperation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [scriptblock]$Operation,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Description,

        [Parameter()]
        [ValidateRange(1, 10)]
        [int]$MaximumAttempts = 3
    )

    for ($Attempt = 1; $Attempt -le $MaximumAttempts; $Attempt++) {
        try {
            & $Operation
            return
        } catch {
            $ResponseProperty = $_.Exception.PSObject.Properties['Response']
            $StatusCode = if ($null -ne $ResponseProperty -and $null -ne $ResponseProperty.Value) {
                $StatusProperty = $ResponseProperty.Value.PSObject.Properties['StatusCode']
                if ($null -ne $StatusProperty) { [int]$StatusProperty.Value } else { $null }
            } else {
                $null
            }
            $Transient = $null -eq $StatusCode -or
                $StatusCode -in @(403, 408, 425, 429) -or
                $StatusCode -ge 500
            if (-not $Transient -or $Attempt -eq $MaximumAttempts) {
                throw
            }

            $DelaySeconds = [Math]::Min([Math]::Pow(2, $Attempt), 8)
            Write-Warning "$Description failed on attempt $Attempt of $MaximumAttempts; retrying in $DelaySeconds seconds."
            Start-Sleep -Seconds $DelaySeconds
        }
    }
}

if (-not (Test-Path -LiteralPath $TestMatrixPath -PathType Leaf)) {
    throw "PowerShell test matrix was not found: $TestMatrixPath"
}

$TestMatrix = Get-Content -LiteralPath $TestMatrixPath -Raw | ConvertFrom-Json -ErrorAction Stop
$Issues = [System.Collections.Generic.List[string]]::new()
$ReleaseData = [System.Collections.Generic.List[object]]::new()
$ReleaseSource = 'https://api.github.com/repos/PowerShell/PowerShell/releases'
try {
    if ($ReleaseDataPath) {
        $ReleaseData.AddRange([object[]]@(Get-Content -LiteralPath $ReleaseDataPath -Raw | ConvertFrom-Json))
    } else {
        $Headers = @{
            Accept = 'application/vnd.github+json'
            'X-GitHub-Api-Version' = '2022-11-28'
            'User-Agent' = 'DLLPickle-support-policy'
        }
        if ($env:GH_TOKEN) { $Headers.Authorization = "Bearer $env:GH_TOKEN" }
        # Always construct the next URL here. Never forward authorization to a Link target.
        for ($Page = 1; $Page -le 20; $Page++) {
            $Response = Invoke-DLLPickleHttpOperation -Description 'PowerShell release discovery' -Operation {
                Invoke-WebRequest -Uri "${ReleaseSource}?per_page=100&page=$Page" -Headers $Headers -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
            }
            $Batch = $Response.Content | ConvertFrom-Json -NoEnumerate -ErrorAction Stop
            if ($Batch -isnot [array]) { throw 'Expected an array of release records.' }
            $ReleaseData.AddRange([object[]]$Batch)
            $HasNext = ($Response.Headers.Link -join ',') -match 'rel\s*=\s*"?next\b'
            if (!$HasNext -and $Batch.Count -lt 100) { break }
            if ($Page -eq 20) { $Issues.Add('ReleasePaginationIncomplete') }
        }
    }
} catch {
    $Issues.Add('ReleaseSourceUnavailable')
}

$StableReleases = @(
    foreach ($Release in $ReleaseData) {
        if ($Release.draft -isnot [bool] -or $Release.prerelease -isnot [bool] -or $Release.tag_name -isnot [string] -or !$Release.tag_name) {
            $Issues.Add('InvalidReleaseMetadata')
            continue
        }
        if ($Release.draft -or $Release.prerelease) { continue }
        if ($Release.tag_name -match '^v[0-6]\.') { continue }
        if ($Release.tag_name -cnotmatch '^v(\d+\.\d+\.\d+)$') {
            $Issues.Add('InvalidStableTag')
            continue
        }
        try {
            $Version = [version]$Matches[1]
            if ($Version.Major -lt 7) { continue }
            $Line = $Version.ToString(2)
            $Published = ConvertTo-DLLPickleReleaseUtc $Release.published_at
            if ($Published -gt $AsOfUtc.ToUniversalTime()) { continue }
            $Assets = @(
                foreach ($Asset in $Release.assets) {
                    if ($Asset.name -match '-(win|linux|osx)-x64\.(zip|tar\.gz)$') {
                        [pscustomobject]@{ name = $Asset.name; digest = $Asset.digest; browser_download_url = $Asset.browser_download_url }
                    }
                }
            )
            [pscustomobject]@{
                Version = $Version.ToString()
                ReleaseLine = $Line
                PublishedAt = $Published
                HtmlUrl = "https://github.com/PowerShell/PowerShell/releases/tag/v$Version"
                Assets = $Assets
            }
        } catch {
            $Issues.Add('InvalidReleaseMetadata')
        }
    }
)
if (!$StableReleases.Count) { $Issues.Add('NoStableReleases') }

$LifecycleContent = ''
try {
    $LifecycleContent = if ($LifecycleDataPath) {
        Get-Content -LiteralPath $LifecycleDataPath -Raw
    } else {
        (Invoke-DLLPickleHttpOperation -Description 'Microsoft PowerShell lifecycle discovery' -Operation {
            Invoke-WebRequest -Uri ([string]$TestMatrix.lifecycleSourceUrl) -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
        }).Content
    }
} catch {
    $Issues.Add('LifecycleSourceUnavailable')
}
$PacificTimeZone = try {
    [System.TimeZoneInfo]::FindSystemTimeZoneById('America/Los_Angeles')
} catch {
    [System.TimeZoneInfo]::FindSystemTimeZoneById('Pacific Standard Time')
}
$LiveLifecycleRows = @(
    foreach ($TableRow in [regex]::Matches($LifecycleContent, '(?is)<tr[^>]*>(?<content>.*?)</tr>')) {
        $VersionMatch = [regex]::Match($TableRow.Groups['content'].Value, '(?is)<td[^>]*>\s*PowerShell\s+(?<line>\d+\.\d+)(?:\s*\((?:LTS|STS)\))?\s*</td>')
        $DateMatches = [regex]::Matches($TableRow.Groups['content'].Value, '(?is)<local-time[^>]*\sdatetime="(?<date>[^"]+)"')
        if (!$VersionMatch.Success) {
            if ($TableRow.Value -match '(?i)PowerShell\s+\d+\.') { $Issues.Add('MalformedLifecycleRow') }
            continue
        }
        $Line = $VersionMatch.Groups['line'].Value
        try {
            if ([version]$Line -lt [version]'7.0') { continue }
            if ($DateMatches.Count -ne 2) { throw 'Expected two dates.' }
            $Dates = foreach ($MatchDate in $DateMatches) {
                $Utc = [datetime]::ParseExact($MatchDate.Groups['date'].Value, 'M/d/yyyy h:mm:ss tt', [cultureinfo]::InvariantCulture, 'AssumeUniversal,AdjustToUniversal')
                [TimeZoneInfo]::ConvertTimeFromUtc($Utc, $PacificTimeZone).ToString('yyyy-MM-dd')
            }
            if ($Dates[1] -lt $Dates[0]) { throw 'Inverted lifecycle.' }
            [pscustomobject]@{ ReleaseLine = $Line; StartDate = $Dates[0]; EndDate = $Dates[1] }
        } catch {
            $Issues.Add("MalformedLifecycleRow|$Line")
        }
    }
)
if (!$LiveLifecycleRows.Count) { $Issues.Add('NoLifecycleRows') }

$Observations = [pscustomobject]@{
    AsOfUtc = $AsOfUtc.ToUniversalTime()
    SourceMode = if ($ReleaseDataPath -or $LifecycleDataPath) { 'Fixture' } else { 'Live' }
    Releases = $StableReleases
    LifecycleRows = $LiveLifecycleRows
    Issues = @($Issues | Sort-Object -Unique)
}
$Report = Get-DLLPickleSupportReport -Observations $Observations -TestMatrixPath $TestMatrixPath
$OutputDirectory = Split-Path -Path $OutputPath -Parent
if ($OutputDirectory -and -not (Test-Path -LiteralPath $OutputDirectory -PathType Container)) {
    $null = New-Item -Path $OutputDirectory -ItemType Directory -Force
}
$Report | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $OutputPath -Encoding UTF8

if ($RequireCurrent.IsPresent) {
    $LifecycleRows = $Report.Lifecycle
    $IncompletePatchUpdates = @($Report.PatchUpdates | Where-Object { !$_.ChecksumsComplete })
    $Violations = [System.Collections.Generic.List[string]]::new()
    if ($Report.PatchUpdates.Count -gt 0) { $Violations.Add("newer servicing patches: $($Report.PatchUpdates.CandidateVersion -join ', ')") }
    if ($Report.NewLines.Count -gt 0) { $Violations.Add("new GA PowerShell lines: $($Report.NewLines.ReleaseLine -join ', ')") }
    if ($Report.UndeclaredSupportedLines.Count -gt 0) { $Violations.Add("undeclared Microsoft-supported lines: $($Report.UndeclaredSupportedLines -join ', ')") }
    if ($Report.LifecycleDateChanges.Count -gt 0) { $Violations.Add("lifecycle date changes: $($Report.LifecycleDateChanges.ReleaseLine -join ', ')") }
    if ($Report.LifecycleMissingLines.Count -gt 0) { $Violations.Add("declared lines missing from lifecycle data: $($Report.LifecycleMissingLines -join ', ')") }
    $ExpiredLines = @($LifecycleRows | Where-Object Status -EQ 'Expired')
    if ($ExpiredLines.Count -gt 0) { $Violations.Add("expired lines: $($ExpiredLines.ReleaseLine -join ', ')") }
    $HoldoverReviewDueLines = @($LifecycleRows | Where-Object Status -EQ 'HoldoverReviewDue')
    if ($HoldoverReviewDueLines.Count -gt 0) { $Violations.Add("hosted-service holdover review due: $($HoldoverReviewDueLines.ReleaseLine -join ', ')") }
    if ($IncompletePatchUpdates.Count -gt 0) { $Violations.Add('candidate patch assets lack a complete official checksum set') }
    foreach ($Finding in $Report.Findings) { $Violations.Add($Finding) }
    if ($Report.SupportContractReviewRequired) { $Violations.Add('support-contract review required') }
    if ($Violations.Count -gt 0) {
        throw "PowerShell support matrix is not release-current: $($Violations -join '; ')."
    }
}

$Report
