BeforeAll {
    $Root = Split-Path (Split-Path $PSScriptRoot)
    $Runner = Join-Path $Root 'build/Invoke-DLLPicklePester.ps1'
    $Policy = Get-Content (Join-Path $Root 'build/build-tool-versions.json') -Raw | ConvertFrom-Json
    $Version = ($Policy.modules | Where-Object name -EQ Pester).version
    $Green = "Describe 'control' { It 'actually runs' { 1 | Should -Be 1 } }"
}

Describe 'Isolated Pester exit status' -Tag Unit {
    BeforeEach {
        $Suite = New-Item (Join-Path $TestDrive ([guid]::NewGuid())) -ItemType Directory -Force
        $Summary = Join-Path $Suite 'summary.json'
        $Report = Join-Path $Suite 'results.xml'
        $Arguments = @(
            '-NoProfile', '-NonInteractive', '-File', $Runner, '-RequiredPesterVersion', $Version
            '-TestPath', $Suite.FullName, '-SummaryPath', $Summary, '-TestResultPath', $Report, '-ExcludeLiveRepro'
        )
    }

    It 'rejects <Fault> beside a passing case' -ForEach @(
        @{ Fault = 'discovery failure'; Body = "Describe 'broken' {"; Counter = 'FailedContainersCount' }
        @{ Fault = 'block failure'; Body = "Describe 'block' { AfterAll { throw 'broken' }; It 'runs' { } }"; Counter = 'FailedBlocksCount' }
        @{ Fault = 'case failure'; Body = "Describe 'case' { It 'fails' { throw 'broken' } }"; Counter = 'FailedCount' }
        @{ Fault = 'unexpected skip'; Body = "Describe 'case' { It 'skips' -Skip { } }"; Counter = 'SkippedCount' }
        @{ Fault = 'empty file'; Body = '# no cases'; Counter = 'PassedCount' }
    ) {
        Set-Content (Join-Path $Suite 'Green.Tests.ps1') $Green
        $BadFile = Join-Path $Suite 'Bad.Tests.ps1'
        if ($Fault -eq 'empty file' -and -not (Test-Path -LiteralPath (Join-Path $Suite 'green.Tests.ps1'))) {
            # A separate file on case-sensitive hosts must not be hidden by Green.Tests.ps1.
            $BadFile = Join-Path $Suite 'green.Tests.ps1'
        }
        Set-Content $BadFile $Body
        $Output = & ([Environment]::ProcessPath) @Arguments 2>&1
        $LASTEXITCODE | Should -Not -Be 0 -Because ($Output -join ' ')
        $Run = Get-Content $Summary -Raw | ConvertFrom-Json
        $Run.$Counter | Should -Be 1
        if ($Fault -eq 'empty file') {
            $Run.MissingFiles | Should -BeExactly $BadFile
        }
        $Run.Result | Should -Be 'Failed'
        if ($Counter -eq 'FailedCount') {
            $Run.FailedTests.Name | Should -Be 'case.fails'
        }
        ([xml](Get-Content $Report -Raw)).SelectSingleNode("//test-case[@name='control.actually runs']").result | Should -Be 'Success'
    }

    It 'rejects <Fault> without a passing case' -ForEach @(
        @{ Fault = 'zero tests'; Body = '# empty' }
        @{ Fault = 'only excluded tests'; Body = "Describe 'live' -Tag LiveRepro { It 'excluded' { throw 'unexpected' } }" }
    ) {
        Set-Content (Join-Path $Suite 'Empty.Tests.ps1') $Body
        $Output = & ([Environment]::ProcessPath) @Arguments 2>&1
        $LASTEXITCODE | Should -Not -Be 0 -Because ($Output -join ' ')
        $Output -join ' ' | Should -Match 'No tests|Pester validation failed'
    }
}

