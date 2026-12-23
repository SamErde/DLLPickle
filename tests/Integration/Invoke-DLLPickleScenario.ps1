function Invoke-DLLPickleScenario {
    <#
    .SYNOPSIS
    Runs a DLLPickle scenario in an isolated PowerShell process.

    .DESCRIPTION
    Creates a temporary child script that runs ordered PowerShell steps in a
    fresh process, captures assembly snapshots before and after each step, and
    writes a structured JSON result file for issue reproduction diagnostics.

    .PARAMETER Name
    The scenario name recorded in the JSON result.

    .PARAMETER PowerShellExecutable
    The PowerShell executable to run, such as pwsh.

    .PARAMETER ModuleManifestPath
    Path to the DLLPickle module manifest to expose to scenario steps as
    $ScenarioModuleManifestPath.

    .PARAMETER AdditionalModulePath
    Additional module roots prepended to PSModulePath in the child process.

    .PARAMETER Step
    Ordered hashtables with Name and Script keys. Optional StopOnError stops
    later steps when a step fails. GuardPreload isolates a DLLPickle step.
    Call Assert-ScenarioPreload between importing DLLPickle and preloading.
    A missing or failed guard terminates the runner, independent of step errors.

    .PARAMETER OutputPath
    Destination JSON path. A temporary path is used when omitted.

    .PARAMETER TimeoutSeconds
    Optional maximum seconds to wait for the child process before terminating
    it. The default value of 0 waits indefinitely.

    .EXAMPLE
    Invoke-DLLPickleScenario -Name 'Import DLLPickle' -Step @(
        @{ Name = 'Import'; Script = 'Import-Module $ScenarioModuleManifestPath' }
    )

    .OUTPUTS
    PSCustomObject
    Returns the parsed scenario result, including expected step failures.
    The child must echo this invocation's identifier. Missing or stale
    output and fixture guard failures terminate the runner.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$PowerShellExecutable = [Environment]::ProcessPath,

        [Parameter()]
        [AllowNull()]
        [string]$ModuleManifestPath,

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]$AdditionalModulePath = @(),

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [hashtable[]]$Step,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$OutputPath = (Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('DLLPickleScenario-{0}.json' -f ([guid]::NewGuid()))),

        [Parameter()]
        [ValidateRange(0, 86400)]
        [int]$TimeoutSeconds = 0
    )

    $ExecutableCommand = Get-Command -Name $PowerShellExecutable -ErrorAction Stop
    $NormalizedSteps = @(
        foreach ($StepItem in $Step) {
            if (-not $StepItem.ContainsKey('Name') -or [string]::IsNullOrWhiteSpace([string]$StepItem.Name)) {
                throw 'Each scenario step must include a non-empty Name value.'
            }
            if (-not $StepItem.ContainsKey('Script') -or [string]::IsNullOrWhiteSpace([string]$StepItem.Script)) {
                throw "Scenario step '$($StepItem.Name)' must include a non-empty Script value."
            }

            [ordered]@{
                Name        = [string]$StepItem.Name
                Script      = [string]$StepItem.Script
                StopOnError = [bool]$StepItem.StopOnError
                GuardPreload = [bool]$StepItem.GuardPreload
            }
        }
    )

    $Payload = [ordered]@{
        GuardPath          = Join-Path $PSScriptRoot '../UpdateGuard.ps1'
        InvocationId       = [guid]::NewGuid().ToString()
        Name               = $Name
        ModuleManifestPath = $ModuleManifestPath
        AdditionalModulePath = @($AdditionalModulePath | Where-Object {
                -not [string]::IsNullOrWhiteSpace($_)
            })
        Steps              = $NormalizedSteps
        OutputPath         = $OutputPath
    }

    $PayloadJson = $Payload | ConvertTo-Json -Depth 20
    $PayloadBase64 = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($PayloadJson))
    $ChildScriptTemplate = @'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$PayloadJson = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String('__PAYLOAD__'))
