[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$TestPath,

    [Parameter(Mandatory)]
    [string]$SummaryPath,

    [Parameter(Mandatory)]
    [string]$TestResultPath,

    [string]$CoverageSourcePathsJson,

    [string]$CodeCoverageOutputPath,

    [ValidateSet('JaCoCo', 'CoverageGutters')]
    [string]$CodeCoverageOutputFormat = 'JaCoCo',

    [int]$CoveragePercentTarget = 0,

    [string]$TestResultFormat = 'NUnitXML',

    [Parameter(Mandatory)]
    [version]$RequiredPesterVersion,

    [switch]$EnableCodeCoverage,

    [switch]$ExcludeLiveRepro,

    [guid]$RunId = [guid]::NewGuid()
)

$ErrorActionPreference = 'Stop'

# A previous run's report must never stand in for a failed export.
$TemporaryReport = "$TestResultPath.$([guid]::NewGuid()).xml"
try {
    $PesterModule = Get-Module Pester -ListAvailable |
        Where-Object Version -EQ $RequiredPesterVersion |
        Select-Object -First 1

    if (-not $PesterModule) {
        throw "Required Pester version $RequiredPesterVersion was not found."
    }

    # This script is intentionally executed by a fresh pwsh process. Importing the
    # selected module by path avoids PowerShell resolving a second installed copy.
    Import-Module -Name $PesterModule.Path -ErrorAction Stop

    $PesterConfiguration = New-PesterConfiguration
    $PesterConfiguration.Run.Path = $TestPath
    $PesterConfiguration.Run.PassThru = $true
    $PesterConfiguration.Run.Exit = $false
    $PesterConfiguration.Output.Verbosity = 'Detailed'
    $PesterConfiguration.TestResult.Enabled = $true
    $PesterConfiguration.TestResult.OutputPath = $TemporaryReport
    $PesterConfiguration.TestResult.OutputFormat = $TestResultFormat

    if ($EnableCodeCoverage) {
        $CoverageSourcePath = @($CoverageSourcePathsJson | ConvertFrom-Json)
        $PesterConfiguration.CodeCoverage.Enabled = $true
        $PesterConfiguration.CodeCoverage.Path = $CoverageSourcePath
        $PesterConfiguration.CodeCoverage.CoveragePercentTarget = $CoveragePercentTarget
        $PesterConfiguration.CodeCoverage.OutputPath = $CodeCoverageOutputPath
        $PesterConfiguration.CodeCoverage.OutputFormat = $CodeCoverageOutputFormat
    }

    if ($ExcludeLiveRepro) {
        $PesterConfiguration.Filter.ExcludeTag = @('LiveRepro')
        Write-Host 'Excluding LiveRepro tests. Set DLLPICKLE_RUN_LIVE_REPRO=1 to include them.'
    }

    # Pester 5.7.1 Find-File filters multi-item matches but accepts a single named script.
    $Items = if ([WildcardPattern]::ContainsWildcardCharacters($TestPath) -and -not (Test-Path -Path $TestPath)) {
        # Pester searches below an unmatched pattern. A missing literal must still fail.
        Get-ChildItem -Path $TestPath -Recurse -File -Filter '*.Tests.ps1'
    } else {
        Get-Item -Path $TestPath
    }
    $Files = @(foreach ($Item in $Items) {
            if ($Item.PSIsContainer) {
                Get-ChildItem -LiteralPath $Item.FullName -File -Recurse -Filter '*.Tests.ps1'
            } elseif (@($Items).Count -eq 1 -or $Item.Name -like '*.Tests.ps1') {
                $Item
            }
        })
    $TestResults = Invoke-Pester -Configuration $PesterConfiguration
    if ($TestResults -isnot [Pester.Run]) {
        throw 'Pester did not return a single run.'
    }

    # Pester 5 counts discovery and setup/teardown failures separately from failed tests.
    $FailedTests = @($TestResults.Tests | Where-Object Result -EQ Failed)
    $Unexpected = @($TestResults.Tests | Where-Object {
            # LiveRepro is the only configured filter. It can be inherited from a parent block.
            if ($_.Result -eq 'NotRun' -and $ExcludeLiveRepro -and -not $_.ShouldRun) { return $false }
            # This existing fallback probe is conditional on the child runtime's assemblies.
            if ($_.Result -eq 'Skipped' -and -not $_.Skip -and
                (Split-Path $_.ScriptBlock.File -Leaf) -ceq 'Import-DPLibrary.Tests.ps1' -and
                $_.ExpandedPath -ceq ('Import-DPLibrary.Dependency graph helper behavior.' +
                    'inspects dependency references without executing module initializers when MetadataLoadContext is unavailable') -and
                $_.ErrorRecord.Count -eq 1 -and $_.ErrorRecord[0].FullyQualifiedErrorId -eq 'PesterTestSkipped' -and
                $_.ErrorRecord[0].Exception.Message -ceq ('is skipped, because MetadataLoadContext is available in the isolated child process, ' +
                    'so the metadata-only fallback path is not exercised.')) { return $false }
            # The existing Linux ACL fixture reports ENOTSUP as an explicit runtime capability skip.
            if ($IsLinux -and [IO.File]::Exists('/usr/bin/python3') -and $_.Result -eq 'Skipped' -and -not $_.Skip -and
                (Split-Path $_.ScriptBlock.File -Leaf) -ceq 'DPConfig.Persistence.Tests.ps1' -and
                $_.ExpandedPath -ceq ('DLLPickle preferences on disk.' +
                    'preserves a named ACL without granting access to the owning group') -and
                $_.ErrorRecord.Count -eq 1 -and $_.ErrorRecord[0].FullyQualifiedErrorId -ceq 'PesterTestSkipped' -and
                $_.ErrorRecord[0].Exception.Message -ceq 'is skipped, because TestDrive does not support POSIX ACLs.') { return $false }
            -not $_.Executed -or $_.Result -ne 'Passed'
        })
    $Discovered = $TestResults.Tests.ScriptBlock.File
    $Missing = @($Files.FullName | Where-Object { $_ -cnotin $Discovered })
    $Passed = $TestResults.Executed -and $TestResults.Result -eq 'Passed' -and
        $TestResults.FailedCount -eq 0 -and $TestResults.FailedContainersCount -eq 0 -and
        $TestResults.FailedBlocksCount -eq 0 -and $TestResults.InconclusiveCount -eq 0 -and
        $TestResults.PassedCount -gt 0 -and $TestResults.TotalCount -eq $TestResults.Tests.Count -and
        $Unexpected.Count -eq 0 -and $Files.Count -gt 0 -and $Missing.Count -eq 0

    Copy-Item -LiteralPath $TemporaryReport -Destination $TestResultPath -Force
    if ($TestResultFormat -eq 'NUnitXML' -and $Passed) {
        # Compare file suites and case identities, including parameterized names and duplicate cases.
        [xml]$Report = Get-Content -LiteralPath $TestResultPath -Raw
        $Expected = ConvertTo-NUnitReport -Result $TestResults
        if ($Report.DocumentElement.LocalName -ne 'test-results' -or
            $Report.DocumentElement.total -ne [string]($TestResults.TotalCount - $TestResults.NotRunCount) -or
            $Report.DocumentElement.failures -ne '0' -or $Report.DocumentElement.errors -ne '0' -or
            $Report.DocumentElement.'not-run' -ne [string]$TestResults.NotRunCount -or
            $Report.DocumentElement.skipped -ne [string]$TestResults.SkippedCount -or
            $Report.SelectNodes('//test-case').Count -ne $TestResults.PassedCount + $TestResults.SkippedCount -or
            $Report.DocumentElement.'test-suite'.OuterXml -cne $Expected.DocumentElement.'test-suite'.OuterXml) {
            throw 'NUnit test report does not match this Pester run.'
        }
    }

    if ($EnableCodeCoverage -and ($null -eq $TestResults.CodeCoverage.CommandsExecutedCount -or
            $null -eq $TestResults.CodeCoverage.CommandsAnalyzedCount)) {
        throw 'Pester did not return coverage counters.'
    }
    $CommandsExecutedCount = [int]$TestResults.CodeCoverage.CommandsExecutedCount
    $CommandsAnalyzedCount = [int]$TestResults.CodeCoverage.CommandsAnalyzedCount
    $MissedCommands = @($TestResults.CodeCoverage.MissedCommands | Where-Object { $_ })

    $Summary = [ordered]@{
        RunId = $RunId.ToString()
        Result = if ($Passed) { 'Passed' } else { 'Failed' }
        PesterResult = $TestResults.Result
        PassedCount = $TestResults.PassedCount
        FailedCount = $TestResults.FailedCount
        FailedContainersCount = $TestResults.FailedContainersCount
        FailedBlocksCount = $TestResults.FailedBlocksCount
        SkippedCount = $TestResults.SkippedCount
        NotRunCount = $TestResults.NotRunCount
        InconclusiveCount = $TestResults.InconclusiveCount
        UnexpectedTests = @($Unexpected | ForEach-Object ExpandedPath)
        MissingFiles = $Missing
        ReportHash = (Get-FileHash -LiteralPath $TestResultPath).Hash
        CodeCoverage = [ordered]@{
            CommandsExecutedCount = $CommandsExecutedCount
            CommandsAnalyzedCount = $CommandsAnalyzedCount
            CommandsMissedCount = [Math]::Max(0, $CommandsAnalyzedCount - $CommandsExecutedCount)
            FilesAnalyzedCount = [int]$TestResults.CodeCoverage.FilesAnalyzedCount
            MissedCommands = $MissedCommands
        }
        FailedTests = @($FailedTests | ForEach-Object {
                [ordered]@{
                    Name = $_.ExpandedPath
                    Result = $_.Result
                    ErrorRecord = [string]$_.ErrorRecord
                }
            })
    }

    $Summary | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $SummaryPath -Encoding utf8NoBOM
    if (-not $Passed) {
        throw "Pester validation failed. See $SummaryPath for counts and missing test files."
    }
} finally {
    if (Test-Path -LiteralPath $TemporaryReport -PathType Leaf) {
        Remove-Item -LiteralPath $TemporaryReport
    }
}