Describe 'Isolated Pester build evidence' -Tag Unit {
    BeforeAll {
        # Copy only the build harness. Running the real repository suite here would recurse.
        foreach ($Directory in 'build', 'tools', 'src/DLLPickle', 'tests/Integration', 'tests/Unit') {
            $null = New-Item (Join-Path $TestDrive $Directory) -ItemType Directory -Force
        }
        foreach ($File in 'build/DLLPickle.Build.ps1', 'build/DLLPickle.Settings.ps1', 'build/DLLPickle.Tooling.ps1',
            'build/build-tool-versions.json', 'tools/Invoke-DLLPickleBuild.ps1', 'src/DLLPickle/DLLPickle.psd1') {
            Copy-Item (Join-Path $Root $File) (Join-Path $TestDrive $File)
        }
        $Child = Join-Path $TestDrive 'build/Invoke-DLLPicklePester.ps1'
        $Integration = Join-Path $TestDrive 'tests/Integration'
        Set-Content (Join-Path $Integration 'Green.Tests.ps1') $Green
        Set-Content (Join-Path $Integration 'Live.Tests.ps1') "Describe 'live' -Tag LiveRepro { It 'excluded' { throw 'unexpected' } }"
        $Wrapper = Join-Path $TestDrive 'tools/Invoke-DLLPickleBuild.ps1'
        $Prefix = Join-Path $TestDrive 'artifacts/testOutput/PesterIntegrationTests'
        $OldLive = $env:DLLPICKLE_RUN_LIVE_REPRO
        $env:DLLPICKLE_RUN_LIVE_REPRO = '0'
    }

    AfterAll {
        $env:DLLPICKLE_RUN_LIVE_REPRO = $OldLive
    }

    It 'replaces stale evidence and accepts only the named non-live case' {
        Copy-Item $Runner $Child
        $null = New-Item (Split-Path $Prefix) -ItemType Directory -Force
        Set-Content "$Prefix.summary.json" 'stale'
        Set-Content "$Prefix.xml" 'stale'
        $Output = & ([Environment]::ProcessPath) -NoProfile -NonInteractive -File $Wrapper -Task IntegrationTest 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($Output -join ' ')
        $Run = Get-Content "$Prefix.summary.json" -Raw | ConvertFrom-Json
        $Run.Result | Should -Be 'Passed'
        $Run.NotRunCount | Should -Be 1
        $Run.ReportHash | Should -Be (Get-FileHash "$Prefix.xml").Hash
        $Cases = ([xml](Get-Content "$Prefix.xml" -Raw)).SelectNodes('//test-case')
        $Cases.Count | Should -Be 1
        $Cases[0].name | Should -Be 'control.actually runs'
        $Cases[0].result | Should -Be 'Success'

        # A zero-exit substitute returning the same valid pair must not satisfy the next build.
        Copy-Item "$Prefix.summary.json" "$Child.json"
        Copy-Item "$Prefix.xml" "$Child.xml"
        Set-Content $Child @'
param($SummaryPath, $TestResultPath)
Copy-Item "$PSCommandPath.json" $SummaryPath
Copy-Item "$PSCommandPath.xml" $TestResultPath
'@
        $Output = & ([Environment]::ProcessPath) -NoProfile -NonInteractive -File $Wrapper -Task IntegrationTest 2>&1
        $LASTEXITCODE | Should -Not -Be 0
        $Output -join ' ' | Should -Match 'stale or invalid Pester summary'
    }

    It 'propagates failed discovery through InvokeBuild' {
        Copy-Item $Runner $Child -Force
        Set-Content (Join-Path $Integration 'Broken.Tests.ps1') "Describe 'broken' {"
        $Output = & ([Environment]::ProcessPath) -NoProfile -NonInteractive -File $Wrapper -Task IntegrationTest 2>&1
        $LASTEXITCODE | Should -Not -Be 0
        $Output -join ' ' | Should -Match 'Isolated Pester process failed'
        (Get-Content "$Prefix.summary.json" -Raw | ConvertFrom-Json).FailedContainersCount | Should -Be 1
    }

    It 'rejects <Fault> even when the child exits zero' -ForEach @(
        @{ Fault = 'absent results'; Mode = 'absent'; Task = 'IntegrationTest'; Reason = 'summary file' }
        @{ Fault = 'missing XML'; Mode = 'missing'; Task = 'IntegrationTest'; Reason = 'test report' }
        @{ Fault = 'modified XML'; Mode = 'modified'; Task = 'IntegrationTest'; Reason = 'test report' }
        @{ Fault = 'missing coverage'; Mode = 'coverage'; Task = 'Test'; Reason = 'coverage' }
    ) {
        Set-Content "$Child.mode" $Mode
        Set-Content $Child @'
param($SummaryPath, $TestResultPath, $RunId)
'child stdout'
$Mode = Get-Content "$PSCommandPath.mode"
if ($Mode -eq 'absent') { exit 0 }
Set-Content $TestResultPath '<test-results />'
@{
    RunId = $RunId
    Result = 'Passed'
    PassedCount = 1
    FailedCount = 0
    FailedBlocksCount = 0
    FailedContainersCount = 0
    ReportHash = (Get-FileHash $TestResultPath).Hash
} | ConvertTo-Json | Set-Content $SummaryPath
if ($Mode -eq 'modified') { Set-Content $TestResultPath 'changed' }
if ($Mode -eq 'missing') { Remove-Item -LiteralPath $TestResultPath }
'@
        $Output = & ([Environment]::ProcessPath) -NoProfile -NonInteractive -File $Wrapper -Task $Task 2>&1
        $LASTEXITCODE | Should -Not -Be 0
        $Output -join ' ' | Should -Match $Reason
    }

    It 'rejects a missing suite directory' {
        Rename-Item -LiteralPath $Integration -NewName 'Missing'
        try {
            $Output = & ([Environment]::ProcessPath) -NoProfile -NonInteractive -File $Wrapper -Task IntegrationTest 2>&1
            $LASTEXITCODE | Should -Not -Be 0
            $Output -join ' ' | Should -Match 'Missing Pester test directory'
        } finally {
            Rename-Item -LiteralPath (Join-Path $TestDrive 'tests/Missing') -NewName 'Integration'
        }
    }
}
