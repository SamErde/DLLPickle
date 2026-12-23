BeforeAll {
    . "$PSScriptRoot/../../src/DLLPickle/Private/Get-DPConfigPath.ps1"
    . "$PSScriptRoot/../../src/DLLPickle/Private/Get-DPDefaultConfig.ps1"
    . "$PSScriptRoot/../../src/DLLPickle/Private/Read-DPConfigFile.ps1"
    . "$PSScriptRoot/../../src/DLLPickle/Private/Write-DPConfigContent.ps1"
    . "$PSScriptRoot/../../src/DLLPickle/Private/Write-DPConfigFile.ps1"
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

    It 'identifies an empty configuration and refuses partial updates' {
        $null = New-Item -Path $Directory -ItemType Directory
        [IO.File]::WriteAllText($File, '')
        $Fallback = Get-DPConfig -ErrorAction SilentlyContinue -ErrorVariable ReadErrors
        $Fallback.ShowLogo | Should -BeTrue
        $ReadFailure = @($ReadErrors | Where-Object FullyQualifiedErrorId -EQ 'DPConfigReadFailed,Get-DPConfig')
        $ReadFailure | Should -HaveCount 1
        $ReadFailure[0].CategoryInfo.Category | Should -Be 'InvalidData'
        { Set-DPConfig -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigReadFailed,Set-DPConfig'
        [IO.File]::ReadAllText($File) | Should -BeExactly ''
        $ReadFailure[0].Exception.InnerException.Message | Should -Match 'configuration file is empty'
    }

    It 'resets a damaged file and applies bound preferences before saving' {
        $null = New-Item -Path $Directory -ItemType Directory
        Set-Content -LiteralPath $File -Value '{invalid'
        $Saved = @(Set-DPConfig -Reset -ShowLogo $false -SkipLibraries 'Example.dll' -PassThru)
        $Saved.Count | Should -Be 1
        $Saved[0].ShowLogo | Should -BeFalse
        $Read = Get-DPConfig -ErrorAction Stop
        $Read.CheckForUpdates | Should -BeFalse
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
        Set-DPConfig -Reset -CheckForUpdates $true -ShowLogo $false
        $Saved = [IO.File]::ReadAllText($File) | ConvertFrom-Json
        $Saved.PSObject.Properties.Name | Should -HaveCount 3
        $Saved.CheckForUpdates | Should -BeTrue
        $Saved.ShowLogo | Should -BeFalse
    }

    It 'terminates on directory creation failure without returning a saved object' {
        [IO.File]::WriteAllText($Directory, 'obstruction')
        $Output = [Collections.Generic.List[object]]::new()
        {
            Set-DPConfig -Reset -PassThru -ErrorAction SilentlyContinue 6>&1 |
                ForEach-Object { $Output.Add($_) }
        } | Should -Throw -ErrorId 'DPConfigDirectoryCreateFailed,Set-DPConfig'
        $Output.Count | Should -Be 0
        [IO.File]::ReadAllText($Directory) | Should -BeExactly 'obstruction'
        [IO.File]::Exists($File) | Should -BeFalse
    }

    It 'terminates on Write-DPConfigContent failure without returning a saved object' {
        Mock Write-DPConfigContent { throw 'Access denied' }
        $Output = [Collections.Generic.List[object]]::new()
        {
            Set-DPConfig -Reset -PassThru -ErrorAction SilentlyContinue 6>&1 |
                ForEach-Object { $Output.Add($_) }
        } | Should -Throw -ErrorId 'DPConfigWriteFailed,Set-DPConfig'
        $Output.Count | Should -Be 0
        $File | Should -Not -Exist
    }

    It 'refuses malformed UTF-16 without rewriting a future field' {
        $null = New-Item -Path $Directory -ItemType Directory
        $Bytes = [Text.Encoding]::Unicode.GetPreamble() + [Text.Encoding]::Unicode.GetBytes('{"future":"X"}')
        $Bytes[25] = 216 # Unpaired high surrogate in place of X.
        [IO.File]::WriteAllBytes($File, $Bytes)
        { Set-DPConfig -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigReadFailed,Set-DPConfig'
        [IO.File]::ReadAllBytes($File) | Should -Be $Bytes
    }

    It 'preserves readable UTF-8, UTF-16 and UTF-32 files with byte-order marks' {
        $null = New-Item -Path $Directory -ItemType Directory
        foreach ($CodePage in 65001, 1200, 1201, 12000, 12001) {
            $Encoding = [Text.Encoding]::GetEncoding($CodePage)
            [IO.File]::WriteAllText($File, '{"ShowLogo":false,"Future":"café"}', $Encoding)
            Set-DPConfig -CheckForUpdates $false
            (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
            ([IO.File]::ReadAllText($File) | ConvertFrom-Json).Future | Should -BeExactly 'café'
        }
    }

    It 'saves an object and an array of names despite conflicting JSON defaults' {
        $null = New-Item -Path $Directory -ItemType Directory
        [IO.File]::WriteAllText($File, '{"Future":{"value":5},"SkipLibraries":["a.dll","b.dll"]}')
        $PSDefaultParameterValues = @{
            'ConvertTo-Json:AsArray' = $true
            'ConvertTo-Json:Depth' = 0
        }
        Set-DPConfig -ShowLogo $false
        (Get-DPConfig -ErrorAction Stop).SkipLibraries | Should -Be @('a.dll', 'b.dll')
        ([IO.File]::ReadAllText($File) | ConvertFrom-Json).Future.value | Should -Be 5
    }

    It 'writes through the reserved file without reopening it with Set-Content' {
        Mock Set-Content { throw 'Stage reopened by path' }
        Set-DPConfig -ShowLogo $false
        (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
    }

    It 'retains the primary write error if staging cleanup also fails' {
        $null = New-Item -Path $Directory -ItemType Directory
        [IO.File]::WriteAllText($File, '{"ShowLogo":true}')
        Mock Write-DPConfigContent {
            $Stream.Dispose()
            # A Windows handle may not expose a filename. Use only the isolated TestDrive sibling.
            $Siblings = @([IO.Directory]::GetFiles($Directory) | Where-Object { $_ -ne $File })
            $Siblings | Should -HaveCount 1
            [IO.Path]::GetDirectoryName($Siblings[0]) | Should -Be $Directory
            [IO.File]::Delete($Siblings[0])
            $null = [IO.Directory]::CreateDirectory($Siblings[0])
            throw 'Primary write failure'
        }
        $Failure = { Set-DPConfig -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigWriteFailed,Set-DPConfig' -PassThru
        $Failure.Exception.InnerException.Message | Should -BeExactly 'Primary write failure'
        $Failure.Exception.InnerException.Data['CleanupError'] | Should -Not -BeNullOrEmpty
        [IO.File]::ReadAllText($File) | Should -BeExactly '{"ShowLogo":true}'
    }

    It 'keeps the original bytes and leaves no staging file after a partial write fails' {
        $null = New-Item -Path $Directory -ItemType Directory
        $Original = [Text.Encoding]::UTF8.GetBytes('{"Future":{"status":true}}')
        [IO.File]::WriteAllBytes($File, $Original)
        Mock Write-DPConfigContent {
            $Prefix = [Text.Encoding]::UTF8.GetBytes('partial')
            $Stream.Write($Prefix, 0, $Prefix.Length)
            $Stream.Flush()
            throw 'Disk full'
        }
        { Set-DPConfig -ShowLogo $false -PassThru } | Should -Throw -ErrorId 'DPConfigWriteFailed,Set-DPConfig'
        [IO.File]::ReadAllBytes($File) | Should -Be $Original
        [IO.Directory]::GetFileSystemEntries($Directory) | Should -Be @($File)
    }

    It 'keeps caller error handling and ignores defaults that redirect the file read' {
        $null = New-Item -Path $Directory -ItemType Directory
        [IO.File]::WriteAllText($File, '{"ShowLogo":false}')
        $PSDefaultParameterValues = @{
            'Get-Content:Delimiter' = '|'
            'Get-DPConfig:ErrorAction' = 'Stop'
        }
        (Get-DPConfig).ShowLogo | Should -BeFalse
        [IO.File]::WriteAllText($File, '{invalid')
        { Get-DPConfig } | Should -Throw -ErrorId 'DPConfigReadFailed,Get-DPConfig'
    }

    It 'keeps bound preferences and preview behavior while isolating the writer' {
        $PSDefaultParameterValues = @{
            'Set-DPConfig:ShowLogo' = $false
            'Set-DPConfig:WhatIf' = $true
            'Set-Content:AsByteStream' = $true
        }
        @(Set-DPConfig -Reset -PassThru) | Should -HaveCount 0
        $Directory | Should -Not -Exist
        $Result = Set-DPConfig -Reset -WhatIf:$false -PassThru
        $Result.ShowLogo | Should -BeFalse
        (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
    }

    if ($IsMacOS) {
        It 'leaves the original and stage untouched when <Where> has access rules' -ForEach @(
            @{ Where = 'the original' }
            @{ Where = 'the directory' }
        ) {
            $null = New-Item -Path $Directory -ItemType Directory
            [IO.File]::WriteAllText($File, '{"ShowLogo":true}')
            $UserName = [Environment]::UserName
            if ($Where -eq 'the original') {
                & /bin/chmod +a "user:${UserName} allow read" $File
            } else {
                & /bin/chmod +a "user:${UserName} allow read,file_inherit" $Directory
            }
            $LASTEXITCODE | Should -Be 0
            Mock Write-DPConfigContent { throw 'Attempted to write preferences before checking ACLs' }
            { Set-DPConfig -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigWriteFailed,Set-DPConfig'
            Should -Invoke Write-DPConfigContent -Times 0 -Exactly -Scope It
            [IO.File]::ReadAllText($File) | Should -BeExactly '{"ShowLogo":true}'
            [IO.Directory]::GetFileSystemEntries($Directory) | Should -Be @($File)
        }
    }

    if ($IsWindows) {
        It 'creates the staged file with a protected current-user DACL before writing preferences' {
            $null = New-Item -Path $Directory -ItemType Directory
            [IO.File]::WriteAllText($File, '{"ShowLogo":true}')
            $Original = Get-Acl -LiteralPath $File
            $Observed = @{}
            Mock Write-DPConfigContent {
                $Observed.Security = [IO.FileSystemAclExtensions]::GetAccessControl($Stream)
                $Bytes = [Text.Encoding]::UTF8.GetBytes($JsonContent)
                $Stream.Write($Bytes, 0, $Bytes.Length)
                $Stream.Flush()
            }
            Set-DPConfig -ShowLogo $false
            $Observed.Security.AreAccessRulesProtected | Should -BeTrue
            $Rules = @($Observed.Security.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
            $Rules.Count | Should -Be 1
            $Rules[0].AccessControlType | Should -Be 'Allow'
            $Rules[0].IdentityReference.Value | Should -Be ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)
            $Saved = Get-Acl -LiteralPath $File
            $Saved.Owner | Should -BeExactly $Original.Owner
            $Saved.Group | Should -BeExactly $Original.Group
            $Saved.AreAccessRulesProtected | Should -Be $Original.AreAccessRulesProtected
            # Ignore only the automatic inheritance marker, preserving the inheritance flag on each ACE.
            $Expected = $Original.GetSecurityDescriptorSddlForm('Access') -creplace '^D:AI', 'D:'
            ($Saved.GetSecurityDescriptorSddlForm('Access') -creplace '^D:AI', 'D:') | Should -BeExactly $Expected
            (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
        }

        It 'retains explicit rules and protection on a private Windows configuration' {
            Set-DPConfig -Reset
            $Original = Get-Acl -LiteralPath $File
            $Original.AreAccessRulesProtected | Should -BeTrue
            Set-DPConfig -ShowLogo $false
            $Saved = Get-Acl -LiteralPath $File
            $Saved.AreAccessRulesProtected | Should -BeTrue
            $Expected = $Original.GetSecurityDescriptorSddlForm('Access') -creplace '^D:PAI', 'D:P'
            ($Saved.GetSecurityDescriptorSddlForm('Access') -creplace '^D:PAI', 'D:P') | Should -BeExactly $Expected
            (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
        }

        It 'retains the original when a Windows file lock prevents promotion' {
            Set-DPConfig -Reset
            $Original = [IO.File]::ReadAllBytes($File)
            $Output = [Collections.Generic.List[object]]::new()
            $SecurityBefore = (Get-Acl -LiteralPath $File).GetSecurityDescriptorSddlForm('Owner, Group, Access')
            $Lock = [IO.File]::Open($File, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            try {
                {
                    Set-DPConfig -Reset -ShowLogo $false -PassThru | ForEach-Object { $Output.Add($_) }
                } | Should -Throw -ErrorId 'DPConfigWriteFailed,Set-DPConfig'
            } finally {
                $Lock.Dispose()
            }
            $Output.Count | Should -Be 0
            (Get-Acl -LiteralPath $File).GetSecurityDescriptorSddlForm('Owner, Group, Access') | Should -BeExactly $SecurityBefore
            [IO.File]::ReadAllBytes($File) | Should -Be $Original
            [IO.Directory]::GetFileSystemEntries($Directory) | Should -Be @($File)
        }

        It 'refuses to discard a named Windows stream during reset' {
            Set-DPConfig -Reset
            $Original = [IO.File]::ReadAllText($File)
            Set-Content -LiteralPath $File -Stream 'extra' -Value 'retained'
            { Set-DPConfig -Reset -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigWriteFailed,Set-DPConfig'
            [IO.File]::ReadAllText($File) | Should -BeExactly $Original
            Get-Content -LiteralPath $File -Stream 'extra' | Should -BeExactly 'retained'
            [IO.Directory]::GetFileSystemEntries($Directory) | Should -Be @($File)
        }

        It 'refuses to replace a Windows configuration marked read-only' {
            Set-DPConfig -Reset
            $Original = [IO.File]::ReadAllText($File)
            $Attributes = [IO.File]::GetAttributes($File)
            try {
                [IO.File]::SetAttributes($File, $Attributes -bor [IO.FileAttributes]::ReadOnly)
                { Set-DPConfig -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigWriteFailed,Set-DPConfig'
                [IO.File]::ReadAllText($File) | Should -BeExactly $Original
                [IO.Directory]::GetFileSystemEntries($Directory) | Should -Be @($File)
            } finally {
                [IO.File]::SetAttributes($File, $Attributes)
            }
        }

        It 'rejects invalid primary data even if the default alternate stream is valid' {
            $null = New-Item -Path $Directory -ItemType Directory
            [IO.File]::WriteAllText($File, '{invalid')
            Set-Content -LiteralPath $File -Stream 'alternate' -Value '{"ShowLogo":true}'
            $PSDefaultParameterValues = @{ 'Get-Content:Stream' = 'alternate' }
            { Get-DPConfig -ErrorAction Stop } | Should -Throw -ErrorId 'DPConfigReadFailed,Get-DPConfig'
            { Set-DPConfig -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigReadFailed,Set-DPConfig'
            [IO.File]::ReadAllText($File) | Should -BeExactly '{invalid'
        }

        It 'saves to the primary file stream despite an alternate stream default' {
            $PSDefaultParameterValues = @{ 'Set-Content:Stream' = 'alternate' }
            $Result = Set-DPConfig -ShowLogo $false -PassThru
            $Result.ShowLogo | Should -BeFalse
            (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
        }
    }

    # Python is only a fixture for exercising POSIX ACLs on Linux filesystems that expose them.
    if ($IsLinux -and [IO.File]::Exists('/usr/bin/python3')) {
        It 'preserves a named ACL without granting access to the owning group' {
            $null = New-Item -Path $Directory -ItemType Directory
            [IO.File]::WriteAllText($File, '{"ShowLogo":true}')
            $Fixture = '
import errno, os, struct, sys
name = "system.posix_acl_access"
entries = [(1,6,0xffffffff), (2,4,65534), (4,0,0xffffffff), (16,4,0xffffffff), (32,0,0xffffffff)]
acl = struct.pack("<I", 2) + b"".join(struct.pack("<HHI", *entry) for entry in entries)
if sys.argv[2] == "create":
    try:
        os.setxattr(sys.argv[1], name, acl)
    except OSError as error:
        if error.errno == errno.ENOTSUP:
            sys.exit(77)
        raise
sys.exit(0 if os.getxattr(sys.argv[1], name) == acl else 1)
'
            & '/usr/bin/python3' -I -S -c $Fixture $File create
            if ($LASTEXITCODE -eq 77) {
                Set-ItResult -Skipped -Because 'TestDrive does not support POSIX ACLs.'
                return
            }
            $LASTEXITCODE | Should -Be 0
            Set-DPConfig -ShowLogo $false
            & '/usr/bin/python3' -I -S -c $Fixture $File verify
            $LASTEXITCODE | Should -Be 0
            (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
        }
    }

    if (-not $IsWindows) {
        It 'retains existing Unix file permissions after a successful replacement' {
            Set-DPConfig -Reset
            $Mode = [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::GroupRead
            [IO.File]::SetUnixFileMode($File, $Mode)
            Set-DPConfig -ShowLogo $false
            [IO.File]::GetUnixFileMode($File) | Should -Be $Mode
            [IO.Directory]::GetFileSystemEntries($Directory) | Should -Be @($File)
        }

        It 'refuses to replace a symbolic link or write through it' {
            $null = New-Item -Path $Directory -ItemType Directory
            $Target = Join-Path $Directory 'linked.json'
            [IO.File]::WriteAllText($Target, '{"ShowLogo":true}')
            $null = [IO.File]::CreateSymbolicLink($File, $Target)
            { Set-DPConfig -ShowLogo $false } | Should -Throw -ErrorId 'DPConfigWriteFailed,Set-DPConfig'
            ([IO.FileInfo]::new($File)).LinkTarget | Should -BeExactly $Target
            [IO.File]::ReadAllText($Target) | Should -BeExactly '{"ShowLogo":true}'
            [IO.Directory]::GetFileSystemEntries($Directory) | Should -HaveCount 2
        }
    }
}

if ($IsLinux) {
    Describe 'Preferences on a fresh Linux account' -Tag Unit {
        It 'returns defaults and waits for approval before creating the application data path' {
            $Previous = $env:XDG_CONFIG_HOME
            try {
                $AppData = Join-Path $TestDrive 'missing-appdata'
                $env:XDG_CONFIG_HOME = $AppData
                [Environment]::GetFolderPath('ApplicationData', 'DoNotVerify') | Should -BeExactly $AppData
                (Get-DPConfig -ErrorAction Stop).CheckForUpdates | Should -BeFalse
                Set-DPConfig -ShowLogo $false -WhatIf
                $AppData | Should -Not -Exist
                Set-DPConfig -ShowLogo $false
                "$AppData/DLLPickle/config.json" | Should -Exist
                (Get-DPConfig -ErrorAction Stop).ShowLogo | Should -BeFalse
            } finally {
                $env:XDG_CONFIG_HOME = $Previous
            }
        }
    }
}
