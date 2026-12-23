<#
.SYNOPSIS
    An Invoke-Build Build file.
.DESCRIPTION
    Build steps can include:
        - ValidateRequirements
        - ImportModuleManifest
        - Clean
        - Analyze
        - FormattingCheck
        - Test
        - DevCC
        - CreateHelpStart
        - Build
        - IntegrationTest
        - Archive
.EXAMPLE
    Invoke-Build

    This will perform the default build Add-BuildTasks: see below for the default Add-BuildTask execution
.EXAMPLE
    Invoke-Build -Add-BuildTask Analyze,Test

    This will perform only the Analyze and Test Add-BuildTasks.
.NOTES
    This build file by Catesta will pull in configurations from the "<module>.Settings.ps1" file as well, where users can more easily customize the build process if required.
    https://github.com/nightroman/Invoke-Build
    https://github.com/nightroman/Invoke-Build/wiki/Build-Scripts-Guidelines

    If using VSCode you can use the generated tasks.json to execute the various tasks in this build file.
        Ctrl + P | then type task (add space) - you will then be presented with a list of available tasks to run

    The 'InstallDependencies' Add-BuildTask isn't present here.
        Module dependencies are installed at a previous step in the pipeline.
        If your manifest has module dependencies include all required modules in your CI/CD bootstrap file:
            AWS            - install_modules.ps1
            Azure          - Actions_Bootstrap.ps1
            GitHub Actions - Actions_Bootstrap.ps1
            AppVeyor       - Actions_Bootstrap.ps1
#>

#Include: Settings
### QUESTION: Is the $BuildFile variable created by Invoke-Build automatically?
$script:ModuleName = [regex]::Match((Get-Item $BuildFile).Name, '^(.*)\.Build\.ps1$').Groups[1].Value
. "$(Join-Path -Path $PSScriptRoot -ChildPath "${ModuleName}.Settings.ps1")"
$script:BuildToolPolicyPath = Join-Path -Path $PSScriptRoot -ChildPath 'build-tool-versions.json'
. (Join-Path -Path $PSScriptRoot -ChildPath 'DLLPickle.Tooling.ps1')
$script:BuildToolPolicy = Get-DLLPickleBuildToolPolicy -Path $script:BuildToolPolicyPath
$script:RequiredInvokeBuildVersion = Get-DLLPickleBuildToolVersion -Policy $script:BuildToolPolicy -Name 'InvokeBuild'
$script:RequiredPesterVersion = Get-DLLPickleBuildToolVersion -Policy $script:BuildToolPolicy -Name 'Pester'
$script:RequiredPSScriptAnalyzerVersion = Get-DLLPickleBuildToolVersion -Policy $script:BuildToolPolicy -Name 'PSScriptAnalyzer'
$script:RequiredPlatyPSVersion = Get-DLLPickleBuildToolVersion -Policy $script:BuildToolPolicy -Name 'Microsoft.PowerShell.PlatyPS'
$null = Import-DLLPickleBuildTool -Name 'InvokeBuild' -RequiredVersion $script:RequiredInvokeBuildVersion

function Test-ManifestBool ($Path) {
    # Validate the module manifest file
    Get-ChildItem $Path | Test-ModuleManifest -ErrorAction SilentlyContinue | Out-Null; $?
}

#Default Build
[string[]]$str = 'Clean', 'ValidateRequirements', 'ImportModuleManifest'
$str += 'FormattingCheck'
$str += 'Analyze', 'Test'
$str += 'CreateHelpStart', 'RestoreDependencies', 'PrepareModuleOutput'
[string[]]$str2 = $str # str2: Full build without integration tests
$str2 += 'Build', 'Archive'
$str += 'Build', 'IntegrationTest', 'Archive' # str: Full build
Add-BuildTask -Name . -Jobs $str

#Local testing build process
Add-BuildTask TestLocal Clean, ImportModuleManifest, Analyze, Test

#Local help file creation process
Add-BuildTask HelpLocal Clean, ImportModuleManifest, CreateHelpStart

#Restore NuGet dependencies only
Add-BuildTask RestoreDependenciesOnly RestoreDependencies

#Prepare the local module output path with current source files and compiled binaries
Add-BuildTask PrepareModuleOutput Clean, RestoreDependencies, CopyModuleFiles

#Run issue reproduction integration tests with live repros excluded by default
Add-BuildTask IssueReproTest PrepareModuleOutput, IntegrationTest

#Full build without integration tests
Add-BuildTask BuildNoIntegration -Jobs $str2

#Cross-platform build: full build without help generation or integration tests (Linux/macOS)
Add-BuildTask BuildCrossPlatform -Jobs (
    'Clean', 'ValidateRequirements', 'ImportModuleManifest',
    'FormattingCheck', 'Analyze', 'Test',
    'RestoreDependencies', 'PrepareModuleOutput',
    'Build', 'Archive'
)


# Pre-build variables to be used by other portions of the script
Enter-Build {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent

    ### QUESTION: Is the $BuildFile variable created by Invoke-Build automatically?
    $script:ModuleName = [regex]::Match((Get-Item $BuildFile).Name, '^(.*)\.Build\.ps1$').Groups[1].Value

    # Identify other required paths
    ### QUESTION: Is the $BuildRoot variable created by Invoke-Build automatically?
    $script:ModuleSourcePath = [System.IO.Path]::Combine($ProjectRoot, 'src', $script:ModuleName)
    $script:ModuleFiles = Join-Path -Path $script:ModuleSourcePath -ChildPath '*'

    $script:ModuleManifestFile = Join-Path -Path $script:ModuleSourcePath -ChildPath "$($script:ModuleName).psd1"

    $ManifestInfo = Import-PowerShellDataFile -Path $script:ModuleManifestFile
    $script:ModuleVersion = $ManifestInfo.ModuleVersion
    $script:ModuleDescription = $ManifestInfo.Description
    $script:FunctionsToExport = $ManifestInfo.FunctionsToExport

    $script:CSharpProjectPath = [System.IO.Path]::Combine($ProjectRoot, 'src', "$($script:ModuleName).Build")
    $script:CSharpProjectFile = [System.IO.Path]::Combine($script:CSharpProjectPath, "$($script:ModuleName).csproj")
    $script:ModuleOutputPath = [System.IO.Path]::Combine($ProjectRoot, 'module', $script:ModuleName)
    $script:ModuleBinPath = [System.IO.Path]::Combine($script:ModuleOutputPath, 'bin')

    $script:TestsPath = Join-Path -Path $ProjectRoot -ChildPath 'tests'
    $script:UnitTestsPath = Join-Path -Path $script:TestsPath -ChildPath 'Unit'
    $script:IntegrationTestsPath = Join-Path -Path $script:TestsPath -ChildPath 'Integration'
    $script:ToolsPath = Join-Path -Path $ProjectRoot -ChildPath 'tools'

    $script:ArtifactsPath = Join-Path -Path $ProjectRoot -ChildPath 'artifacts'
    $script:ArchivePath = Join-Path -Path $ProjectRoot -ChildPath 'archive'

    $script:BuildModuleRootFile = Join-Path -Path $script:ArtifactsPath -ChildPath "$($script:ModuleName).psm1"

    # SET: Ensure our builds fail until if below a minimum defined code test coverage threshold
    $script:CoverageThreshold = 30
    $script:CoverageExclusions = @(
        '*[\\/]Private[\\/]Show-DPLogo.ps1',
        '*[\\/]Private[\\/]Show-DLLPickleLogo.ps1'
    )

    $script:TestOutputFormat = 'NUnitXML'
} #Enter-Build


