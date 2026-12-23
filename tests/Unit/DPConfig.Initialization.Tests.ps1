BeforeAll {
    . "$PSScriptRoot/../UpdateGuard.ps1"
    $OriginalProxy = [Net.Http.HttpClient]::DefaultProxy
    Enable-BlockedUpdateProxy
    # Load the real source initializer with filesystem and network boundaries confined to TestDrive.
    $Source = Join-Path $PSScriptRoot '../../src/DLLPickle'
    $ModulePath = Join-Path $TestDrive 'OfflinePreferences.psm1'
    Copy-Item "$Source/DLLPickle.psm1" $ModulePath
    $null = New-Item "$TestDrive/Public", "$TestDrive/Private" -ItemType Directory
    Copy-Item "$Source/Public/*-DPConfig.ps1" "$TestDrive/Public"
    Copy-Item "$Source/Private/Get-DPConfigPath.ps1", "$Source/Private/Get-DPDefaultConfig.ps1", "$Source/Private/Read-DPConfigFile.ps1", "$Source/Private/Write-DPConfigContent.ps1", "$Source/Private/Write-DPConfigFile.ps1", "$Source/Private/Test-DPVersion.ps1" "$TestDrive/Private"
    Set-Content "$TestDrive/Private/Offline.ps1" -Value '
        function Join-Path($Path, $ChildPath) {
            if ($ChildPath -eq "DLLPickle") {
                if ($IsMacOS -and -not [IO.Path]::IsPathFullyQualified([string]$env:XDG_CONFIG_HOME) -and
                    $Path -eq ("FileSystem::" + [Environment]::GetFolderPath("ApplicationData", "DoNotVerify"))) {
                    return "$PSScriptRoot/legacy"
                }
                return $PSScriptRoot
            }
            Microsoft.PowerShell.Management\Join-Path -Path $Path -ChildPath $ChildPath
        }
        function Get-Module($Name, [switch]$ListAvailable) {
            [PSCustomObject]@{ Version = [version]"1.0.0" }
        }
        Set-Alias New-DPUpdateHttpHandler Invoke-RestMethod
        function Invoke-RestMethod {
            Set-Content "$PSScriptRoot/lookup" -Value "attempted"
        }
    '
}

AfterAll {
    [Net.Http.HttpClient]::DefaultProxy = $OriginalProxy
}

Describe 'Source module initialization' -Tag Unit {
    BeforeEach {
        $script:PreviousXdg = $env:XDG_CONFIG_HOME
        $env:XDG_CONFIG_HOME = $TestDrive
    }

    AfterEach {
        $env:XDG_CONFIG_HOME = $PreviousXdg
        Remove-Module OfflinePreferences -Force -ErrorAction SilentlyContinue
        foreach ($File in 'config.json', 'legacy/config.json', 'lookup') {
            $Fixture = Join-Path "$TestDrive/Private" $File
            if ([IO.File]::Exists($Fixture)) { [IO.File]::Delete($Fixture) }
        }
    }

    if ($IsMacOS) {
        It 'suppresses automatic lookup for invalid legacy macOS preferences without migrating on import' {
            $env:XDG_CONFIG_HOME = $null
            $null = New-Item "$TestDrive/Private/legacy" -ItemType Directory
            Set-Content "$TestDrive/Private/legacy/config.json" -Value '{invalid'
            Import-Module $ModulePath -Force -ErrorAction Stop
            "$TestDrive/Private/lookup" | Should -Not -Exist
            "$TestDrive/Private/config.json" | Should -Not -Exist
        }
    }

    It 'skips automatic lookup on invalid preferences and keeps reset available' {
        Set-Content "$TestDrive/Private/config.json" -Value '{"CheckForUpdates":"false"}'
        Import-Module $ModulePath -Force -ErrorAction Stop
        "$TestDrive/Private/lookup" | Should -Not -Exist
        OfflinePreferences\Set-DPConfig -Reset -CheckForUpdates $false
        (OfflinePreferences\Get-DPConfig -ErrorAction Stop).CheckForUpdates | Should -BeFalse
    }

    It 'imports with enabled preferences without checking for updates' {
        Set-Content "$TestDrive/Private/config.json" -Value '{"CheckForUpdates":true}'
        Import-Module $ModulePath -Force -ErrorAction Stop
        "$TestDrive/Private/lookup" | Should -Not -Exist
    }

    It 'returns no object or announcement when confirmation is declined' {
        $Script = Join-Path $TestDrive 'Decline.ps1'
        Set-Content "$TestDrive/Private/config.json" -Value '{"CheckForUpdates":false}'
        Copy-Item "$PSScriptRoot/../UpdateGuard.ps1" $TestDrive
        Set-Content $Script -Value '
            $ErrorActionPreference = "Stop"
            . "$PSScriptRoot/UpdateGuard.ps1"
            Enable-BlockedUpdateProxy
            Import-Module "$PSScriptRoot/OfflinePreferences.psm1"
            $Output = @(Set-DPConfig -ShowLogo $false -Confirm -PassThru 6>&1)
            if ($Output.Count) { throw "Unexpected result" }
            if (-not (Get-DPConfig).ShowLogo) { throw "Preference changed" }
            "declined"
        '
        $Transcript = 'n' | & "$PSHOME/pwsh" -NoProfile -File $Script
        $LASTEXITCODE | Should -Be 0
        ($Transcript -join ' ') | Should -Match 'declined'
    }
}
