BeforeAll {
    function Invoke-PreloadFixture {
        param([scriptblock]$Scenario)

        # Assemblies persist for the life of the process. Each scenario gets a fresh host.
        $Root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = New-Item $Root -ItemType Directory
        $ScriptPath = Join-Path $Root 'Scenario.ps1'
        $Setup = {
            param($Source)
            $ErrorActionPreference = 'Stop'
            $PSModuleRoot = $PSScriptRoot
            . "$Source/Private/Get-DPRuntimeProfile.ps1"
            . "$Source/Private/Resolve-DPDLLLoadOrder.ps1"
            . "$Source/Private/Get-DPPreloadPlan.ps1"
            . "$Source/Private/Invoke-DPPreload.ps1"
            . "$Source/Public/Import-DPLibrary.ps1"
            Copy-Item "$Source/SupportedRuntimeProfiles.json" $PSModuleRoot
            $Policy = Join-Path $PSModuleRoot 'SupportedRuntimeProfiles.json'
            $Framework = (Get-DPRuntimeProfile -PolicyPath $Policy).targetFramework
            $Bin = New-Item "$PSModuleRoot/bin/$Framework" -ItemType Directory -Force
            $File = Join-Path $Bin 'Fixture.dll'
            $Skip = @()
            function Get-DPConfig { [PSCustomObject]@{ ShowLogo = $false; SkipLibraries = $Skip } }
            function Invoke-DPConflictCheck {}
        }
        Set-Content -LiteralPath $ScriptPath -Value @($Setup.ToString(), $Scenario.ToString())
        $Source = (Resolve-Path "$PSScriptRoot/../../src/DLLPickle").Path
        $Output = @(& (Join-Path $PSHOME 'pwsh') -NoProfile -NonInteractive -File $ScriptPath $Source 2>&1)
        $LASTEXITCODE | Should -Be 0 -Because ($Output -join [Environment]::NewLine)
        $Output | ConvertFrom-Json
    }
}