# Pester loads a CLR assembly that cannot be reliably unloaded from the current
# PowerShell process. Run test phases in a clean process so a preloaded Pester
# version or a previous test phase cannot collide with the selected version.
function Invoke-IsolatedPester {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$TestPath,

        [Parameter(Mandatory)]
        [string]$SummaryPath,

        [Parameter(Mandatory)]
        [string]$TestResultPath,

        [string[]]$CoverageSourcePath = @(),

        [string]$CodeCoverageOutputPath,

        [string]$CodeCoverageOutputFormat = 'JaCoCo',

        [int]$CoveragePercentTarget = 0,

        [switch]$EnableCodeCoverage,

        [switch]$ExcludeLiveRepro
    )

    # Preserve the exact PowerShell/CLR pair selected by the matrix job. Resolving
    # pwsh from PATH here can silently fall back to the hosted runner version.
    $PowerShellPath = [Environment]::ProcessPath
    if ([string]::IsNullOrWhiteSpace($PowerShellPath) -or -not (Test-Path -LiteralPath $PowerShellPath -PathType Leaf)) {
        throw 'The current PowerShell process executable could not be resolved for isolated Pester execution.'
    }
    $RunnerPath = Join-Path -Path $script:ProjectRoot -ChildPath 'build/Invoke-DLLPicklePester.ps1'
    $RunId = [guid]::NewGuid().ToString()
    $Arguments = @(
        '-NoProfile'
        '-NonInteractive'
        '-File'
        $RunnerPath
        '-RunId'
        $RunId
        '-TestPath'
        $TestPath
        '-SummaryPath'
        $SummaryPath
        '-TestResultPath'
        $TestResultPath
        '-RequiredPesterVersion'
        $script:RequiredPesterVersion.ToString()
        '-TestResultFormat'
        $script:TestOutputFormat
    )

    if ($CoverageSourcePath.Count -gt 0) {
        $Arguments += @(
            '-CoverageSourcePathsJson'
            ($CoverageSourcePath | ConvertTo-Json -Compress)
        )
    }
    if ($EnableCodeCoverage) {
        $Arguments += @(
            '-EnableCodeCoverage'
            '-CodeCoverageOutputPath'
            $CodeCoverageOutputPath
            '-CodeCoverageOutputFormat'
            $CodeCoverageOutputFormat
            '-CoveragePercentTarget'
            $CoveragePercentTarget.ToString()
        )
    }
    if ($ExcludeLiveRepro) {
        $Arguments += '-ExcludeLiveRepro'
    }

    foreach ($Path in $SummaryPath, $TestResultPath) {
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            Remove-Item -LiteralPath $Path -ErrorAction Stop
        }
    }
    & $PowerShellPath @Arguments | Out-Host
    $ExitCode = $LASTEXITCODE
    if ($ExitCode -ne 0) {
        if ($env:CODEBUILD_BUILD_ARN -and (Test-Path -LiteralPath $SummaryPath -PathType Leaf)) {
            $Summary = Get-Content -LiteralPath $SummaryPath -Raw | ConvertFrom-Json
            if ($Summary.RunId -eq $RunId) {
                $Summary.FailedTests | ConvertTo-Json -Compress -Depth 10 | Out-Host
            }
        }
        throw "Isolated Pester process failed with exit code $ExitCode."
    }
    if (-not (Test-Path -LiteralPath $SummaryPath -PathType Leaf)) {
        throw "Isolated Pester process did not create the summary file: $SummaryPath"
    }

    $Summary = Get-Content -LiteralPath $SummaryPath -Raw | ConvertFrom-Json -NoEnumerate
    if ($Summary -isnot [pscustomobject] -or $RunId -ne $Summary.RunId -or
        'Passed' -ne $Summary.Result -or $Summary.PassedCount -isnot [long] -or $Summary.PassedCount -le 0 -or
        $Summary.FailedCount -ne 0 -or $Summary.FailedBlocksCount -ne 0 -or $Summary.FailedContainersCount -ne 0) {
        throw 'Received a stale or invalid Pester summary.'
    }
    if (-not (Test-Path -LiteralPath $TestResultPath -PathType Leaf) -or
        (Get-Item -LiteralPath $TestResultPath).Length -eq 0 -or
        (Get-FileHash -LiteralPath $TestResultPath).Hash -ne $Summary.ReportHash) {
        throw 'Missing or inconsistent Pester test report.'
    }
    # A matching hash alone cannot show that the report contains the claimed results.
    # NUnitXML omits excluded tests and writes skips as Ignored.
    [xml]$Report = Get-Content -LiteralPath $TestResultPath -Raw
    $Root = $Report.SelectSingleNode('/test-results')
    $Cases = $Report.SelectNodes('//test-case')
    $Rows = '/test-results/test-suite//results/test-case'
    $Passed = $Report.SelectNodes($Rows + '[@result="Success" and @executed="True" and @success="True"]')
    $Skipped = $Report.SelectNodes($Rows + '[@result="Ignored" and @executed="False" and @success="False"]')
    if ($Summary.SkippedCount -isnot [long] -or $Summary.NotRunCount -isnot [long] -or
        $Summary.NotRunCount -lt 0 -or (-not $ExcludeLiveRepro -and $Summary.NotRunCount -ne 0) -or
        $Summary.InconclusiveCount -isnot [long] -or $Summary.InconclusiveCount -ne 0 -or $null -eq $Root -or
        $Root.GetAttribute('total') -cne [string]$Cases.Count -or
        $Root.GetAttribute('not-run') -cne [string]$Summary.NotRunCount -or
        $Root.GetAttribute('skipped') -cne [string]$Summary.SkippedCount -or
        $Root.GetAttribute('errors') -cne '0' -or $Root.GetAttribute('failures') -cne '0' -or
        $Root.GetAttribute('inconclusive') -cne '0' -or $Root.GetAttribute('invalid') -cne '0' -or
        $Root.GetAttribute('ignored') -cne '0' -or $Cases.Count -ne $Passed.Count + $Skipped.Count -or
        $Passed.Count -ne $Summary.PassedCount -or $Skipped.Count -ne $Summary.SkippedCount) {
        throw 'Missing or inconsistent NUnit test results.'
    }
    $Coverage = $Summary.CodeCoverage
    if ($EnableCodeCoverage -and (
            $Coverage.CommandsAnalyzedCount -isnot [long] -or $Coverage.CommandsExecutedCount -isnot [long] -or
            $Coverage.CommandsExecutedCount -lt 0 -or $Coverage.CommandsExecutedCount -gt $Coverage.CommandsAnalyzedCount
        )) {
        throw 'Missing or inconsistent Pester coverage counters.'
    }
    $Summary
}