$Payload = $PayloadJson | ConvertFrom-Json
$ScenarioAppDataRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('DLLPickleScenarioAppData-{0}' -f [guid]::NewGuid())
$null = New-Item -Path $ScenarioAppDataRoot -ItemType Directory -Force
$env:APPDATA = $ScenarioAppDataRoot
$env:XDG_CONFIG_HOME = $ScenarioAppDataRoot
$ScenarioConfigDirectory = Join-Path -Path $ScenarioAppDataRoot -ChildPath 'DLLPickle'
$null = New-Item -Path $ScenarioConfigDirectory -ItemType Directory -Force
$ScenarioConfig = [ordered]@{
    CheckForUpdates = $false
    ShowLogo = $false
    SkipLibraries = @()
}
$ScenarioConfig |
    ConvertTo-Json |
    Set-Content -LiteralPath (Join-Path -Path $ScenarioConfigDirectory -ChildPath 'config.json') -Encoding UTF8

$OutputDirectory = Split-Path -Path $Payload.OutputPath -Parent
if ($OutputDirectory -and -not (Test-Path -LiteralPath $OutputDirectory -PathType Container)) {
    $null = New-Item -Path $OutputDirectory -ItemType Directory -Force
}

$AdditionalModulePaths = @($Payload.AdditionalModulePath | Where-Object {
        -not [string]::IsNullOrWhiteSpace([string]$_)
    })
if ($AdditionalModulePaths.Count -gt 0) {
    $ExistingModulePaths = @($env:PSModulePath -split [System.IO.Path]::PathSeparator | Where-Object {
            -not [string]::IsNullOrWhiteSpace($_)
        })
    $env:PSModulePath = @($AdditionalModulePaths + $ExistingModulePaths) -join [System.IO.Path]::PathSeparator
}

function Get-DLLPickleScenarioAssemblySnapshot {
    [CmdletBinding()]
    param()

    [System.AppDomain]::CurrentDomain.GetAssemblies() |
        ForEach-Object {
            $AssemblyName = $_.GetName()
            $LoadContext = [System.Runtime.Loader.AssemblyLoadContext]::GetLoadContext($_)
            $Location = $null
            $GlobalAssemblyCache = $false
            try {
                $Location = $_.Location
            } catch {
                $Location = $null
            }
            try {
                $GlobalAssemblyCache = [bool]$_.GlobalAssemblyCache
            } catch {
                $GlobalAssemblyCache = $false
            }

            [PSCustomObject]@{
                Name                = $AssemblyName.Name
                Version             = if ($AssemblyName.Version) { $AssemblyName.Version.ToString() } else { $null }
                Location            = $Location
                GlobalAssemblyCache = $GlobalAssemblyCache
                FullName            = $_.FullName
                LoadContext         = if ($LoadContext -and $LoadContext.Name) { $LoadContext.Name } else { 'Default' }
                IsCollectible       = if ($LoadContext) { $LoadContext.IsCollectible } else { $false }
                Sha256              = if (-not [string]::IsNullOrWhiteSpace($Location) -and (Test-Path -LiteralPath $Location -PathType Leaf)) {
                    (Get-FileHash -LiteralPath $Location -Algorithm SHA256).Hash.ToLowerInvariant()
                } else {
                    $null
                }
            }
        } | Sort-Object -Property Name, Version, Location
}

function ConvertTo-DLLPickleScenarioText {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline)]
        [AllowNull()]
        [object]$InputObject
    )

    process {
        if ($null -eq $InputObject) {
            return $null
        }

        if ($InputObject -is [string]) {
            return $InputObject
        }

        if ($InputObject -is [System.Management.Automation.ErrorRecord]) {
            return ($InputObject | ConvertTo-DLLPickleScenarioError | ConvertTo-Json -Compress -Depth 4)
        }

        if ($InputObject -is [System.Exception]) {
            return ([PSCustomObject]@{
                    ExceptionType = $InputObject.GetType().FullName
                    Message       = $InputObject.Message
                } | ConvertTo-Json -Compress -Depth 4)
        }

        try {
            return ($InputObject | Select-Object -Property * | ConvertTo-Json -Compress -Depth 4)
        } catch {
            return $InputObject.ToString()
        }
    }
}

function ConvertTo-DLLPickleScenarioError {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )

    [PSCustomObject]@{
        ExceptionType = $ErrorRecord.Exception.GetType().FullName
        Message       = $ErrorRecord.Exception.Message
        FullyQualifiedErrorId = $ErrorRecord.FullyQualifiedErrorId
        ScriptStackTrace = $ErrorRecord.ScriptStackTrace
    }
}