Describe 'Import-DPLibrary evidence' -Tag Unit {
    It 'identifies SkipLibraries when every candidate is excluded' {
        $Result = Invoke-PreloadFixture {
            Copy-Item ([string].Assembly.Location) $File
            $Skip = @('Fixture.dll')
            try {
                Import-DPLibrary -SuppressLogo
            } catch {
                $_.Exception.Message | ConvertTo-Json
            }
        }
        $Result | Should -Match 'SkipLibraries'
    }

    It 'distinguishes runtime provision from observation in the default context' {
        $Result = Invoke-PreloadFixture {
            $Loaded = [System.Runtime.Loader.AssemblyLoadContext]::Default.Assemblies.GetName().Name
            $Runtime = [AppContext]::GetData('TRUSTED_PLATFORM_ASSEMBLIES') -split [IO.Path]::PathSeparator |
                Where-Object { [IO.Path]::GetFileNameWithoutExtension($_) -notin $Loaded } |
                Select-Object -First 1
            Copy-Item -LiteralPath $Runtime -Destination $File
            $Row = Import-DPLibrary -SuppressLogo
            [PSCustomObject]@{
                Row = $Row
                Candidate = $File
                Loaded = $Row.AssemblyName -in [System.Runtime.Loader.AssemblyLoadContext]::Default.Assemblies.GetName().Name
            } | ConvertTo-Json -Depth 4
        }
        $Result.Loaded | Should -BeFalse
        $Result.Row.Status | Should -Be 'Runtime Provided'
        $Result.Row.LoadContext | Should -BeNullOrEmpty
        $Result.Row.AttemptCount | Should -Be 0
        $Result.Row.Path | Should -Be $Result.Candidate
    }

    It 'ignores an identically named private context and recognizes the next default load' {
        $Result = Invoke-PreloadFixture {
            Add-Type 'public class PrivateFixture {}' -OutputAssembly $File
            $Private = [System.Runtime.Loader.AssemblyLoadContext]::new('Default', $true)
            $Identity = $Private.LoadFromAssemblyPath($File).FullName
            $First = Import-DPLibrary -SuppressLogo
            $Second = Import-DPLibrary -SuppressLogo
            [PSCustomObject]@{
                Rows = @($First, $Second)
                Observed = $Identity -in [System.Runtime.Loader.AssemblyLoadContext]::Default.Assemblies.FullName
                Candidate = $File
            } | ConvertTo-Json -Depth 4
        }
        $Result.Observed | Should -BeTrue
        $Result.Rows.Status | Should -Be @('Imported', 'Already Loaded')
        $Result.Rows.AttemptCount | Should -Be @(1, 0)
        $Result.Rows.LoadContext | Should -Be @('Default', 'Default')
        $Result.Rows.Path | Should -Be @($Result.Candidate, $Result.Candidate)
    }

    It 'rejects nonterminating errors and silent loader returns without a matching load' {
        $Result = Invoke-PreloadFixture {
            Add-Type 'public class LoaderFixture {}' -OutputAssembly $File
            Set-Alias -Name Add-Type -Value Invoke-FixtureLoad -Scope Local
            function Invoke-FixtureLoad {
                [CmdletBinding()]
                param([Alias('LiteralPath')]$Path)
                if ($ReportError) {
                    Write-Error "controlled loader error at $Path" -ErrorId FixtureLoadFailed
                }
            }
            $ReportError = $true
            $Reported = Import-DPLibrary -ErrorAction Continue -WarningAction SilentlyContinue 2>$null
            $ReportError = $false
            $Silent = Import-DPLibrary -ErrorAction Stop -WarningAction SilentlyContinue
            @($Reported, $Silent) | ConvertTo-Json -Depth 3
        }
        $Result.Status | Should -Be @('Failed', 'Failed')
        $Result[0].ErrorId | Should -BeLike 'FixtureLoadFailed*'
        $Result[0].Error | Should -Match 'controlled loader error'
        $Result[1].Error | Should -Match 'default load context'
        $Result.AttemptCount | Should -Be @(1, 1)
        $Result[0].Path | Should -BeLike '*Fixture.dll'
        $Result[0].LoadContext | Should -BeNullOrEmpty
    }

    It 'requires a clean retry after registration and preserves loader details on exhaustion' {
        $Result = Invoke-PreloadFixture {
            Add-Type 'public class RetryFixture {}' -OutputAssembly $File
            Set-Alias -Name Add-Type -Value Invoke-FixtureLoad -Scope Local
            function Invoke-FixtureLoad {
                [CmdletBinding()]
                param([Alias('LiteralPath')]$Path)
                $script:Calls++
                $null = [System.Runtime.Loader.AssemblyLoadContext]::Default.LoadFromAssemblyPath($Path)
                throw [Reflection.ReflectionTypeLoadException]::new([type[]]@($null), [Exception[]]@(
                    [InvalidOperationException]::new('missing fixture dependency')
                ))
            }
            $Row = Import-DPLibrary -WarningAction SilentlyContinue -WarningVariable Warnings
            [PSCustomObject]@{
                Calls = $Calls
                Status = $Row.Status
                Attempts = $Row.AttemptCount
                Context = $Row.LoadContext
                ErrorId = $Row.ErrorId
                Error = $Row.Error
                Detail = @($Row.LoaderExceptions)[0].Message
                Warnings = $Warnings.Count
            } | ConvertTo-Json
        }
        $Result.Calls | Should -Be 5
        $Result.Status | Should -Be 'Failed'
        $Result.Attempts | Should -Be 5
        $Result.Context | Should -Be 'Default'
        $Result.ErrorId | Should -Not -BeNullOrEmpty
        $Result.Error | Should -Match 'missing fixture dependency'
        $Result.Detail | Should -Be 'missing fixture dependency'
        $Result.Warnings | Should -Be 1
    }

    It 'keeps same-named candidates separate when one recovers and one exhausts retries' {
        $Result = Invoke-PreloadFixture {
            $Other = Join-Path (New-Item "$Bin/other" -ItemType Directory) 'Fixture.dll'
            Add-Type 'public class RecoveryFixture {}' -OutputAssembly $File
            Add-Type 'public class BrokenFixture {}' -OutputAssembly $Other
            Set-Alias -Name Add-Type -Value Invoke-FixtureLoad -Scope Local
            function Invoke-FixtureLoad {
                [CmdletBinding()]
                param([Alias('LiteralPath')]$Path)
                if ($Path -eq $File) {
                    $null = [System.Runtime.Loader.AssemblyLoadContext]::Default.LoadFromAssemblyPath($Path)
                    if (++$script:Recovered -gt 1) { return }
                }
                throw [Reflection.ReflectionTypeLoadException]::new([type[]]@($null), [Exception[]]@(
                    [InvalidOperationException]::new("failure at $Path")
                ))
            }
            $Rows = @(Import-DPLibrary -ShowLoaderExceptions -ErrorAction Stop -WarningAction SilentlyContinue -WarningVariable Warnings)
            [PSCustomObject]@{
                Status = $Rows.Status
                Attempts = $Rows.AttemptCount
                Paths = $Rows.Path
                Expected = @($File, $Other)
                Detail = @($Rows[1].LoaderExceptions)[0].Message
                Warnings = $Warnings -join ' '
            } | ConvertTo-Json
        }
        $Result.Status | Should -Be @('Imported', 'Failed')
        $Result.Attempts | Should -Be @(2, 5)
        $Result.Paths | Should -Be $Result.Expected
        $Result.Detail | Should -Be "failure at $($Result.Expected[1])"
        $Result.Warnings | Should -Match 'Loader Exceptions'
        $Result.Warnings | Should -Not -Match ([regex]::Escape($Result.Expected[0]))
    }

    It 'returns only preload rows when a caller enables Add-Type PassThru by default' {
        $Result = Invoke-PreloadFixture {
            Add-Type 'public class CallerDefaultFixture {}' -OutputAssembly $File
            $PSDefaultParameterValues = @{ 'Add-Type:PassThru' = $true }
            $Rows = @(Import-DPLibrary -SuppressLogo)
            [PSCustomObject]@{ Count = $Rows.Count; Status = $Rows[-1].Status } | ConvertTo-Json
        }
        $Result.Count | Should -Be 1
        $Result.Status | Should -Be 'Imported'
    }
}