# Define headers as separator, task path, synopsis, and location, e.g. for Ctrl+Click in VSCode.
# Also change the default color to Green. If you need task start times, use `$Task.Started`.
Set-BuildHeader {
    param ($Path)
    # Separator line
    Write-Build DarkMagenta ('=' * 79)
    # Default header + synopsis
    Write-Build DarkGray "Task $Path : $(Get-BuildSynopsis $Task)"
    # Task location in a script
    Write-Build DarkGray "At $($Task.InvocationInfo.ScriptName):$($Task.InvocationInfo.ScriptLineNumber)"
    Write-Build Yellow "Manifest File: $script:ModuleManifestFile"
    Write-Build Yellow "Manifest Version: $($ManifestInfo.ModuleVersion)"
} #Set-BuildHeader


# Define footers similar to default but change the color to DarkGray.
Set-BuildFooter {
    param ($Path)
    Write-Build DarkGray "Done $Path, $($Task.Elapsed)"
    # Separator line
    Write-Build Gray ('=' * 79)
} #Set-BuildFooter


#Synopsis: Validate system requirements are met
Add-BuildTask ValidateRequirements {
    # This setting comes from the *.Settings.ps1
    Write-Build White "      Verifying at least PowerShell $script:requiredPSVersion..."
    Assert-Build ($PSVersionTable.PSVersion -ge $script:requiredPSVersion) "At least Powershell $script:requiredPSVersion is required for this build to function properly"
    Write-Build Green '      ...Verification Complete!'
} #ValidateRequirements


# Synopsis: Import the current module manifest file for processing
Add-BuildTask TestModuleManifest -Before ImportModuleManifest {
    Write-Build White '      Running module manifest tests...'
    Assert-Build (Test-Path $script:ModuleManifestFile) 'Unable to locate the module manifest file.'
    Assert-Build (Test-ManifestBool -Path $script:ModuleManifestFile) 'Module Manifest test did not pass verification.'
    Write-Build Green '      ...Module Manifest Verification Complete!'
}


# Synopsis: Load the module project
Add-BuildTask ImportModuleManifest {
    Write-Build White '      Attempting to load the project module.'
    try {
        Import-Module $script:ModuleManifestFile -Force -PassThru -ErrorAction Stop
    } catch {
        Write-Build Red "      ...$_`n"
        throw "Unable to load the project module. $_"
    }
    Write-Build Green "      ...$script:ModuleName imported successfully"
}


#Synopsis: Clean and reset Artifacts/Archive/Module Output directories
Add-BuildTask Clean {
    Write-Build White '      Clean up our Artifacts/Archive/Module directories...'

    $ResetBuildDirectory = {
        param (
            [string]$Path,
            [bool]$AllowInUseFiles = $false
        )

        if (Test-Path -LiteralPath $Path) {
            try {
                Remove-Item -LiteralPath $Path -Force -Recurse -ErrorAction Stop
            } catch {
                if (-not $AllowInUseFiles) {
                    throw
                }

                Write-Build Yellow "      Unable to fully reset $Path because one or more files are in use. Continuing with an in-place refresh."

                Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue | ForEach-Object {
                    try {
                        Remove-Item -LiteralPath $_.FullName -Force -Recurse -ErrorAction Stop
                    } catch {
                        Write-Build Yellow "      Keeping in-use path: $($_.FullName)"
                    }
                }
            }
        }

        $null = New-Item -Path $Path -ItemType Directory -Force
        Assert-Build (Test-Path -LiteralPath $Path) "Failed to prepare directory: $Path"
    }

    & $ResetBuildDirectory $script:ArtifactsPath $false
    & $ResetBuildDirectory $script:ArchivePath $false
    & $ResetBuildDirectory $script:ModuleOutputPath $true
    Write-Build Green '      ...Clean Complete!'
} #Clean


#Synopsis: Invoke PSScriptAnalyzer against the Module source path
Add-BuildTask Analyze {
    $null = Import-DLLPickleBuildTool -Name 'PSScriptAnalyzer' -RequiredVersion $script:RequiredPSScriptAnalyzerVersion
    $ScriptAnalyzerParams = @{
        Path    = $script:ModuleSourcePath
        Setting = 'PSScriptAnalyzerSettings.psd1'
        Recurse = $true
        Verbose = $false
    }
    Write-Build White '      Performing Module ScriptAnalyzer checks...'
    $ScriptAnalyzerResults = Invoke-ScriptAnalyzer @ScriptAnalyzerParams
    if ($ScriptAnalyzerResults) {
        $ScriptAnalyzerResults | Format-Table
        throw '      One or more PSScriptAnalyzer errors/warnings where found.'
    } else {
        Write-Build Green '      ...Module Analyze Complete!'
    }
} #Analyze


#Synopsis: Invoke Script Analyzer against the Tests path if it exists
Add-BuildTask AnalyzeTests -After Analyze {
    if (Test-Path -Path $script:TestsPath) {
        $null = Import-DLLPickleBuildTool -Name 'PSScriptAnalyzer' -RequiredVersion $script:RequiredPSScriptAnalyzerVersion
        $ScriptAnalyzerParams = @{
            Path        = $script:TestsPath
            Setting     = 'PSScriptAnalyzerSettings.psd1'
            ExcludeRule = 'PSUseDeclaredVarsMoreThanAssignments'
            Recurse     = $true
            Verbose     = $false
        }
        Write-Build White '      Performing Test ScriptAnalyzer checks...'
        $ScriptAnalyzerResults = Invoke-ScriptAnalyzer @ScriptAnalyzerParams
        if ($ScriptAnalyzerResults) {
            $ScriptAnalyzerResults | Format-Table
            throw '      One or more PSScriptAnalyzer errors/warnings where found.'
        } else {
            Write-Build Green '      ...Test Analyze Complete!'
        }
    }
} #AnalyzeTests


