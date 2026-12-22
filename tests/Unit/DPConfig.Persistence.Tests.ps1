BeforeAll {
    . "$PSScriptRoot/../../src/DLLPickle/Private/Get-DPDefaultConfig.ps1"
    . "$PSScriptRoot/../../src/DLLPickle/Private/Read-DPConfigFile.ps1"
    $Source = Join-Path $PSScriptRoot '../../src/DLLPickle'
    . "$Source/Public/Get-DPConfig.ps1"
    . "$Source/Public/Set-DPConfig.ps1"
}

Describe 'DLLPickle preferences on disk' -Tag Unit {
    BeforeEach {
        $Directory = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $script:File = Join-Path $Directory 'config.json'
        Mock Join-Path { $Directory } -ParameterFilter { $ChildPath -eq 'DLLPickle' }
    }

    It 'resets a damaged file and applies bound preferences before saving' {
        $null = New-Item -Path $Directory -ItemType Directory
        Set-Content -LiteralPath $File -Value '{invalid'
        $Saved = @(Set-DPConfig -Reset -ShowLogo $false -SkipLibraries 'Example.dll' -PassThru)
        $Saved.Count | Should -Be 1
        $Saved[0].ShowLogo | Should -BeFalse
        $Read = Get-DPConfig -ErrorAction Stop
        $Read.CheckForUpdates | Should -BeTrue
        $Read.ShowLogo | Should -BeFalse
        $Read.SkipLibraries.GetType() | Should -Be ([string[]])
        $Read.SkipLibraries | Should -Be @('Example.dll')
    }

    It 'returns fresh, typed defaults on first use and after a read failure' {
        $First = Get-DPConfig -ErrorAction Stop
        $First.ShowLogo = $false
        $null = New-Item -Path $Directory -ItemType Directory
        Set-Content -LiteralPath $File -Value 'null'
        $Fallback = Get-DPConfig -ErrorAction SilentlyContinue
        $Fallback.ShowLogo | Should -BeTrue
        foreach ($Result in $First, $Fallback) {
            $Result.PSObject.Properties.Name | Should -HaveCount 3
            $Result.ShowLogo | Should -BeOfType [bool]
            $Result.CheckForUpdates | Should -BeOfType [bool]
            $Result.SkipLibraries.GetType() | Should -Be ([string[]])
            $Result.SkipLibraries.Count | Should -Be 0
        }
    }

    It 'leaves the original bytes intact on invalid settings' {
        $Json = '{"CheckForUpdates":"false"}'
        $null = New-Item -Path $Directory -ItemType Directory
        [IO.File]::WriteAllText($File, $Json)
        { Set-DPConfig -ShowLogo $false -PassThru -ErrorAction SilentlyContinue } |
            Should -Throw -ErrorId 'DPConfigReadFailed,Set-DPConfig'
        [IO.File]::ReadAllText($File) | Should -BeExactly $Json
    }

    It 'keeps unknown JSON, disabled checks and legacy exclusions without exposing future fields' {
        $null = New-Item -Path $Directory -ItemType Directory
        $Future = '{"date":"2026-11-06T00:00:00Z","nested":[[false,null],12345678901234567890123456789]}'
        $Json = '{"checkforupdates":false,"SkipLibraries":["","*.dll","dir/a.dll"],"Future":' + $Future + ',"future":null,}'
        [IO.File]::WriteAllText($File, $Json)
        $Saved = Set-DPConfig -ShowLogo $false -PassThru
        $Saved.PSObject.Properties.Name | Should -HaveCount 3
        $Result = Get-DPConfig -ErrorAction Stop
        $Result.CheckForUpdates | Should -BeFalse
        $Result.ShowLogo | Should -BeFalse
        $Result.SkipLibraries | Should -Be @('', '*.dll', 'dir/a.dll')
        $Document = [System.Text.Json.JsonDocument]::Parse([IO.File]::ReadAllText($File))
        try {
            $Document.RootElement.GetProperty('Future').GetRawText() | Should -BeExactly $Future
            $Document.RootElement.GetProperty('future').GetRawText() | Should -BeExactly 'null'
        } finally {
            $Document.Dispose()
        }
    }

    It 'previews an ordinary update without a result, announcement or directory' {
        @(Set-DPConfig -ShowLogo $false -WhatIf -PassThru 6>&1) | Should -HaveCount 0
        @(Set-DPConfig -ShowLogo $false -WhatIf 6>&1) | Should -HaveCount 0
        @(Set-DPConfig -Reset -WhatIf -PassThru 6>&1) | Should -HaveCount 0
        $Directory | Should -Not -Exist
    }

    It 'persists exactly once under conflicting nested command defaults' {
        $PSDefaultParameterValues = @{
            'New-Item:WhatIf' = $true
            'Set-Content:WhatIf' = $true
            'Set-Content:PassThru' = $true
        }
        $Saved = @(Set-DPConfig -ShowLogo $false -PassThru)
        $Saved.Count | Should -Be 1
        $Saved[0].SkipLibraries.GetType() | Should -Be ([string[]])
        (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
    }

    It 'saves silently unless PassThru or verbose feedback is requested' {
        @(Set-DPConfig -CheckForUpdates $false 6>&1) | Should -HaveCount 0
        (Get-DPConfig -ErrorAction Stop).CheckForUpdates | Should -BeFalse
    }

    It 'requires a preference or explicit reset before creating anything' {
        { Set-DPConfig -Reset:$false -PassThru } | Should -Throw '*-Reset*'
        { Set-DPConfig } | Should -Throw '*-Reset*'
        $Directory | Should -Not -Exist
    }

    It 'rejects an entire replacement list if a new entry is not a literal DLL name' {
        foreach ($Name in '', ' ', '.dll', 'no.txt', '../a.dll', 'C:a.dll', 'dir\a.dll', '*.dll', 'a?.dll', '[ab].dll') {
            { Set-DPConfig -Reset -SkipLibraries @('ok.dll', $Name) } | Should -Throw -Because "invalid name '$Name'"
        }
        $Directory | Should -Not -Exist
    }

    It 'keeps first spellings in order and accepts an empty list to clear them' {
        $Saved = Set-DPConfig -SkipLibraries 'Z.dll', 'a.DLL', 'z.DLL', 'A.dll' -PassThru
        $Saved.SkipLibraries.GetType() | Should -Be ([string[]])
        $Saved.SkipLibraries | Should -BeExactly @('Z.dll', 'a.DLL')
        (Get-DPConfig -ErrorAction Stop).SkipLibraries | Should -BeExactly @('Z.dll', 'a.DLL')
        Set-DPConfig -SkipLibraries @()
        (Get-DPConfig -ErrorAction Stop).SkipLibraries.Count | Should -Be 0
    }

    It 'stops preload before inspecting the bundle when exclusions cannot be read' {
        . "$Source/Public/Import-DPLibrary.ps1"
        $null = New-Item -Path $Directory -ItemType Directory
        [IO.File]::WriteAllText($File, '{"SkipLibraries":"unsafe.dll"}')
        Mock Test-Path { throw 'Unexpected bundle access' }
        { Import-DPLibrary -SuppressLogo -ErrorAction SilentlyContinue } |
            Should -Throw -ErrorId 'DPConfigReadFailed,Get-DPConfig'
        Should -Invoke Test-Path -Times 0 -Exactly
    }

    It 'refuses to replace an unknown value when its UTF-8 bytes cannot be decoded (BOM <_>)' -ForEach @($false, $true) {
        $null = New-Item -Path $Directory -ItemType Directory
        $Bytes = [Text.Encoding]::UTF8.GetBytes('{"future":"X"}')
        $Bytes[11] = 255
        if ($_) { $Bytes = [byte[]]@(239, 187, 191) + $Bytes }
        [IO.File]::WriteAllBytes($File, $Bytes)
        { Set-DPConfig -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigReadFailed,Set-DPConfig'
        [IO.File]::ReadAllBytes($File) | Should -Be $Bytes
    }

    It 'stops an ordinary change on a read failure and lets reset recover' {
        $null = New-Item -Path $Directory -ItemType Directory
        [IO.File]::WriteAllText($File, '{"future":true}')
        Mock Get-Content { throw 'Access denied' }
        { Set-DPConfig -ShowLogo $true -ErrorAction SilentlyContinue } |
            Should -Throw -ErrorId 'DPConfigReadFailed,Set-DPConfig'
        [IO.File]::ReadAllText($File) | Should -BeExactly '{"future":true}'
        Set-DPConfig -Reset -CheckForUpdates $false -ShowLogo $false
        $Saved = [IO.File]::ReadAllText($File) | ConvertFrom-Json
        $Saved.PSObject.Properties.Name | Should -HaveCount 3
        $Saved.CheckForUpdates | Should -BeFalse
        $Saved.ShowLogo | Should -BeFalse
    }

    It 'terminates on <Command> failure without returning a saved object' -ForEach @(
        @{ Command = 'New-Item'; ErrorId = 'DPConfigDirectoryCreateFailed,Set-DPConfig' }
        @{ Command = 'Set-Content'; ErrorId = 'DPConfigWriteFailed,Set-DPConfig' }
    ) {
        Mock $Command { throw 'Access denied' }
        $Output = [Collections.Generic.List[object]]::new()
        {
            Set-DPConfig -Reset -PassThru -ErrorAction SilentlyContinue 6>&1 |
                ForEach-Object { $Output.Add($_) }
        } | Should -Throw -ErrorId $ErrorId
        $Output.Count | Should -Be 0
        $File | Should -Not -Exist
    }
}