$ScenarioModuleManifestPath = [string]$Payload.ModuleManifestPath
$ScenarioOutputPath = [string]$Payload.OutputPath
$RuntimeProfile = $null
if (-not [string]::IsNullOrWhiteSpace($ScenarioModuleManifestPath)) {
    $ScenarioModuleRoot = Split-Path -Path $ScenarioModuleManifestPath -Parent
    $RuntimePolicyPath = Join-Path -Path $ScenarioModuleRoot -ChildPath 'SupportedRuntimeProfiles.json'
    $RuntimeProfileResolverPath = Join-Path -Path $ScenarioModuleRoot -ChildPath 'Private/Get-DPRuntimeProfile.ps1'
    foreach ($RequiredRuntimeProfilePath in @($RuntimePolicyPath, $RuntimeProfileResolverPath)) {
        if (-not (Test-Path -LiteralPath $RequiredRuntimeProfilePath -PathType Leaf)) {
            throw "Scenario runtime-profile input was not found: $RequiredRuntimeProfilePath"
        }
    }
    . $RuntimeProfileResolverPath
    $RuntimeProfile = Get-DPRuntimeProfile -PolicyPath $RuntimePolicyPath -PowerShellVersion $PSVersionTable.PSVersion -DotNetMajor ([Environment]::Version.Major)
}
$Scenario = [ordered]@{
    InvocationId       = $Payload.InvocationId
    ScenarioName       = [string]$Payload.Name
    StartedAt          = [System.DateTimeOffset]::UtcNow.ToString('o')
    ModuleManifestPath = $ScenarioModuleManifestPath
    AdditionalModulePath = $AdditionalModulePaths
    Host               = [ordered]@{
        ProcessPath      = (Get-Process -Id $PID).Path
        PSVersion        = $PSVersionTable.PSVersion.ToString()
        PSEdition        = $PSVersionTable.PSEdition
        OS               = if ($PSVersionTable.ContainsKey('OS')) { $PSVersionTable.OS } else { [System.Environment]::OSVersion.VersionString }
        CLRVersion       = if ($PSVersionTable.ContainsKey('CLRVersion')) { $PSVersionTable.CLRVersion.ToString() } else { $null }
        RuntimeVersion   = [System.Environment]::Version.ToString()
        TargetFramework  = if ($RuntimeProfile) { [string]$RuntimeProfile.targetFramework } else { $null }
        SelectedBundlePath = if ($RuntimeProfile) {
            Join-Path -Path (Split-Path -Path $ScenarioModuleManifestPath -Parent) -ChildPath (Join-Path 'bin' $RuntimeProfile.targetFramework)
        } else {
            $null
        }
        PSHome           = $PSHOME
        Platform         = if ([Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([Runtime.InteropServices.OSPlatform]::Windows)) { 'windows' } elseif ([Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([Runtime.InteropServices.OSPlatform]::OSX)) { 'macos' } else { 'linux' }
        Architecture     = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString().ToLowerInvariant()
        PSModulePath     = $env:PSModulePath
        AppDataRoot      = $ScenarioAppDataRoot
    }
    InitialAssemblies  = @(Get-DLLPickleScenarioAssemblySnapshot)
    Steps              = [System.Collections.Generic.List[object]]::new()
}

function Assert-ScenarioPreload {
    Assert-UpdateFixture $ScenarioModuleManifestPath
    $script:GuardVerified = $true
}

$ScenarioFailed = $false
foreach ($Step in @($Payload.Steps)) {
    $AssembliesBefore = @(Get-DLLPickleScenarioAssemblySnapshot)
    $StepOutput = @()
    $StepError = $null
    $StepSucceeded = $true

    if ($Step.GuardPreload) {
        $script:GuardVerified = $false
        $PreviousProxy = [Net.Http.HttpClient]::DefaultProxy
        . $Payload.GuardPath
        Initialize-UpdateFixture $ScenarioAppDataRoot
    }
    try {
        $ScriptBlock = [scriptblock]::Create([string]$Step.Script)
        $StepOutput = @(& $ScriptBlock 3>&1 4>&1 5>&1 6>&1)
    } catch {
        $StepSucceeded = $false
        $ScenarioFailed = $true
        $StepError = ConvertTo-DLLPickleScenarioError -ErrorRecord $_
    } finally {
        if ($Step.GuardPreload) {
            [Net.Http.HttpClient]::DefaultProxy = $PreviousProxy
            Remove-Alias -Scope Script -Name Get-DPApplicationData, New-DPUpdateHttpHandler
            if (!$script:GuardVerified -or $script:FixtureAttempts) {
                throw "DLLPickle fixture guard failed. $($StepError.Message)"
            }
        }
    }

    $ImportResults = @(
        $StepOutput |
            Where-Object {
                $_ -and
                $_.PSObject.Properties.Name -contains 'Status' -and
                $_.PSObject.Properties.Name -contains 'DLLName'
            } |
            Select-Object -Property DLLName, AssemblyName, AssemblyVersion, Status, Error
    )

    $Scenario.Steps.Add([PSCustomObject]@{
            Name             = [string]$Step.Name
            Success          = $StepSucceeded
            Error            = $StepError
            Output           = @($StepOutput | ConvertTo-DLLPickleScenarioText)
            ImportResults    = $ImportResults
            AssembliesBefore = $AssembliesBefore
            AssembliesAfter  = @(Get-DLLPickleScenarioAssemblySnapshot)
        })

    if (-not $StepSucceeded -and [bool]$Step.StopOnError) {
        break
    }
}

$Scenario.CompletedAt = [System.DateTimeOffset]::UtcNow.ToString('o')
$Scenario.Success = -not $ScenarioFailed
$Scenario | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $Payload.OutputPath -Encoding UTF8

if ($ScenarioFailed) {
    exit 1
}

exit 0
'@

    $ChildScriptContent = $ChildScriptTemplate.Replace('__PAYLOAD__', $PayloadBase64)
    $ChildScriptPath = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('DLLPickleScenario-{0}.ps1' -f ([guid]::NewGuid()))

    try {
        Set-Content -LiteralPath $ChildScriptPath -Value $ChildScriptContent -Encoding UTF8 -Force
        $StartInfo = [System.Diagnostics.ProcessStartInfo]::new()
        $StartInfo.FileName = $ExecutableCommand.Source
        $StartInfo.UseShellExecute = $false
        $StartInfo.RedirectStandardOutput = $true
        $StartInfo.RedirectStandardError = $true
        $StartInfo.CreateNoWindow = $true
        [void]$StartInfo.ArgumentList.Add('-NoProfile')
        [void]$StartInfo.ArgumentList.Add('-File')
        [void]$StartInfo.ArgumentList.Add($ChildScriptPath)

        $Process = [System.Diagnostics.Process]::new()
        $Process.StartInfo = $StartInfo
        [void]$Process.Start()
        $StandardOutputTask = $Process.StandardOutput.ReadToEndAsync()
        $StandardErrorTask = $Process.StandardError.ReadToEndAsync()

        if ($TimeoutSeconds -gt 0) {
            if (-not $Process.WaitForExit($TimeoutSeconds * 1000)) {
                try {
                    $Process.Kill()
                } catch {
                    Write-Verbose "Failed to terminate timed-out scenario process $($Process.Id): $($_.Exception.Message)"
                }

                throw "Scenario '$Name' exceeded the $TimeoutSeconds second timeout."
            }
        } else {
            $Process.WaitForExit()
        }

        $Process.WaitForExit()
        $ProcessExitCode = $Process.ExitCode
        $ProcessOutput = @(
            if ($StandardOutputTask.Result) { $StandardOutputTask.Result }
            if ($StandardErrorTask.Result) { $StandardErrorTask.Result }
        )

        if (-not (Test-Path -LiteralPath $OutputPath -PathType Leaf)) {
            throw "Scenario '$Name' did not create an output file. Process output: $($ProcessOutput -join [Environment]::NewLine)"
        }

        $Result = Get-Content -LiteralPath $OutputPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if ($Result -isnot [PSCustomObject] -or $Result.InvocationId -isnot [string] -or
            $Result.InvocationId -cne $Payload.InvocationId) {
            throw "Scenario '$Name' did not produce fresh output. $($ProcessOutput -join [Environment]::NewLine)"
        }
        $Result | Add-Member -MemberType NoteProperty -Name ProcessExitCode -Value $ProcessExitCode -Force
        $Result | Add-Member -MemberType NoteProperty -Name ProcessOutput -Value @($ProcessOutput | ForEach-Object { $_.ToString() }) -Force
        return $Result
    } finally {
        Remove-Item -LiteralPath $ChildScriptPath -Force -ErrorAction SilentlyContinue
    }
}