#Synopsis: Invoke Script Analyzer against repository maintenance tools if they exist
Add-BuildTask AnalyzeTools -After AnalyzeTests {
    if (Test-Path -Path $script:ToolsPath) {
        $null = Import-DLLPickleBuildTool -Name 'PSScriptAnalyzer' -RequiredVersion $script:RequiredPSScriptAnalyzerVersion
        $ScriptAnalyzerParams = @{
            Path    = $script:ToolsPath
            Setting = 'PSScriptAnalyzerSettings.psd1'
            Recurse = $true
            Verbose = $false
        }
        Write-Build White '      Performing Tool ScriptAnalyzer checks...'
        $ScriptAnalyzerResults = Invoke-ScriptAnalyzer @ScriptAnalyzerParams
        if ($ScriptAnalyzerResults) {
            $ScriptAnalyzerResults | Format-Table
            throw '      One or more PSScriptAnalyzer errors/warnings where found.'
        } else {
            Write-Build Green '      ...Tool Analyze Complete!'
        }
    }
} #AnalyzeTools


#Synopsis: Analyze scripts to verify if they adhere to desired coding format (Stroustrup / OTBS / Allman)
Add-BuildTask FormattingCheck {
    $null = Import-DLLPickleBuildTool -Name 'PSScriptAnalyzer' -RequiredVersion $script:RequiredPSScriptAnalyzerVersion
    $ScriptAnalyzerParams = @{
        Setting     = 'CodeFormattingOTBS'
        ExcludeRule = 'PSUseConsistentWhitespace'
        Recurse     = $true
        Verbose     = $false
    }
    Write-Build White '      Performing script formatting checks...'
    $ScriptAnalyzerResults = Get-ChildItem -Path $script:ModuleSourcePath -Exclude '*.psd1' | Invoke-ScriptAnalyzer @ScriptAnalyzerParams
    if ($ScriptAnalyzerResults) {
        $ScriptAnalyzerResults | Format-Table
        throw '      PSScriptAnalyzer code formatting check did not adhere to {0} standards' -f $ScriptAnalyzerParams.Setting
    } else {
        Write-Build Green '      ...Formatting Analyze Complete!'
    }
} #FormattingCheck


#Synopsis: Invoke all Pester Unit Tests in the Tests\Unit folder
Add-BuildTask Test {
    $CodeCovPath = Join-Path -Path $script:ArtifactsPath -ChildPath 'ccReport'
    $TestOutputPath = Join-Path -Path $script:ArtifactsPath -ChildPath 'testOutput'
    if (-not(Test-Path $CodeCovPath)) {
        New-Item -Path $CodeCovPath -ItemType Directory | Out-Null
    }
    if (-not(Test-Path $TestOutputPath)) {
        New-Item -Path $TestOutputPath -ItemType Directory | Out-Null
    }
    if (Test-Path -LiteralPath $script:UnitTestsPath -PathType Container) {
        $CoveragePaths = @(Get-ChildItem -Path (Join-Path -Path $ProjectRoot -ChildPath "src/$ModuleName") -Filter '*.ps1' -Recurse -File | Where-Object {
                $FilePath = $_.FullName
                -not ($script:CoverageExclusions | Where-Object { $FilePath -like $_ })
            } | Select-Object -ExpandProperty FullName)
        $TestResultPath = Join-Path -Path $TestOutputPath -ChildPath 'PesterTests.xml'
        $SummaryPath = Join-Path -Path $TestOutputPath -ChildPath 'PesterTests.summary.json'

        Write-Build White "      Running Pester $script:MinPesterVersion-$script:MaxPesterVersion in an isolated pwsh process..."
        $PesterParameters = @{
            TestPath = $script:UnitTestsPath
            SummaryPath = $SummaryPath
            TestResultPath = $TestResultPath
            CoverageSourcePath = $CoveragePaths
            EnableCodeCoverage = $true
            CodeCoverageOutputPath = Join-Path -Path $CodeCovPath -ChildPath 'CodeCoverage.xml'
            CodeCoverageOutputFormat = 'JaCoCo'
            CoveragePercentTarget = $script:CoverageThreshold
        }
        $TestResults = Invoke-IsolatedPester @PesterParameters

        Write-Build Gray ('      ...CODE COVERAGE - CommandsExecutedCount: {0}' -f $TestResults.CodeCoverage.CommandsExecutedCount)
        Write-Build Gray ('      ...CODE COVERAGE - CommandsAnalyzedCount: {0}' -f $TestResults.CodeCoverage.CommandsAnalyzedCount)

        if ($TestResults.CodeCoverage.CommandsAnalyzedCount -gt 0) {
            $CoveragePercentValue = $TestResults.CodeCoverage.CommandsExecutedCount / $TestResults.CodeCoverage.CommandsAnalyzedCount * 100
            $CoveragePercent = '{0:N2}' -f $CoveragePercentValue

            if ($TestResults.CodeCoverage.CommandsMissedCount -gt 0) {
                'Failed to analyze "{0}" commands' -f $TestResults.CodeCoverage.CommandsMissedCount
            }
            Write-Host "PowerShell Commands not tested:`n$(ConvertTo-Json -InputObject $TestResults.CodeCoverage.MissedCommands)"

            if ($CoveragePercentValue -lt $CoverageThreshold) {
                throw ('Failed to meet code coverage threshold of {0}% with only {1}% coverage' -f $CoverageThreshold, $CoveragePercent)
            } else {
                Write-Build Cyan "      $('Covered {0}% of {1} analyzed commands in {2} files.' -f $CoveragePercent, $TestResults.CodeCoverage.CommandsAnalyzedCount, $TestResults.CodeCoverage.FilesAnalyzedCount)"
                Write-Build Green '      ...Pester Unit Tests Complete!'
            }
        } else {
            # account for new module build condition
            Write-Build Yellow '      Code coverage check skipped. No commands to execute...'
        }
    } else {
        throw "Missing Pester test directory: $script:UnitTestsPath"
    }
} #Test


#Synopsis: Used primarily during active development to generate XML file to graphically display code coverage in VSCode using Coverage Gutters
Add-BuildTask DevCC {
    Write-Build White '      Generating code coverage report at root...'
    Write-Build White "      Importing exact Pester version: $script:RequiredPesterVersion"
    $null = Import-DLLPickleBuildTool -Name 'Pester' -RequiredVersion $script:RequiredPesterVersion
    $PesterConfiguration = New-PesterConfiguration
    $PesterConfiguration.run.Path = $script:UnitTestsPath
    $PesterConfiguration.CodeCoverage.Enabled = $true
    $CoveragePaths = @(Get-ChildItem -Path $script:ModuleSourcePath -Filter '*.ps1' -Recurse -File | Where-Object {
            $FilePath = $_.FullName
            -not ($script:CoverageExclusions | Where-Object { $FilePath -like $_ })
        } | Select-Object -ExpandProperty FullName)
    $PesterConfiguration.CodeCoverage.Path = $CoveragePaths
    $PesterConfiguration.CodeCoverage.CoveragePercentTarget = $script:CoverageThreshold
    $PesterConfiguration.CodeCoverage.OutputPath = '..\..\cov.xml'
    $PesterConfiguration.CodeCoverage.OutputFormat = 'CoverageGutters'

    Invoke-Pester -Configuration $PesterConfiguration
    Write-Build Green '      ...Code Coverage report generated!'
} #DevCC


