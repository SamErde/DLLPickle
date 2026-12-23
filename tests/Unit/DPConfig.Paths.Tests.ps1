BeforeAll {
    $Source = "$PSScriptRoot/../../src/DLLPickle"
    . "$Source/Private/Get-DPConfigPath.ps1"
    . "$Source/Private/Get-DPDefaultConfig.ps1"
    . "$Source/Private/Read-DPConfigFile.ps1"
    . "$Source/Private/Write-DPConfigContent.ps1"
    . "$Source/Private/Write-DPConfigFile.ps1"
    . "$Source/Public/Get-DPConfig.ps1"
    . "$Source/Public/Set-DPConfig.ps1"
}

Describe 'Per-user configuration paths' -Tag Unit {
    BeforeEach {
        $script:PreviousHome = $env:HOME
        $script:PreviousXdg = $env:XDG_CONFIG_HOME
        $FixtureRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $null = [IO.Directory]::CreateDirectory($FixtureRoot)
        $FixtureNativeDir = Join-Path $FixtureRoot 'Application Support/DLLPickle'
        $script:LegacyFile = Join-Path $FixtureNativeDir 'config.json'
        $script:DefaultDir = Join-Path $FixtureRoot '.config/DLLPickle'
        $Override = Join-Path $FixtureRoot 'profiles/space [one]'
        $env:XDG_CONFIG_HOME = $Override
        if (-not $IsWindows) { $env:HOME = $FixtureRoot }
        $Native = [Environment]::GetFolderPath('ApplicationData', 'DoNotVerify')
        # Redirect native profile paths and never let an unexpected lookup reach a real profile.
        Mock Join-Path {
            $BasePath = [string]$Path -replace '^FileSystem::', ''
            if (($IsWindows -or $IsMacOS) -and $BasePath -ceq $Native) { return $FixtureNativeDir }
            if ($BasePath -cnotin @($Override, [IO.Path]::Combine($FixtureRoot, '.config'))) {
                throw 'Unexpected configuration root.'
            }
            [IO.Path]::Combine($BasePath, $ChildPath)
        } -ParameterFilter { $ChildPath -eq 'DLLPickle' }
    }

    AfterEach {
        $env:XDG_CONFIG_HOME = $PreviousXdg
        $env:HOME = $PreviousHome
    }

    if (-not $IsWindows) {
        It 'uses a literal absolute XDG override and privately creates every missing directory after approval' {
            $null = [IO.Directory]::CreateDirectory($FixtureNativeDir)
            [IO.File]::WriteAllText($LegacyFile, '{"ShowLogo":false,"CheckForUpdates":false}')
            (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeTrue
            Set-DPConfig -ShowLogo $false -WhatIf
            [IO.Directory]::Exists("$FixtureRoot/profiles") | Should -BeFalse
            Set-DPConfig -ShowLogo $false
            foreach ($Path in "$FixtureRoot/profiles", $Override, "$Override/DLLPickle") {
                [IO.File]::GetUnixFileMode($Path) | Should -Be ([IO.UnixFileMode]'UserRead, UserWrite, UserExecute')
            }
            [IO.File]::Exists("$Override/DLLPickle/config.json") | Should -BeTrue
            (Get-DPConfig -ErrorAction Stop).CheckForUpdates | Should -BeFalse
            (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
        }

        It 'refuses a Unix backslash that would redirect a read or write to another profile' {
            $Override = "$FixtureRoot/profile\one"
            $env:XDG_CONFIG_HOME = $Override
            $Other = "$FixtureRoot/profile/one/DLLPickle"
            foreach ($Base in $Override, "$FixtureRoot/profile/one") {
                $null = [IO.Directory]::CreateDirectory("$Base/DLLPickle")
                [IO.File]::WriteAllText("$Base/DLLPickle/config.json", '{"CheckForUpdates":false}')
            }
            $Failure = { Get-DPConfig -ErrorAction Stop } | Should -Throw -ErrorId 'DPConfigReadFailed,Get-DPConfig' -PassThru
            $Failure.Exception.InnerException.Message | Should -Match 'backslash'
            { Set-DPConfig -Reset } | Should -Throw -ExpectedMessage '*backslash*'
            [IO.File]::ReadAllText("$Other/config.json") | Should -BeExactly '{"CheckForUpdates":false}'
            [IO.File]::ReadAllText("$Override/DLLPickle/config.json") | Should -BeExactly '{"CheckForUpdates":false}'
        }

        It 'does not treat an obstructed primary path as a missing configuration' {
            $null = [IO.Directory]::CreateDirectory($Override)
            [IO.File]::WriteAllText("$Override/DLLPickle", 'blocked')
            { Get-DPConfig -ErrorAction Stop } | Should -Throw -ErrorId 'DPConfigReadFailed,Get-DPConfig'
            { Set-DPConfig -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigReadFailed,Set-DPConfig'
            [IO.File]::ReadAllText("$Override/DLLPickle") | Should -BeExactly 'blocked'
        }

        It 'does not expand the configuration filename with a caller Resolve default' {
            $PSDefaultParameterValues = @{ 'Join-Path:Resolve' = $true }
            Set-DPConfig -Reset -ShowLogo $false -ErrorAction Stop
            (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
        }

        It 'leaves the existing base and configuration directory permissions unchanged' {
            $null = [IO.Directory]::CreateDirectory("$Override/DLLPickle")
            [IO.File]::SetUnixFileMode($Override, [IO.UnixFileMode]'UserRead, UserWrite, UserExecute, GroupRead, GroupExecute')
            [IO.File]::SetUnixFileMode("$Override/DLLPickle", [IO.UnixFileMode]'UserRead, UserWrite, UserExecute, GroupExecute')
            Set-DPConfig -Reset
            [IO.File]::GetUnixFileMode($Override) | Should -Be ([IO.UnixFileMode]'UserRead, UserWrite, UserExecute, GroupRead, GroupExecute')
            [IO.File]::GetUnixFileMode("$Override/DLLPickle") | Should -Be ([IO.UnixFileMode]'UserRead, UserWrite, UserExecute, GroupExecute')
        }

        It 'uses HOME/.config when XDG_CONFIG_HOME is <Kind>' -ForEach @(
            @{ Kind = 'unset'; Setting = $null }
            @{ Kind = 'empty'; Setting = '' }
            @{ Kind = 'relative'; Setting = 'relative-dir' }
        ) {
            $env:XDG_CONFIG_HOME = $Setting
            (Get-DPConfig -ErrorAction Stop).CheckForUpdates | Should -BeFalse
            Set-DPConfig -CheckForUpdates $true -WhatIf
            [IO.Directory]::Exists("$FixtureRoot/.config") | Should -BeFalse
            Set-DPConfig -CheckForUpdates $true
            [IO.File]::Exists("$DefaultDir/config.json") | Should -BeTrue
            (Get-DPConfig -ErrorAction Stop).CheckForUpdates | Should -BeTrue
        }
    } else {
        It 'uses roaming ApplicationData despite an XDG override on Windows' {
            Set-DPConfig -ShowLogo $false
            [IO.File]::Exists($LegacyFile) | Should -BeTrue
            [IO.Directory]::Exists($Override) | Should -BeFalse
            (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
        }
    }

    Context 'Legacy macOS preferences' {
        BeforeEach {
            $env:XDG_CONFIG_HOME = $null
            $Primary = Join-Path $DefaultDir 'config.json'
            if (-not $IsMacOS) {
                # Exercise the same migration through both public commands on non-Apple hosts.
                Mock Get-DPConfigPath {
                    if ($LegacyMacOS) { return [PSCustomObject]@{ File = $LegacyFile } }
                    [PSCustomObject]@{ Directory = $DefaultDir; File = $Primary; CheckLegacy = $true }
                }
            }
            $null = [IO.Directory]::CreateDirectory($FixtureNativeDir)
            $Legacy = '{"CheckForUpdates":false,"SkipLibraries":["Legacy.dll"],"Future":{"v":5}}'
            [IO.File]::WriteAllText($LegacyFile, $Legacy)
        }

        It 'reads legacy preferences only until the first successful XDG save' {
            $Old = Get-DPConfig -ErrorAction Stop
            $Old.CheckForUpdates | Should -BeFalse
            $Old.SkipLibraries | Should -Be @('Legacy.dll')
            Set-DPConfig -ShowLogo $false -WhatIf
            [IO.Directory]::Exists($DefaultDir) | Should -BeFalse
            Set-DPConfig -ShowLogo $false
            $Saved = [IO.File]::ReadAllText("$DefaultDir/config.json") | ConvertFrom-Json
            $Saved.Future.v | Should -Be 5
            $Saved.CheckForUpdates | Should -BeFalse
            $Saved.SkipLibraries | Should -Be @('Legacy.dll')
            (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
            [IO.File]::ReadAllText($LegacyFile) | Should -BeExactly $Legacy
        }

        It 'reports the invalid legacy source and only resets the new file' {
            $env:XDG_CONFIG_HOME = 'relative'
            [IO.File]::WriteAllText($LegacyFile, '{invalid')
            $Failure = { Get-DPConfig -ErrorAction Stop } | Should -Throw -ErrorId 'DPConfigReadFailed,Get-DPConfig' -PassThru
            $Failure.TargetObject | Should -BeExactly $LegacyFile
            $Failure = { Set-DPConfig -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigReadFailed,Set-DPConfig' -PassThru
            $Failure.TargetObject | Should -BeExactly $LegacyFile
            [IO.Directory]::Exists($DefaultDir) | Should -BeFalse
            Set-DPConfig -Reset
            (Get-DPConfig -ErrorAction Stop).CheckForUpdates | Should -BeFalse
            [IO.File]::ReadAllText($LegacyFile) | Should -BeExactly '{invalid'
        }

        It 'never falls back to legacy preferences for a <Kind> primary' -ForEach @(
            @{ Kind = 'malformed' }
            @{ Kind = 'denied' }
        ) {
            $null = [IO.Directory]::CreateDirectory($DefaultDir)
            if ($Kind -eq 'denied') {
                [IO.File]::WriteAllText($Primary, '{}')
                Mock Get-Content { throw [UnauthorizedAccessException]::new('Denied') } -ParameterFilter { $LiteralPath -eq "FileSystem::$Primary" }
            } else {
                [IO.File]::WriteAllText($Primary, '{invalid')
            }
            $Bytes = [IO.File]::ReadAllBytes($Primary)
            { Get-DPConfig -ErrorAction Stop } | Should -Throw -ErrorId 'DPConfigReadFailed,Get-DPConfig'
            { Set-DPConfig -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigReadFailed,Set-DPConfig'
            [IO.File]::ReadAllBytes($Primary) | Should -Be $Bytes
            [IO.File]::ReadAllText($LegacyFile) | Should -BeExactly $Legacy
        }
    }
}

if (-not $IsWindows) {
    Describe 'Literal Unix configuration paths' -Tag Unit {
        It 'reads and updates an XDG directory containing a double colon without provider redirection' {
            $Previous = $env:XDG_CONFIG_HOME
            $Override = [IO.Path]::Combine($TestDrive, 'profile::one')
            $File = [IO.Path]::Combine($Override, 'DLLPickle', 'config.json')
            try {
                $env:XDG_CONFIG_HOME = $Override
                (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeTrue
                Set-DPConfig -ShowLogo $false -WhatIf
                [IO.Directory]::Exists($Override) | Should -BeFalse
                Set-DPConfig -ShowLogo $false
                [IO.File]::Exists($File) | Should -BeTrue
                (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
                [IO.File]::WriteAllText($File, '{"ShowLogo":false,"Future":7}')
                Set-DPConfig -CheckForUpdates $false
                $Saved = [IO.File]::ReadAllText($File) | ConvertFrom-Json
                $Saved.Future | Should -Be 7
                $Saved.ShowLogo | Should -BeFalse
                $Saved.CheckForUpdates | Should -BeFalse
                [IO.Directory]::GetFileSystemEntries($TestDrive) | Should -Be @($Override)
                [IO.Directory]::GetFileSystemEntries("$Override/DLLPickle") | Should -Be @($File)
            } finally {
                $env:XDG_CONFIG_HOME = $Previous
            }
        }
    }
}

if ($IsWindows -or $IsMacOS) {
    Describe 'Native configuration roots' -Tag Unit {
        BeforeEach {
            $script:PreviousXdg = $env:XDG_CONFIG_HOME
            $script:PreviousHome = $env:HOME
            $env:XDG_CONFIG_HOME = $null
            $env:HOME = $TestDrive
        }

        AfterEach {
            $env:XDG_CONFIG_HOME = $script:PreviousXdg
            $env:HOME = $script:PreviousHome
        }

        It 'refuses an <Kind> ApplicationData root before using it' -ForEach @(
            @{ Kind = 'empty'; InvalidRoot = '' }
            @{ Kind = 'unqualified'; InvalidRoot = 'relative' }
        ) {
            $AllowedRoot = "FileSystem::$TestDrive/.config"
            Mock Get-DPApplicationData { $InvalidRoot }
            Mock Join-Path { throw 'Unexpected profile access.' } -ParameterFilter {
                $ChildPath -eq 'DLLPickle' -and ($IsWindows -or $Path -cne $AllowedRoot)
            }
            (Get-DPConfig -ErrorAction SilentlyContinue -ErrorVariable Failure).ShowLogo | Should -BeTrue
            $Failure[-1].FullyQualifiedErrorId | Should -Be 'DPConfigReadFailed,Get-DPConfig'
            $Stopped = { Get-DPConfig -ErrorAction Stop } | Should -Throw -ErrorId 'DPConfigReadFailed,Get-DPConfig' -PassThru
            $Stopped.Exception.InnerException.Message | Should -Match 'absolute ApplicationData'
            if ($IsWindows) {
                { Set-DPConfig -Reset -PassThru } | Should -Throw -ExpectedMessage '*absolute ApplicationData*'
                { Set-DPConfig -ShowLogo $false } | Should -Throw -ExpectedMessage '*absolute ApplicationData*'
            } else {
                $Edit = { Set-DPConfig -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigReadFailed,Set-DPConfig' -PassThru
                $Edit.Exception.InnerException.Message | Should -Match 'absolute ApplicationData'
            }
            Should -Invoke Join-Path -Times 0 -Exactly -ParameterFilter {
                $ChildPath -eq 'DLLPickle' -and ($IsWindows -or $Path -cne $AllowedRoot)
            }
            [IO.Directory]::Exists("$TestDrive/.config") | Should -BeFalse
        }

        if ($IsMacOS) {
            It 'previews, resets and edits the default XDG file without consulting Application Support' {
                Mock Get-DPApplicationData { throw 'Unexpected native lookup.' }
                Set-DPConfig -ShowLogo $false -WhatIf
                [IO.Directory]::Exists("$TestDrive/.config") | Should -BeFalse
                Set-DPConfig -Reset -ShowLogo $false
                Set-DPConfig -CheckForUpdates $false
                (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
                [IO.File]::Exists("$TestDrive/.config/DLLPickle/config.json") | Should -BeTrue
                Should -Invoke Get-DPApplicationData -Times 0 -Exactly
            }

            It 'uses explicit XDG preferences without consulting Application Support' {
                Mock Get-DPApplicationData { throw 'Unexpected native lookup.' }
                $env:XDG_CONFIG_HOME = $TestDrive
                Set-DPConfig -ShowLogo $false
                (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
                [IO.File]::Exists("$TestDrive/DLLPickle/config.json") | Should -BeTrue
                Should -Invoke Get-DPApplicationData -Times 0 -Exactly
            }
        }
    }
}
