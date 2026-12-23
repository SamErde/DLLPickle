BeforeAll {
    function Invoke-SessionFixture {
        param([scriptblock]$Scenario, [string]$Answer)

        $Root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = New-Item $Root -ItemType Directory
        $Source = (Resolve-Path "$PSScriptRoot/../../src/DLLPickle").Path
        $Setup = {
            param($Source)
            $ErrorActionPreference = 'Stop'
            $Root = $PSScriptRoot
            $ModuleRoot = "$Root/DLLPickle"
            $null = New-Item $ModuleRoot -ItemType Directory
            foreach ($Part in 'Private', 'Public', 'DLLPickle.psm1', 'DLLPickle.psd1', 'DLLPickle.Format.ps1xml', 'SupportedRuntimeProfiles.json') {
                Copy-Item -LiteralPath "$Source/$Part" -Destination $ModuleRoot -Recurse
            }
            Set-Content "$ModuleRoot/Public/Get-DPConfig.ps1" 'function Get-DPConfig { [PSCustomObject]@{ CheckForUpdates = $false; ShowLogo = $false; SkipLibraries = @("Skip.dll") } }'
            $Catalog = "$ModuleRoot/KnownConflicts.json"
            Set-Content $Catalog '[]'
            $Bin = "$ModuleRoot/bin/net$([Environment]::Version.Major).0"
            $Platform = if ($IsWindows) { 'win' } elseif ($IsMacOS) { 'osx' } else { 'linux' }
            $Rid = "$Platform-$([Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString().ToLowerInvariant())"
            $Native = "$Bin/runtimes/$Rid/native"
            $null = New-Item -Path $Native -ItemType Directory -Force
            $File = "$Bin/Fixture.dll"
            Add-Type -TypeDefinition 'public class PreviewFixture {}' -OutputAssembly $File
            Copy-Item $File "$Bin/Skip.dll"
            $Identity = [Reflection.AssemblyName]::GetAssemblyName($File).Name
            $Manifest = "$ModuleRoot/DLLPickle.psd1"
            Import-Module $Manifest -Force
            $Service = "$Root/Service.psm1"
            Set-Content $Service 'function Get-Example { "new" }'
            $Before = $env:PATH
        }
        $Path = "$Root/Scenario.ps1"
        Set-Content $Path @($Setup.ToString(), $Scenario.ToString())
        $Info = [Diagnostics.ProcessStartInfo]::new([Environment]::ProcessPath)
        $Info.UseShellExecute = $false
        $Info.Environment['NO_COLOR'] = '1'
        $Info.RedirectStandardOutput = $true
        $Info.RedirectStandardError = $true
        $Info.RedirectStandardInput = $true
        foreach ($Argument in '-NoProfile', '-File', $Path, $Source) {
            $Info.ArgumentList.Add($Argument)
        }
        $Child = [Diagnostics.Process]::Start($Info)
        try {
            $Output = $Child.StandardOutput.ReadToEndAsync()
            $Errors = $Child.StandardError.ReadToEndAsync()
            if ($Answer) { $Child.StandardInput.WriteLine($Answer) }
            $Child.StandardInput.Close()
            if (-not $Child.WaitForExit(120000)) {
                $Child.Kill($true)
                throw 'The disposable profile process timed out.'
            }
            $Child.ExitCode | Should -Be 0 -Because ($Errors.Result + $Output.Result)
            $Output.Result
        } finally {
            $Child.Dispose()
        }
    }
}