# Synopsis: Build help for module
Add-BuildTask CreateHelpStart {
    Write-Build White '      Performing all help related actions.'

    Write-Build Gray "           Importing Microsoft.PowerShell.PlatyPS $script:RequiredPlatyPSVersion ..."
    $null = Import-DLLPickleBuildTool -Name 'Microsoft.PowerShell.PlatyPS' -RequiredVersion $script:RequiredPlatyPSVersion
    Write-Build Gray '           ...Microsoft.PowerShell.PlatyPS imported successfully.'
} #CreateHelpStart


# Synopsis: Build markdown help files for module and fail if help information is missing
Add-BuildTask CreateMarkdownHelp -After CreateHelpStart {
    $ModulePage = "$script:ProjectRoot\docs\$($ModuleName).md"

    $markdownParams = @{
        #Module         = $ModuleName
        OutputFolder   = "$script:ProjectRoot\docs\"
        Force          = $true
        WithModulePage = $true
        Locale         = 'en-US'
        #FwLink         = "NA"
        HelpVersion    = $script:ModuleVersion
    }

    Write-Build Gray '           Generating markdown files...'
    $null = New-MarkdownCommandHelp @markdownParams
    Write-Build Gray '           ...Markdown generation completed.'
    Write-Build Gray '           Replacing markdown elements...'
    Write-Build DarkGray '             Replace multi-line EXAMPLES'
    $OutputDir = "$script:ProjectRoot\docs\"

    $OutputDir | Get-ChildItem -File | ForEach-Object {
        # Fix formatting in multiline examples
        $Content = Get-Content $_.FullName -Raw
        $NewContent = $Content -replace '(## EXAMPLE [^`]+?```\r\n[^`\r\n]+?\r\n)(```\r\n\r\n)([^#]+?\r\n)(\r\n)([^#]+)(#)', '$1$3$2$4$5$6'
        if ($NewContent -ne $Content) {
            Set-Content -Path $_.FullName -Value $NewContent -Force
        }
    }

    Write-Build DarkGray '             Replace each missing element we need for a proper generic module page .md file'
    $ModulePageFileContent = Get-Content -Raw $ModulePage
    $ModulePageFileContent = $ModulePageFileContent -replace '{{Manually Enter Description Here}}', $script:ModuleDescription
    $script:FunctionsToExport | ForEach-Object {
        Write-Build DarkGray "             Updating definition for the following function: $($_)"
        $TextToReplace = "{{Manually Enter $($_) Description Here}}"
        $ReplacementText = (Get-Help -Detailed $_).Synopsis
        $ModulePageFileContent = $ModulePageFileContent -replace $TextToReplace, $ReplacementText
    }

    Write-Build DarkGray '             Evaluating if running 7.4.0 or higher...'
    # https://github.com/PowerShell/platyPS/issues/595
    if ($PSVersionTable.PSVersion -ge [version]'7.4.0') {
        Write-Build DarkGray '                Performing Markdown repair'
        # Dot-source markdown repair
        . $BuildRoot\MarkdownRepair.ps1
        $OutputDir | Get-ChildItem -File | ForEach-Object {
            Repair-PlatyPSMarkdown -Path $_.FullName
        }
    }

    Write-Build DarkGray '             Add blank line after headers.'
    # *NOTE: it is not possible to adjust fenced code block at this location because conversion to MAML does not support language tags.
    $OutputDir | Get-ChildItem -File | ForEach-Object {
        $Content = Get-Content $_.FullName -Raw
        $NewContent = $Content -replace '(?m)^(#{1,6}\s+.*)$\r?\n(?!\r?\n)', "`$1`r`n"
        # $newContent = $content -replace '(?m)^(#{1,6}\s+.+?)$\r?\n(?!\r?\n)', "`$1`n"
        # $newContent = $content -replace '(?m)^(#{1,6}\s+.*)$\r?\n(?!\r?\n)', "`$1`n"
        if ($NewContent -ne $Content) {
            Set-Content -Path $_.FullName -Value $NewContent -Force
        }
    }
    $ModulePageFileContent | Out-File $ModulePage -Force -Encoding:utf8
    Write-Build Gray '           ...Markdown replacements complete.'


    Write-Build Gray '           Verifying GUID...'
    $MissingGUID = Select-String -Path "$script:ProjectRoot\docs\*.md" -Pattern '(00000000-0000-0000-0000-000000000000)'
    if ($MissingGUID.Count -gt 0) {
        Write-Build Yellow '             The documentation that got generated resulted in a generic GUID. Check the GUID entry of your module manifest.'
        throw 'Missing GUID in manifest. Please review and rebuild.'
    }


    Write-Build Gray '           Checking for missing documentation in md files...'
    $MissingDocumentation = Select-String -Path "$script:ProjectRoot\docs\*.md" -Pattern '({{.*}})'
    if ($MissingDocumentation.Count -gt 0) {
        Write-Build Yellow '             The documentation that got generated resulted in missing sections which should be filled out.'
        Write-Build Yellow '             Please review the following sections in your comment based help, fill out missing information and rerun this build:'
        Write-Build Yellow '             (Note: This can happen if the .EXTERNALHELP CBH is defined for a function before running this build.)'
        Write-Build Yellow "             Path of files with issues: $script:ProjectRoot\docs\"
        $MissingDocumentation | Select-Object FileName, LineNumber, Line | Format-Table -AutoSize
        throw 'Missing documentation. Please review and rebuild.'
    }


    Write-Build Gray '           Checking for missing SYNOPSIS in md files...'
    $fSynopsisOutput = @()
    # $SynopsisEval = Select-String -Path "$script:ProjectRoot\docs\*.md" -Pattern "^## SYNOPSIS$" -Context 0, 1
    $SynopsisEval = Select-String -Path "$script:ProjectRoot\docs\*.md" -Pattern '^## SYNOPSIS$\r?\n$' -Context 0, 2
    $SynopsisEval | ForEach-Object {
        $chAC = $_.Context.DisplayPostContext.ToCharArray()
        if ($null -eq $chAC) {
            $fSynopsisOutput += $_.FileName
        }
    }
    if ($fSynopsisOutput) {
        Write-Build Yellow '             The following files are missing SYNOPSIS:'
        $fSynopsisOutput
        throw 'SYNOPSIS information missing. Please review.'
    }

    Write-Build Gray '           ...Markdown generation complete.'
} #CreateMarkdownHelp


