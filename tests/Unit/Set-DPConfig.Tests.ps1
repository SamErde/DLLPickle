BeforeAll {
    . "$PSScriptRoot/../../src/DLLPickle/Private/Get-DPConfigPath.ps1"
    . "$PSScriptRoot/../../src/DLLPickle/Private/Get-DPDefaultConfig.ps1"
    . "$PSScriptRoot/../../src/DLLPickle/Private/Read-DPConfigFile.ps1"
    . "$PSScriptRoot/../../src/DLLPickle/Private/Write-DPConfigContent.ps1"
    . "$PSScriptRoot/../../src/DLLPickle/Private/Write-DPConfigFile.ps1"
    Set-Location -Path $PSScriptRoot
    . (Resolve-Path ([System.IO.Path]::Combine('..', '..', 'src', 'DLLPickle', 'Public', 'Set-DPConfig.ps1')))
}

Describe 'Set-DPConfig' -Tag 'Unit' {
    BeforeEach {
        $PreferenceDir = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $null = [IO.Directory]::CreateDirectory($PreferenceDir)
        Mock Join-Path { $PreferenceDir } -ParameterFilter { $ChildPath -eq 'DLLPickle' }
    }

    Context 'Parameter metadata' {
        It 'Exposes expected parameters' {
            $Command = Get-Command -Name Set-DPConfig

            $Command.Parameters.Keys | Should -Contain 'CheckForUpdates'
            $Command.Parameters.Keys | Should -Contain 'ShowLogo'
            $Command.Parameters.Keys | Should -Contain 'SkipLibraries'
            $Command.Parameters.Keys | Should -Contain 'Reset'
            $Command.Parameters.Keys | Should -Contain 'PassThru'
        }

        It 'Uses switch parameters where expected' {
            $Command = Get-Command -Name Set-DPConfig

            $Command.Parameters['Reset'].SwitchParameter | Should -BeTrue
            $Command.Parameters['PassThru'].SwitchParameter | Should -BeTrue
        }
    }

    Context 'When no configuration file exists' {
        BeforeEach {
            Mock -CommandName Test-Path -MockWith { $false }
            $PreferenceDir = Join-Path $PreferenceDir 'missing'
            Mock -CommandName Write-DPConfigContent -MockWith {}
            Mock -CommandName Write-Host -MockWith {}
        }

        It 'Creates defaults, applies updates, and writes configuration' {
            $Result = Set-DPConfig -ShowLogo $false -PassThru

            $Result | Should -Not -BeNullOrEmpty
            $Result.CheckForUpdates | Should -BeFalse
            $Result.ShowLogo | Should -BeFalse
            @($Result.SkipLibraries | Where-Object { $null -ne $_ }) | Should -HaveCount 0

            [IO.Directory]::Exists($PreferenceDir) | Should -BeTrue
            Assert-MockCalled -CommandName Write-DPConfigContent -Times 1 -Exactly
        }

        It 'Writes configuration content through the reserved file stream' {
            $null = Set-DPConfig -ShowLogo $false -PassThru

            Assert-MockCalled -CommandName Write-DPConfigContent -ParameterFilter {
                $Stream -is [IO.FileStream] -and $null -ne $JsonContent
            } -Times 1 -Exactly
        }
    }

    Context 'When configuration file exists and is valid' {
        BeforeEach {
            Mock -CommandName Test-Path -MockWith {
                param(
                    [string]$LiteralPath,
                    [Microsoft.PowerShell.Commands.TestPathType]$PathType
                )
                [void]$LiteralPath
                [void]$PathType
                $true
            }
            Mock -CommandName Get-Content -MockWith {
                [Text.Encoding]::UTF8.GetBytes('{"CheckForUpdates":false,"ShowLogo":false,"SkipLibraries":["a.dll","b.dll"]}')
            }
            Mock -CommandName Write-DPConfigContent -MockWith {}
            Mock -CommandName Write-Host -MockWith {}
        }

        It 'Updates only provided values and preserves others' {
            $Result = Set-DPConfig -ShowLogo $true -PassThru

            $Result.CheckForUpdates | Should -BeFalse
            $Result.ShowLogo | Should -BeTrue
            $Result.SkipLibraries | Should -Be @('a.dll', 'b.dll')

            Assert-MockCalled -CommandName Get-Content -Times 1 -Exactly
            Assert-MockCalled -CommandName Write-DPConfigContent -Times 1 -Exactly
        }
    }

    Context 'When existing configuration content is invalid' {
        BeforeEach {
            Mock -CommandName Test-Path -MockWith {
                param(
                    [string]$LiteralPath,
                    [Microsoft.PowerShell.Commands.TestPathType]$PathType
                )
                [void]$LiteralPath
                [void]$PathType
                $true
            }
            Mock -CommandName Get-Content -MockWith { [Text.Encoding]::UTF8.GetBytes('{invalid json}') }
            Mock -CommandName ConvertFrom-Json -MockWith { throw 'Invalid JSON' }
            Mock -CommandName Write-DPConfigContent -MockWith {}
            Mock -CommandName Write-Host -MockWith {}
        }

        It 'terminates without replacing invalid JSON even with error display suppressed' {
            { Set-DPConfig -CheckForUpdates $false -PassThru -ErrorAction SilentlyContinue } |
                Should -Throw -ErrorId 'DPConfigReadFailed,Set-DPConfig'
            Assert-MockCalled -CommandName Write-DPConfigContent -Times 0 -Exactly
        }
    }

    Context 'When reset is requested with WhatIf' {
        BeforeEach {
            Mock -CommandName Test-Path -MockWith { $true }
            Mock -CommandName Write-DPConfigContent -MockWith {}
            Mock -CommandName Write-Host -MockWith {}
        }

        It 'Does not write configuration when ShouldProcess is declined' {
            $null = Set-DPConfig -Reset -WhatIf

            Assert-MockCalled -CommandName Write-DPConfigContent -Times 0 -Exactly
        }
    }

    Context 'Help metadata' {
        It 'explains how to recover when Linux cannot read the saved file' {
            $ResetHelp = Get-Help Set-DPConfig -Parameter Reset
            $ResetHelp.Description.Text -join ' ' | Should -Match 'restore read access'
        }

        It 'Includes comment-based help sections' {
            $Help = Get-Help -Name Set-DPConfig -Full

            $Help.Synopsis | Should -Not -BeNullOrEmpty
            $Help.Description.Text | Should -Not -BeNullOrEmpty
            $Help.Examples.Example | Should -Not -BeNullOrEmpty
        }
    }
}