Describe 'Importing into a clean session' -Tag Unit {
    It 'previews the native path and eligible load without changing the process' {
        $Text = Invoke-SessionFixture {
            $Rows = @(Import-DPLibrary -WhatIf -Verbose)
            if ($Rows.Count -or $Before -cne $env:PATH -or $Identity -in [AppDomain]::CurrentDomain.GetAssemblies().GetName().Name) {
                throw 'Preview changed the process or returned results.'
            }
        }
        $Text | Should -Match 'What if:'
        $Text | Should -Match 'native'
        $Text | Should -Match 'Fixture.dll'
        $Text | Should -Match 'Skip.dll'
    }

    It 'previews ordered global imports once even through inherited preferences' {
        $Text = Invoke-SessionFixture {
            $PSDefaultParameterValues['Import-DPModuleProfile:WhatIf'] = $true
            $Rows = @(Import-DPModuleProfile -ModuleName $Service, 'Later')
            if ($Rows.Count -or $Before -cne $env:PATH -or (Get-Module Service) -or $Identity -in [AppDomain]::CurrentDomain.GetAssemblies().GetName().Name) {
                throw 'Profile preview changed the process or returned results.'
            }
        }
        $Text | Should -Match '(?s)Fixture.dll.*Service.psm1.*global.*Later.*global'
        $Text | Should -Match '-NoClobber'
        $Text | Should -Match 'Detected command displacement stops the profile without rollback'
        $Text | Should -Not -Match 'without overwriting commands'
        [regex]::Matches($Text, 'What if:').Count | Should -Be 1
    }

    It 'streams a failed preload before terminating even with stopped loader warnings' {
        $Text = Invoke-SessionFixture {
            Set-Content $File 'invalid assembly'
            $Rows = [Collections.Generic.List[object]]::new()
            try {
                Import-DPModuleProfile $Service -WarningAction Stop | ForEach-Object { $Rows.Add($_) }
            } catch {
                $Failure = $_
            }
            if ($Failure.FullyQualifiedErrorId -ne 'DPBaseProfilePreloadFailed,Import-DPModuleProfile' -or
                $Failure.Exception.Data['DLLPickle.FailedResult'].PreloadResults[0].Status -ne 'Failed' -or
                $Rows.Count -ne 1 -or (Get-Module Service)) {
                throw "Missing failed summary: $Failure"
            }
            'FAILURE_OK'
        }
        $Text | Should -Match 'FAILURE_OK'
    }

    It 'exposes the verified installation globally to a prompt and a module caller' {
        $Text = Invoke-SessionFixture {
            $Rows = @(Import-DPModuleProfile $Service -SuppressLogo)
            if (($Rows.Status -join ',') -ne 'Succeeded,Imported' -or $Rows[1].Scope -ne 'Global' -or
                $Rows[1].Path -ne (Resolve-Path $Service).Path -or $Rows[1].Version -isnot [string] -or
                $Rows[1].CommandConflicts -isnot [string[]] -or (Get-Example) -ne 'new') {
                throw 'Global import not verified'
            }
            Remove-Module Service
            $Caller = New-Module -ScriptBlock {
                function Invoke-ProfileExample {
                    param($Path)
                    Import-DPModuleProfile -ModuleName $Path
                }
            }
            $Rows = @(& $Caller { param($Path) Invoke-ProfileExample $Path } $Service)
            if ($Rows[1].Status -ne 'Imported' -or (Get-Example) -ne 'new') {
                throw 'Missing export after caller returned'
            }
            'GLOBAL_OK'
        }
        $Text | Should -Match 'GLOBAL_OK'
    }

    It 'reports hidden names without replacing functions and aliases across repeats and Force' {
        $Text = Invoke-SessionFixture {
            function global:Get-Example { 'original' }
            Set-Alias -Scope Global -Name Find-Example -Value Get-Example
            Set-Content $Service 'function Get-Example { "new" }
                function Find-Example { "hidden" }
                function Get-UniqueExample { "visible" }'
            $PSDefaultParameterValues['Import-Module:Force'] = $true
            foreach ($Force in $false, $false, $true) {
                $Rows = @(Import-DPModuleProfile $Service -Force:$Force)
                if ($Rows[1].Status -ne 'ImportedWithConflicts' -or
                    ($Rows[1].CommandConflicts -join ',') -ne 'Find-Example,Get-Example' -or
                    (Find-Example) -ne 'original' -or (Get-Example) -ne 'original' -or
                    (Get-UniqueExample) -ne 'visible') { throw 'Lost a winner or missing conflicts' }
            }
            'COLLISIONS_OK'
        }
        $Text | Should -Match 'COLLISIONS_OK'
    }

    It 'distinguishes equal versions at separate paths and resolves prefixed aliases' {
        $Text = Invoke-SessionFixture {
            $null = New-Item -ItemType Directory "$Root/A", "$Root/B"
            foreach ($Folder in 'A', 'B') {
                Set-Content "$Root/$Folder/Same.psm1" ("function Get-Shared { '$Folder' }
                    Set-Alias Find-Shared Get-Shared
                    Export-ModuleMember -Function Get-Shared -Alias Find-Shared")
            }
            $First = "$Root/A/Same.psm1"
            $Second = "$Root/B/Same.psm1"
            Import-Module $First -Global
            foreach ($Force in $false, $true) {
                $Rows = @(Import-DPModuleProfile $Second -Force:$Force)
                if ($Rows[1].Path -ne (Resolve-Path $Second).Path -or $Rows[1].Status -ne 'ImportedWithConflicts' -or
                    ($Rows[1].CommandConflicts -join ',') -ne 'Find-Shared,Get-Shared' -or (Get-Shared) -ne 'A') {
                    throw 'The first installation did not win'
                }
            }
            Remove-Module Same -Force
            foreach ($Folder in 'A', 'B') {
                $ManifestPath = "$Root/$Folder/Same.psd1"
                New-ModuleManifest $ManifestPath -RootModule Same.psm1 -DefaultCommandPrefix $Folder -ModuleVersion 1.0
                $Rows = @(Import-DPModuleProfile $ManifestPath)
                if ($Rows[1].Status -ne 'Imported') { throw 'Unexpected prefixed collision' }
            }
            if ((Find-AShared) -ne 'A' -or (Find-BShared) -ne 'B') { throw 'Wrong alias binding' }
            'PREFIX_OK'
        }
        $Text | Should -Match 'PREFIX_OK'
    }

    It 'diagnoses unreadable dependency metadata without runtime probing in preview' {
        $Text = Invoke-SessionFixture {
            Set-Content -LiteralPath "$Bin/Broken.dll" -Value 'not an assembly'
            $Evidence = @(Import-DPLibrary -WhatIf -Verbose 4>&1)
            if (-not ($Evidence.Message -match 'Incomplete dependency information.*Broken.dll')) {
                throw 'Missing diagnostic for unresolved edges'
            }
            if ($Evidence | Where-Object { $_ -isnot [Management.Automation.VerboseRecord] }) {
                throw 'Unexpected completed results'
            }
            'METADATA_OK'
        }
        $Text | Should -Match 'METADATA_OK'
    }

    It 'confirms each operation once and preserves warning eligibility after No' {
        # Count actual decisions without relying on localized prompt text or console redirection.
        # Each unique marker must remain unread immediately after its corresponding answer.
        $Text = Invoke-SessionFixture {
            Import-Module "$Root/Service.psm1" -Global
            Set-Content $Catalog '[{"id":"warn","modules":["Service","DLLPickle"]}]'
            $Quiet = @{ WarningAction = 'SilentlyContinue' }
            $null = Import-DPLibrary -WhatIf @Quiet -WarningVariable Preview
            $null = Import-DPModuleProfile $Service -WhatIf @Quiet -WarningVariable ProfilePreview
            if ($Preview.Count -or $ProfilePreview.Count) { throw 'Unexpected automatic preview warning' }
            $Rows = @(Import-DPLibrary -Confirm @Quiet -WarningVariable Declined)
            if ([Console]::ReadLine() -cne 'D1') { throw 'Expected one decision before D1' }
            if ($Rows.Count -or $Declined.Count -or $env:PATH -cne $Before) { throw 'Declined library ran' }
            $Rows = @(Import-DPModuleProfile $Service -Confirm @Quiet -WarningVariable Declined)
            if ([Console]::ReadLine() -cne 'D2') { throw 'Expected one decision before D2' }
            if ($Rows.Count -or $Declined.Count -or $env:PATH -cne $Before -or
                $Identity -in [AppDomain]::CurrentDomain.GetAssemblies().GetName().Name) { throw 'Declined profile ran' }
            $Rows = @(Import-DPModuleProfile $Service -Confirm @Quiet -WarningVariable First)
            if ([Console]::ReadLine() -cne 'D3') { throw 'Expected one decision before D3' }
            if ($Rows.Count -ne 2 -or $First.Count -ne 1 -or $env:PATH -ceq $Before) { throw 'Approval failed' }
            $Rows = @(Import-DPLibrary -Confirm @Quiet -WarningVariable Later)
            if ([Console]::ReadLine() -cne 'D4') { throw 'Expected one decision before D4' }
            if ($Rows.Count -ne 1 -or $Later.Count) { throw 'Repeated warning or missing load' }
            'CONFIRM_OK'
        } -Answer (@('n', 'D1', 'n', 'D2', 'y', 'D3', 'y', 'D4') -join [Environment]::NewLine)
        $Text | Should -Match 'CONFIRM_OK'
    }

    It 'recognizes global exports even when a private helper has the same name' {
        $Text = Invoke-SessionFixture {
            Set-Content $Service 'function Get-DPPreloadPlan { "service" }'
            $Rows = @(Import-DPModuleProfile $Service)
            if ($Rows[1].Status -ne 'Imported' -or (Get-DPPreloadPlan) -ne 'service') {
                throw "Private helper shadowed the export: $($Rows[1].Status)"
            }
            'SHADOW_OK'
        }
        $Text | Should -Match 'SHADOW_OK'
    }

    It 'recognizes a nested export and a prefixed alias without a hyphen' {
        $Text = Invoke-SessionFixture {
            New-ModuleManifest "$Root/Outer.psd1" -NestedModules Service.psm1 -FunctionsToExport Get-Example
            $Rows = @(Import-DPModuleProfile "$Root/Outer.psd1")
            if ($Rows[1].Status -ne 'Imported' -or (Get-Example) -ne 'new') { throw 'Nested binding failed' }
            Set-Content "$Root/Short.psm1" 'function Get-Other { "short" }
                Set-Alias nickname Get-Other
                Export-ModuleMember -Function Get-Other -Alias nickname'
            New-ModuleManifest "$Root/Short.psd1" -RootModule Short.psm1 -DefaultCommandPrefix Test
            $Rows = @(Import-DPModuleProfile "$Root/Short.psd1")
            if ($Rows[1].Status -ne 'Imported' -or (Testnickname) -ne 'short') { throw 'Alias binding failed' }
            'NESTED_OK'
        }
        $Text | Should -Match 'NESTED_OK'
    }

    It 'retains the failed row after every retry even under WarningAction Stop' {
        $Text = Invoke-SessionFixture {
            $Fixture = Get-Module DLLPickle
            & $Fixture {
                function script:Invoke-FixtureLoader {
                    [CmdletBinding()]
                    param([string]$LiteralPath)
                    if ([IO.Path]::GetFileName($LiteralPath) -ne 'Fixture.dll') { throw 'Unexpected loader target' }
                    throw [Reflection.ReflectionTypeLoadException]::new([type[]]@($null), [Exception[]]@(
                        [InvalidOperationException]::new('missing fixture dependency')
                    ))
                }
                Set-Alias -Name Add-Type -Value Invoke-FixtureLoader -Scope Script
            }
            try {
                Import-DPModuleProfile $Service -ShowLoaderExceptions -WarningAction Stop | Out-Null
            } catch {
                $Failure = $_
            }
            $Row = $Failure.Exception.Data['DLLPickle.FailedResult'].PreloadResults[0]
            if ($Row.Status -ne 'Failed' -or $Row.AttemptCount -ne 5 -or
                $Row.LoaderExceptions[0].Message -ne 'missing fixture dependency' -or (Get-Module Service)) {
                throw "Missing exhausted loader evidence: $Failure"
            }
            'RETRY_OK'
        }
        $Text | Should -Match 'RETRY_OK'
    }

    It 'pins relative requests before a pipeline consumer changes location' {
        $Text = Invoke-SessionFixture {
            foreach ($Folder in 'A', 'B') {
                $null = New-Item "$Root/$Folder" -ItemType Directory
                Set-Content "$Root/$Folder/Service.psm1" "function Get-SourceExample { '$Folder' }"
            }
            Set-Location "$Root/A"
            $Rows = @(Import-DPModuleProfile './Service.psm1' | ForEach-Object {
                    if ($_.Kind -eq 'DependencyPreload') { Set-Location "$Root/B" }
                    $_
                })
            if ((Get-SourceExample) -ne 'A' -or $Rows[1].Name -ne './Service.psm1' -or
                $Rows[1].Path -ne (Resolve-Path "$Root/A/Service.psm1").ProviderPath) {
                throw 'Imported a different installation after approval'
            }
            'PATH_OK'
        }
        $Text | Should -Match 'PATH_OK'
    }

    It 'fails and stops when an initializer replaces a previous winner' {
        $Text = Invoke-SessionFixture {
            Set-Alias -Scope Global -Name Get-Example -Value Get-Date
            Set-Content $Service 'Remove-Alias -Scope Global -Name Get-Example
                function Get-Example { "replacement" }'
            Set-Content "$Root/Later.psm1" 'Export-ModuleMember'
            $Rows = [Collections.Generic.List[object]]::new()
            try {
                Import-DPModuleProfile $Service, "$Root/Later.psm1" | ForEach-Object { $Rows.Add($_) }
            } catch {
                $Failure = $_
            }
            if ($Rows.Count -ne 2 -or $Rows[1].Status -ne 'Failed' -or (Get-Module Later) -or
                $Failure.Exception.Data['DLLPickle.FailedResult'].Error -notmatch 'Get-Example') {
                throw 'A displaced command was reported as an import'
            }
            'WINNER_OK'
        }
        $Text | Should -Match 'WINNER_OK'
    }

    It 'stops when a zero-export initializer replaces an unrelated function' {
        $Text = Invoke-SessionFixture {
            function global:Get-Existing { "prior" }
            Set-Content $Service 'function global:Get-Existing { "replacement" }
                Export-ModuleMember'
            Set-Content "$Root/Later.psm1" 'Export-ModuleMember'
            $Rows = [Collections.Generic.List[object]]::new()
            try {
                Import-DPModuleProfile $Service, "$Root/Later.psm1" | ForEach-Object { $Rows.Add($_) }
            } catch {
                $Failure = $_
            }
            if ((Get-Existing) -ne 'replacement') { throw 'The fixture did not change the global binding' }
            if ($Rows.Count -ne 2 -or $Rows[1].Status -ne 'Failed' -or (Get-Module Later) -or
                $Failure.Exception.Data['DLLPickle.FailedResult'].Error -notmatch 'Get-Existing') {
                throw 'Expected displacement to fail before the next import'
            }
            'UNRELATED_OK'
        }
        $Text | Should -Match 'UNRELATED_OK'
    }

    It 'detects in-place function mutation before a same-name export' {
        $Text = Invoke-SessionFixture {
            function global:Get-Existing { "prior" }
            Set-Content $Service 'function global:Get-Existing { "replacement" }
                function Get-Existing { "export" }
                Export-ModuleMember -Function Get-Existing'
            Set-Content "$Root/Later.psm1" 'Export-ModuleMember'
            $Rows = [Collections.Generic.List[object]]::new()
            try {
                Import-DPModuleProfile $Service, "$Root/Later.psm1" | ForEach-Object { $Rows.Add($_) }
            } catch {
                $Failure = $_
            }
            if ((Get-Existing) -ne 'replacement') { throw 'The fixture did not change the global binding' }
            if ($Rows.Count -ne 2 -or $Rows[1].Status -ne 'Failed' -or (Get-Module Later) -or
                $Failure.Exception.Data['DLLPickle.FailedResult'].Error -notmatch 'Get-Existing') {
                throw 'Expected displacement to fail before the next import'
            }
            'MUTATION_OK'
        }
        $Text | Should -Match 'MUTATION_OK'
    }

    It 'stops when a zero-export initializer shadows an application' {
        $Text = Invoke-SessionFixture {
            $Search = "$Root/Commands"
            $null = New-Item $Search -ItemType Directory
            $App = if ($IsWindows) { "$Search/Get-NativeExample.exe" } else { "$Search/Get-NativeExample" }
            Copy-Item -LiteralPath ([Environment]::ProcessPath) -Destination $App
            if (-not $IsWindows) { [IO.File]::SetUnixFileMode($App, [IO.File]::GetUnixFileMode([Environment]::ProcessPath)) }
            $env:PATH = $Search + [IO.Path]::PathSeparator + $env:PATH
            $Prior = $ExecutionContext.InvokeCommand.GetCommand('Get-NativeExample', 'All')
            if ($Prior.CommandType -ne 'Application') { throw 'Missing application fixture' }
            Set-Content "$Root/Later.psm1" 'Export-ModuleMember'
            Set-Content $Service 'function global:Get-NativeExample { "replacement" }
                Export-ModuleMember'
            try {
                Import-DPModuleProfile $Service, "$Root/Later.psm1" | Out-Null
            } catch {
                $Failure = $_
            }
            if ((Get-NativeExample) -ne 'replacement') { throw 'Did not install replacement' }
            if ((Get-Module Later) -or $Failure.Exception.Data['DLLPickle.FailedResult'].Error -notmatch 'Application') {
                throw 'Missed a PATH shadow from a zero-export module'
            }
            'NATIVE_INIT_OK'
        }
        $Text | Should -Match 'NATIVE_INIT_OK'
    }

    It 'detects an initializer masking its own exported function' {
        $Text = Invoke-SessionFixture {
            Set-Content "$Root/Later.psm1" 'Export-ModuleMember'
            Set-Content $Service 'function global:Get-Existing { "replacement" }
                function Get-Existing { "export" }
                Export-ModuleMember -Function Get-Existing'
            foreach ($Reload in $false, $true) {
                $Failure = $null
                $Rows = [Collections.Generic.List[object]]::new()
                try {
                    Import-DPModuleProfile $Service, "$Root/Later.psm1" -Force:$Reload | ForEach-Object { $Rows.Add($_) }
                } catch {
                    $Failure = $_
                }
                $Export = (Get-Module Service).ExportedCommands['Get-Existing']
                if ((Get-Existing) -ne 'replacement' -or $Export.Definition -notmatch 'export') { throw 'Missing different definitions' }
                if ($Rows.Count -ne 2 -or $Rows[1].Status -ne 'Failed' -or (Get-Module Later) -or
                    $Failure.Exception.Data['DLLPickle.FailedResult'].Error -notmatch 'Get-Existing') {
                    throw 'Accepted another implementation from the same installation'
                }
            }
            'SELF_OK'
        }
        $Text | Should -Match 'SELF_OK'
    }

    It 'stops on shadowing an application or script but allows a pre-existing PowerShell winner' {
        $Text = Invoke-SessionFixture {
            $Search = "$Root/Commands"
            $null = New-Item $Search -ItemType Directory
            $App = if ($IsWindows) { "$Search/Get-NativeExample.exe" } else { "$Search/Get-NativeExample" }
            Copy-Item -LiteralPath ([Environment]::ProcessPath) -Destination $App
            if (-not $IsWindows) { [IO.File]::SetUnixFileMode($App, [IO.File]::GetUnixFileMode([Environment]::ProcessPath)) }
            Set-Content "$Search/Get-ScriptExample.ps1" '"script"'
            $env:PATH = $Search + [IO.Path]::PathSeparator + $env:PATH
            Set-Content "$Root/Later.psm1" 'Export-ModuleMember'
            foreach ($Kind in 'Application', 'ExternalScript') {
                $Name = if ($Kind -eq 'Application') { 'Get-NativeExample' } else { 'Get-ScriptExample' }
                $Prior = $ExecutionContext.InvokeCommand.GetCommand($Name, 'All')
                if ($Prior.CommandType -ne $Kind) { throw "Missing $Kind fixture" }
                $Path = "$Root/$Kind.psm1"
                Set-Content $Path "function $Name { 'incoming' }"
                $Failure = $null
                try {
                    Import-DPModuleProfile $Path, "$Root/Later.psm1" | Out-Null
                } catch {
                    $Failure = $_
                }
                if (-not $Failure) { throw "Unreported PATH shadow for $Kind" }
                $Details = $Failure.Exception.Data['DLLPickle.FailedResult']
                if ($Details.Status -ne 'Failed' -or $Details.Error -notmatch $Kind -or
                    $Details.Error -notmatch 'fresh' -or (Get-Module Later)) {
                    throw "Unreported PATH shadow for $Kind"
                }
                # The failure does not undo the import. Now a real PowerShell
                # command already wins, so repeating the same installation is safe.
                $Rows = @(Import-DPModuleProfile $Path)
                if ($Rows[1].Status -ne 'Imported') { throw "False positive on repeat for $Kind" }
            }
            'NATIVE_OK'
        }
        $Text | Should -Match 'NATIVE_OK'
    }
}