# Synopsis: Build the external XML help file from markdown help files with PlatyPS
Add-BuildTask CreateExternalHelp -After CreateMarkdownHelp {
    Write-Build Gray '           Creating external XML help file...'
    #$null = New-ExternalHelp "$script:ProjectRoot\docs" -OutputPath "$script:ProjectRoot\en-US\" -Force
    Write-Verbose 'Need to update for the new PlatyPS module.'
    Write-Build Gray '           ...External XML help file created!'
} #CreateExternalHelp

Add-BuildTask CreateHelpComplete -After CreateExternalHelp {
    Write-Build Gray '           Finalizing markdown documentation now that external help has been created...'
    Write-Build DarkGray '             Add powershell language to unspecified fenced code blocks.'

    $OutputDir = "$script:ProjectRoot\docs\"

    Get-ChildItem -Path $OutputDir -File | ForEach-Object {
        $lines = Get-Content -Path $_.FullName
        $insideCodeBlock = $false

        for ($i = 0; $i -lt $lines.Count; $i++) {
            # Regex captures everything after triple backticks (if present).
            # e.g. ```yaml => captured group = "yaml"
            #      ```    => captured group = ""
            if ($lines[$i] -match '^\s*```(\S*)\s*$') {
                $lang = $Matches[1]

                if (-not $insideCodeBlock) {
                    # We found an opening fence
                    if ([string]::IsNullOrWhiteSpace($lang)) {
                        # Bare triple backticks => add powershell
                        $lines[$i] = '```powershell'
                    }
                    # Toggle "inside code block" on
                    $insideCodeBlock = $true
                } else {
                    # We found the closing fence -> set $insideCodeBlock off
                    $insideCodeBlock = $false
                    # Do *not* modify closing fence, leave it exactly as it is
                }
            }
        }

        Set-Content -Path $_.FullName -Value $lines
    }
    Write-Build DarkGray '             Ensuring exactly one trailing newline in final markdown file.'
    Get-ChildItem -Path $OutputDir -File -Filter *.md | ForEach-Object {
        # Read the file as an array of lines
        $lines = Get-Content -Path $_.FullName

        # Remove all blank lines at the end, but do not remove actual content
        while ($lines.Count -gt 0 -and $lines[-1] -match '^\s*$') {
            $lines = $lines[0..($lines.Count - 2)]
        }

        # Re-join with Windows line endings and add exactly one trailing newline
        $content = ($lines -join "`r`n")
        Set-Content -Path $_.FullName -Value $content -Force
    }
    Write-Build Gray '           ...Markdown documentation finalized.'
    Write-Build Green '      ...CreateHelp Complete!'
} #CreateHelpStart


# Synopsis: Replace comment based help (CBH) with external help in all public functions for this project
Add-BuildTask UpdateCBH -After AssetCopy {
    $ExternalHelp = @"
<#
.EXTERNALHELP $($ModuleName)-help.xml
#>
"@
    Write-Output "$ExternalHelp"
    # $CBHPattern = "(?ms)(\<#.*\.SYNOPSIS.*?#>)"
    <#
    Get-ChildItem -Path "$script:ProjectRoot\src\$ModuleName\Public\*.ps1" -File | ForEach-Object {
        $FormattedOutFile = $_.FullName
        Write-Output "      Replacing CBH in file: $($FormattedOutFile)"
        $UpdatedFile = (Get-Content  $FormattedOutFile -raw) -replace $CBHPattern, $ExternalHelp
        $UpdatedFile | Out-File -FilePath $FormattedOutFile -Force -Encoding:utf8
    }
    #>
} #UpdateCBH


