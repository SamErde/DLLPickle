Describe 'Automatic update timing' -Tag Unit {
    It 'checks once across both confirmed preload commands and starts fresh on reload (<Layout>)' -ForEach @(
        @{ Layout = 'source' }
        @{ Layout = 'concatenated' }
    ) {
        $Probe = {
            param($Tests, $Layout)
            $PSStyle.OutputRendering = 'PlainText'
            $ErrorActionPreference = 'Stop'
            . "$Tests/UpdateGuard.ps1"
            Add-Type -Path "$Tests/UpdateFixtureHandler.cs"
            $Root = "$PSScriptRoot/DLLPickle"
            $Source = "$Tests/../src/DLLPickle"
            $null = New-Item $Root -ItemType Directory
            foreach ($Part in 'DLLPickle.psd1', 'DLLPickle.Format.ps1xml', 'SupportedRuntimeProfiles.json', 'KnownConflicts.json') {
                Copy-Item "$Source/$Part" $Root
            }
            if ($Layout -eq 'source') {
                Copy-Item "$Source/Private", "$Source/Public", "$Source/DLLPickle.psm1" $Root -Recurse
            } else {
                # Synthetic Build task concatenation, distinct from the manifest tree in integration.
                $Code = foreach ($Script in Get-ChildItem $Source -Filter '*.ps1' -Recurse) {
                    Get-Content $Script.FullName -Raw
                }
                Set-Content "$Root/DLLPickle.psm1" $Code
            }
            $Manifest = "$Root/DLLPickle.psd1"
            $env:PSModulePath = "$PSScriptRoot/installed" + [IO.Path]::PathSeparator + "$PSHOME/Modules"
            $Installed = "$PSScriptRoot/installed/DLLPickle"
            $null = New-Item $Installed -ItemType Directory -Force
            Set-Content "$Installed/DLLPickle.psd1" "@{ ModuleVersion='1.0.0'; FunctionsToExport=@() }"
            $Bin = "$Root/bin/net$([Environment]::Version.Major).0"
            $null = New-Item $Bin -ItemType Directory -Force
            Add-Type -TypeDefinition 'public class UpdateTimingFixture {}' -OutputAssembly "$Bin/Fixture.dll"
            $Service = "$PSScriptRoot/Service.psm1"
            Set-Content $Service 'function Get-FixtureItem {}'
            Initialize-UpdateFixture "$PSScriptRoot/config" -Simulate
            $null = New-Item "$FixtureDirectory/DLLPickle" -ItemType Directory -Force
            Set-Content "$FixtureDirectory/DLLPickle/config.json" '{"CheckForUpdates":true,"ShowLogo":false}'
            [UpdateFixtureHandler]::Gallery = '<properties><Version>2.0.0</Version></properties>'

            Import-Module $Manifest -Force
            Assert-UpdateFixture $Manifest $true
            $PreferenceFile = "$FixtureDirectory/DLLPickle/config.json"
            Set-Content $PreferenceFile '{"CheckForUpdates":true,"SkipLibraries":42}'
            try {
                Import-DPLibrary -ErrorAction Stop
                throw 'Preload accepted invalid preferences'
            } catch {
                if ($_.FullyQualifiedErrorId -notlike 'DPConfigReadFailed,*') { throw }
            }
            Set-Content $PreferenceFile '{"CheckForUpdates":true,"ShowLogo":false}'
            Assert-UpdateFixture $Manifest $true
            $null = Import-DPLibrary -WhatIf
            $null = Import-DPModuleProfile $Service -WhatIf
            $null = Import-DPLibrary -Confirm
            Set-DPConfig -CheckForUpdates $false -ErrorAction Stop
            Assert-UpdateFixture $Manifest
            $null = Import-DPLibrary
            Set-DPConfig -CheckForUpdates $true -ErrorAction Stop
            Assert-UpdateFixture $Manifest $true
            $Rows = @(Import-DPModuleProfile $Service -WarningVariable Notices)
            if ($Rows.Count -ne 2 -or $Rows[0].Status -ne 'Succeeded' -or $Notices.Count -ne 1 -or
                "$Notices" -notmatch '2.0.0.*highest discoverable installed version.*1.0.0') {
                throw "Expected one accurate profile notice and two rows. Saw $Notices"
            }
            $Rows = @(Import-DPLibrary -WarningAction Stop)
            if ($Rows.Count -ne 1 -or $FixtureAttempts -ne 1) { throw 'Duplicate or missing lookup' }
            $script:FixtureAttempts = 0
            Import-Module $Manifest -Force
            Assert-UpdateFixture $Manifest $true
            [UpdateFixtureHandler]::Gallery = $null
            $Rows = @(Import-DPLibrary -WarningAction Stop -ErrorAction Stop)
            $ProfileRows = @(Import-DPModuleProfile $Service -WarningAction Stop)
            if ($Rows.Count -ne 1 -or $ProfileRows.Count -ne 2 -or $FixtureAttempts -ne 2 -or
                [UpdateFixtureHandler]::Requests.Count -ne 3) { throw 'Failed check retried or leaked results' }
            $script:FixtureAttempts = 0
            Remove-Module Service
            Import-Module $Manifest -Force
            Assert-UpdateFixture $Manifest $true
            [UpdateFixtureHandler]::Gallery = '<properties><Version>3.0.0</Version></properties>'
            $Rows = @(Import-DPLibrary -WarningAction Stop -ErrorAction Stop)
            if ($Rows.Count -ne 1 -or $FixtureAttempts -ne 1) { throw 'Stopped warning interrupted preload' }
            'timing verified'
        }
        $null = New-Item "$TestDrive/$Layout" -ItemType Directory
        $Path = "$TestDrive/$Layout/Timing.ps1"
        Set-Content $Path $Probe.ToString()
        $Info = [Diagnostics.ProcessStartInfo]::new([Environment]::ProcessPath)
        $Info.UseShellExecute = $false
        $Info.Environment['NO_COLOR'] = '1'
        $Info.RedirectStandardInput = $Info.RedirectStandardOutput = $Info.RedirectStandardError = $true
        foreach ($Argument in '-NoProfile', '-File', $Path, (Split-Path $PSScriptRoot), $Layout) {
            $Info.ArgumentList.Add($Argument)
        }
        $Child = [Diagnostics.Process]::Start($Info)
        try {
            $Out = $Child.StandardOutput.ReadToEndAsync()
            $Err = $Child.StandardError.ReadToEndAsync()
            $Child.StandardInput.WriteLine('n')
            $Child.StandardInput.Close()
            if (!$Child.WaitForExit(120000)) {
                $Child.Kill($true)
                throw 'Update timing child timed out.'
            }
            $Output = $Out.Result
            $Child.ExitCode | Should -Be 0 -Because ($Err.Result + $Output)
        } finally {
            $Child.Dispose()
        }
        $Output | Should -Match 'Check PowerShell Gallery'
        $Output | Should -Match 'timing verified'
    }
}