#Synopsis: Restore and build NuGet dependencies from C# project
Add-BuildTask RestoreDependencies {
    Write-Build White '      Restoring and building NuGet dependencies...'

    # Verify dotnet CLI is available
    $DotnetCommand = Get-Command dotnet -ErrorAction SilentlyContinue
    Assert-Build ($null -ne $DotnetCommand) 'dotnet CLI is required but not found in PATH. Please install .NET SDK.'

    # Verify C# project file exists
    Assert-Build (Test-Path $script:CSharpProjectFile) "C# project file not found at: $script:CSharpProjectFile"

    Write-Build Gray "        Restoring packages from $script:CSharpProjectFile..."

    # Enforce lock-file consistency in all environments.
    # Refresh the lock file explicitly with --force-evaluate only when package references change.
    $RestoreArgs = @($script:CSharpProjectFile)
    Write-Build Gray '        Running in locked mode...'
    $RestoreArgs += '--locked-mode'

    $RestoreOutput = & dotnet restore @RestoreArgs 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Build Red "        Restore failed with exit code $LASTEXITCODE"
        Write-Build Red ($RestoreOutput -join "`n")
        throw 'dotnet restore failed'
    }
    Write-Build Gray '        ...Restore complete.'

    Write-Build Gray '        Building C# project for all target frameworks...'
    $BuildOutput = & dotnet build $script:CSharpProjectFile --no-restore --configuration Release 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Build Red "        Build failed with exit code $LASTEXITCODE"
        Write-Build Red ($BuildOutput -join "`n")
        throw 'dotnet build failed'
    }
    Write-Build Gray '        ...Build complete.'

    Write-Build Gray '        Copying DLLs to module bin folder with TFM subdirectories...'

    $CopyBinaryToModuleBin = {
        param (
            [System.IO.FileInfo]$SourceFile,
            [string]$DestinationDirectory,
            [string]$TargetFramework
        )

        $DestinationPath = Join-Path -Path $DestinationDirectory -ChildPath $SourceFile.Name

        try {
            Copy-Item -LiteralPath $SourceFile.FullName -Destination $DestinationPath -Force -ErrorAction Stop
            return 'Copied'
        } catch {
            if (-not (Test-Path -LiteralPath $DestinationPath)) {
                throw
            }

            $CanReuseExistingBinary = $false

            try {
                $SourceHash = (Get-FileHash -LiteralPath $SourceFile.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
                $DestinationHash = (Get-FileHash -LiteralPath $DestinationPath -Algorithm SHA256 -ErrorAction Stop).Hash
                $CanReuseExistingBinary = $SourceHash -eq $DestinationHash
            } catch {
                try {
                    $SourceLength = (Get-Item -LiteralPath $SourceFile.FullName -ErrorAction Stop).Length
                    $DestinationLength = (Get-Item -LiteralPath $DestinationPath -ErrorAction Stop).Length
                    $SourceAssemblyVersion = ([System.Reflection.AssemblyName]::GetAssemblyName($SourceFile.FullName)).Version.ToString()
                    $DestinationAssemblyVersion = ([System.Reflection.AssemblyName]::GetAssemblyName($DestinationPath)).Version.ToString()
                    $CanReuseExistingBinary = $SourceLength -eq $DestinationLength -and $SourceAssemblyVersion -eq $DestinationAssemblyVersion
                } catch {
                    $CanReuseExistingBinary = $false
                }
            }

            if ($CanReuseExistingBinary) {
                Write-Build Yellow "          Reusing in-use binary for ${TargetFramework}: $($SourceFile.Name)"
                return 'Reused'
            }

            throw
        }
    }

    # Ensure the module bin directory exists
    if (-not (Test-Path $script:ModuleBinPath)) {
        $null = New-Item -Path $script:ModuleBinPath -ItemType Directory -Force
    }

    # Define target frameworks from the project file
    [xml]$ProjectXml = Get-Content -LiteralPath $script:CSharpProjectFile -Raw
    $TargetFrameworks = @()
    $TargetFrameworksValue = $ProjectXml.Project.PropertyGroup |
        ForEach-Object { $_.TargetFrameworks } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Select-Object -First 1
    if (-not [string]::IsNullOrWhiteSpace($TargetFrameworksValue)) {
        $TargetFrameworks = @($TargetFrameworksValue -split ';' | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    } else {
        $TargetFrameworkValue = $ProjectXml.Project.PropertyGroup |
            ForEach-Object { $_.TargetFramework } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
            Select-Object -First 1
        if (-not [string]::IsNullOrWhiteSpace($TargetFrameworkValue)) {
            $TargetFrameworks = @($TargetFrameworkValue.Trim())
        }
    }
    Assert-Build ($TargetFrameworks.Count -gt 0) "Unable to determine target frameworks from project file: $script:CSharpProjectFile"

    foreach ($tfm in $TargetFrameworks) {
        $TfmBinPath = [System.IO.Path]::Combine($script:ModuleBinPath, $tfm)
        $BuildOutputPath = [System.IO.Path]::Combine($script:CSharpProjectPath, 'bin', 'Release', $tfm)

        Write-Build Gray "        Processing $tfm..."

        if (Test-Path $BuildOutputPath) {
            # Ensure TFM subdirectory exists and is clean
            if (-not (Test-Path $TfmBinPath)) {
                $null = New-Item -Path $TfmBinPath -ItemType Directory -Force
            } else {
                # Clear what we can while tolerating in-use binaries.
                Get-ChildItem -Path $TfmBinPath -Filter '*.dll' -ErrorAction SilentlyContinue | ForEach-Object {
                    try {
                        Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop
                    } catch {
                        Write-Build Yellow "          Keeping in-use binary for ${tfm}: $($_.Name)"
                    }
                }

                $RuntimeOutputPath = Join-Path -Path $TfmBinPath -ChildPath 'runtimes'
                if (Test-Path -LiteralPath $RuntimeOutputPath) {
                    Remove-Item -LiteralPath $RuntimeOutputPath -Recurse -Force -ErrorAction SilentlyContinue
                }
            }

            # Copy DLLs from dependency package families managed by DLLPickle.
            $DLLs = Get-ChildItem -Path $BuildOutputPath -Filter '*.dll' |
                Where-Object { $_.Name -match '^(Azure\.|Microsoft\.|System\.)' }

            if ($DLLs) {
                $CopiedCount = 0
                $ReusedCount = 0

                foreach ($DLL in $DLLs) {
                    $CopyDisposition = & $CopyBinaryToModuleBin $DLL $TfmBinPath $tfm
                    switch ($CopyDisposition) {
                        'Copied' { $CopiedCount++ }
                        'Reused' { $ReusedCount++ }
                    }
                }

                Write-Build Gray "          Copied $CopiedCount DLL(s) to $tfm subdirectory."
                if ($ReusedCount -gt 0) {
                    Write-Build Yellow "          Reused $ReusedCount in-use DLL(s) in $tfm subdirectory."
                }
            } else {
                Write-Build Yellow "          No matching DLLs found in $tfm output."
            }

            $RuntimeSourcePath = Join-Path -Path $BuildOutputPath -ChildPath 'runtimes'
            if (Test-Path -LiteralPath $RuntimeSourcePath) {
                $NativeRuntimeFiles = @(Get-ChildItem -Path $RuntimeSourcePath -File -Recurse -ErrorAction SilentlyContinue |
                    Where-Object { $_.FullName -match '[\\/]native[\\/]' })

                foreach ($NativeRuntimeFile in $NativeRuntimeFiles) {
                    $RelativePath = $NativeRuntimeFile.FullName.Substring($RuntimeSourcePath.Length + 1)
                    $DestinationPath = Join-Path -Path (Join-Path -Path $TfmBinPath -ChildPath 'runtimes') -ChildPath $RelativePath
                    $DestinationDirectory = Split-Path -Path $DestinationPath -Parent
                    if (-not (Test-Path -LiteralPath $DestinationDirectory)) {
                        $null = New-Item -Path $DestinationDirectory -ItemType Directory -Force
                    }
                    Copy-Item -LiteralPath $NativeRuntimeFile.FullName -Destination $DestinationPath -Force
                }

                if ($NativeRuntimeFiles.Count -gt 0) {
                    Write-Build Gray "          Copied $($NativeRuntimeFiles.Count) native runtime file(s) to $tfm subdirectory."
                }
            }
        } else {
            Write-Build Yellow "          Warning: $tfm output path not found: $BuildOutputPath"
        }
    }

    Write-Build Green '      ...Dependency restoration complete!'
} #RestoreDependencies


# Synopsis: Copies module structure from src to module folder
Add-BuildTask CopyModuleFiles -After RestoreDependencies -Before Build {
    Write-Build Gray '        Copying module structure to module folder...'

    # Ensure the module output directory exists
    if (-not (Test-Path $script:ModuleOutputPath)) {
        $null = New-Item -Path $script:ModuleOutputPath -ItemType Directory -Force
    }

    # Copy all files from src module path to module output path, excluding Imports.ps1 and bin folder
    Write-Build Gray "          Copying from: $script:ModuleSourcePath"
    Write-Build Gray "          Copying to:   $script:ModuleOutputPath"

    # Get all items to copy (excluding Imports.ps1 and bin folder which is handled by RestoreDependencies)
    $itemsToCopy = Get-ChildItem -Path $script:ModuleSourcePath -Recurse | Where-Object {
        $_.FullName -notmatch 'Imports\.ps1$' -and
        $_.FullName -notmatch '[\\/]bin[\\/]' -and
        $_.FullName -notmatch '[\\/]bin$'
    }

    foreach ($item in $itemsToCopy) {
        # Calculate relative path
        $relativePath = $item.FullName.Substring($script:ModuleSourcePath.Length + 1)
        $destinationPath = Join-Path -Path $script:ModuleOutputPath -ChildPath $relativePath

        if ($item.PSIsContainer) {
            # Create directory if it doesn't exist
            if (-not (Test-Path $destinationPath)) {
                $null = New-Item -Path $destinationPath -ItemType Directory -Force
            }
        } else {
            # Copy file
            $destinationDir = Split-Path -Path $destinationPath -Parent
            if (-not (Test-Path $destinationDir)) {
                $null = New-Item -Path $destinationDir -ItemType Directory -Force
            }
            Copy-Item -Path $item.FullName -Destination $destinationPath -Force
        }
    }

    Write-Build Gray '        ...Module structure copy complete.'
} #CopyModuleFiles


# Synopsis: Copies module assets to Artifacts folder
Add-BuildTask AssetCopy -After CopyModuleFiles -Before Build {
    Write-Build Gray '        Copying assets to Artifacts...'
    #Copy-Item -Path "$script:ModuleSourcePath\*" -Destination $script:ArtifactsPath -Exclude *.psd1, *.psm1 -Recurse -ErrorAction Stop
    Write-Build Gray '        ...Assets copy complete.'
} #AssetCopy


# Synopsis: Builds the Module to the Artifacts folder
Add-BuildTask Build {
    Write-Build White '      Performing Module Build'

    Write-Build Gray '        Copying manifest file to Artifacts...'
    #Copy-Item -Path $script:ModuleManifestFile -Destination $script:ArtifactsPath -Recurse -ErrorAction Stop
    #Copy-Item -Path $script:ModuleSourcePath\bin -Destination $script:ArtifactsPath -Recurse -ErrorAction Stop
    Write-Build Gray '        ...manifest copy complete.'

    Write-Build Gray '        Merging Public and Private functions to one module file...'
    #$Private = "$script:ModuleSourcePath\Private"
    $ScriptContent = [System.Text.StringBuilder]::new()
    $PowerShellScripts = Get-ChildItem -Path $script:ModuleSourcePath -Filter '*.ps1' -Recurse
    foreach ($script in $PowerShellScripts) {
        $null = $ScriptContent.Append((Get-Content -Path $script.FullName -Raw))
        $null = $ScriptContent.AppendLine('')
        $null = $ScriptContent.AppendLine('')
    }
    $ScriptContent.ToString() | Out-File -FilePath $script:BuildModuleRootFile -Encoding utf8 -Force
    # Cleanup the combined root module and remove extra trailing lines at the end of the file.
    Invoke-Formatter $script:BuildModuleRootFile -ErrorAction SilentlyContinue
    Write-Build Gray '        ...Module creation complete.'

    <#
    Write-Build Gray '        Cleaning up leftover artifacts...'
    # Cleanup artifacts that are no longer required
    if (Test-Path "$script:ArtifactsPath\Public") {
        Remove-Item "$script:ArtifactsPath\Public" -Recurse -Force -ErrorAction Stop
    }
    if (Test-Path "$script:ArtifactsPath\Private") {
        Remove-Item "$script:ArtifactsPath\Private" -Recurse -Force -ErrorAction Stop
    }
    if (Test-Path "$script:ArtifactsPath\Imports.ps1") {
        Remove-Item "$script:ArtifactsPath\Imports.ps1" -Force -ErrorAction SilentlyContinue
    }

    if (Test-Path "$script:ArtifactsPath\docs") {
        # Here we update the parent level docs. If you would prefer not to update them, comment out this section.
        Write-Build Gray '        Overwriting docs output...'
        if (-not (Test-Path '..\docs\')) {
            New-Item -Path '..\docs\' -ItemType Directory -Force | Out-Null
        }
        Move-Item "$script:ArtifactsPath\docs\*.md" -Destination '..\docs\' -Force
        Remove-Item "$script:ArtifactsPath\docs" -Recurse -Force -ErrorAction Stop
        Write-Build Gray '        ...Docs output completed.'
    }
    #>

    Write-Build Green '      ...Build Complete!'
} #Build


#Synopsis: Invokes all Pester Integration Tests in the Tests\Integration folder
Add-BuildTask IntegrationTest {
    if (Test-Path -LiteralPath $script:IntegrationTestsPath -PathType Container) {
        Write-Build White "      Performing Pester Integration Tests in $script:IntegrationTestsPath"
        $TestOutputPath = Join-Path -Path $script:ArtifactsPath -ChildPath 'testOutput'
        if (-not (Test-Path -LiteralPath $TestOutputPath -PathType Container)) {
            $null = New-Item -Path $TestOutputPath -ItemType Directory -Force
        }
        $TestResultPath = Join-Path -Path $TestOutputPath -ChildPath 'PesterIntegrationTests.xml'
        $SummaryPath = Join-Path -Path $TestOutputPath -ChildPath 'PesterIntegrationTests.summary.json'
        $PesterParameters = @{
            TestPath = $script:IntegrationTestsPath
            SummaryPath = $SummaryPath
            TestResultPath = $TestResultPath
        }
        if ($env:DLLPICKLE_RUN_LIVE_REPRO -ne '1') {
            $PesterParameters.ExcludeLiveRepro = $true
        }

        $null = Invoke-IsolatedPester @PesterParameters
        Write-Build Green '      ...Pester Integration Tests Complete!'
    } else {
        throw "Missing Pester test directory: $script:IntegrationTestsPath"
    }
} #IntegrationTest


#Synopsis: Creates an archive of the built Module
Add-BuildTask Archive {
    Write-Build White '        Performing Archive...'

    $ArchivePath = Join-Path -Path $ProjectRoot -ChildPath 'archive'
    if (Test-Path -Path $ArchivePath) {
        # $null = Remove-Item -Path $ArchivePath -Recurse -Force
    }

    # $null = New-Item -Path $ArchivePath -ItemType Directory -Force

    #$ZipFileName = '{0}_{1}_{2}.{3}.zip' -f $script:ModuleName, $script:ModuleVersion, ([DateTime]::UtcNow.ToString("yyyyMMdd")), ([DateTime]::UtcNow.ToString("HHmmss"))
    #$ZipFile = Join-Path -Path $ArchivePath -ChildPath $ZipFileName

    #[System.IO.Compression.ZipFile]::CreateFromDirectory($script:ArtifactsPath, $ZipFile)

    Write-Build Green '        ...Archive Complete!'
} #Archive
