BeforeAll {
    $Source = (Resolve-Path "$PSScriptRoot/../../src/DLLPickle").Path
    $Root = Join-Path $TestDrive DLLPickle
    $null = New-Item $Root -ItemType Directory
    foreach ($Item in 'Public', 'Private', 'DLLPickle.psd1', 'DLLPickle.psm1', 'DLLPickle.Format.ps1xml', 'KnownConflicts.json', 'SupportedRuntimeProfiles.json') {
        Copy-Item -LiteralPath "$Source/$Item" -Destination $Root -Recurse
    }
    # Keep initialization and preload independent of user preferences and the Gallery.
    Set-Content "$Root/Public/Get-DPConfig.ps1" 'function Get-DPConfig { [PSCustomObject]@{ CheckForUpdates = $false; ShowLogo = $false; SkipLibraries = @() } }'
    $Combined = Join-Path $TestDrive combined
    $null = New-Item $Combined -ItemType Directory
    Copy-Item "$Root/DLLPickle.psd1" "$Root/RankNineFixture.psd1"
    Copy-Item "$Root/RankNineFixture.psd1", "$Root/DLLPickle.Format.ps1xml" $Combined
    $Scripts = Get-ChildItem -LiteralPath $Root -Recurse -Filter '*.ps1' -File
    $Scripts | ForEach-Object { Get-Content $_.FullName -Raw } | Set-Content "$Combined/DLLPickle.psm1"
    $Manifest = Join-Path $Root RankNineFixture.psd1
    $Catalog = Join-Path $Root KnownConflicts.json
    $Override = Join-Path $TestDrive custom.json
    $Pair = '{"id":"ab","modules":["RankNine.A","ranknine.b"],"extra":{"detail":"preserved"}}'
    Set-Content -LiteralPath $Override -Value "[$Pair]"
    foreach ($Name in 'RankNine.A', 'RankNine.B', 'RankNine.C') {
        Set-Content -LiteralPath "$TestDrive/$Name.psm1" -Value 'Export-ModuleMember'
    }
    Import-Module "$TestDrive/RankNine.A.psm1", "$TestDrive/RankNine.B.psm1" -Force -Scope Local
    Import-Module $Manifest -Force -Scope Local
}

AfterAll {
    Get-Module RankNineFixture, RankNine.A, RankNine.B, RankNine.C -All |
        Where-Object { $_.Path.StartsWith($TestDrive) } | Remove-Module -Force
}

Describe 'Loaded module conflict inspection' -Tag Unit {
    BeforeEach {
        # A forced layout reload can remove commands imported in an outer scope.
        # Bind every case to the fixture even when the caller preloaded DLLPickle.
        $Fixture = Import-Module $Manifest -Scope Local -PassThru
        $Fixture.ModuleBase | Should -BeExactly $Root
        foreach ($CommandName in 'Find-DPModuleConflict', 'Test-DPLibraryConflict', 'Import-DPLibrary', 'Import-DPModuleProfile') {
            $Command = Get-Command -Name $CommandName -ListImported
            [object]::ReferenceEquals($Command.Module, $Fixture) | Should -BeTrue -Because "$CommandName must come from the test fixture"
        }
    }

    It 'exports the module profile directly without the retired name' {
        $Fixture.ExportedCommands.Keys | Should -Contain 'Import-DPModuleProfile'
        $Fixture.ExportedCommands.Keys | Should -Not -Contain 'Import-DPBaseProfile'
    }

    It 'returns the matching rule with custom fields and no warning by default' {
        $Rows = @(Find-DPModuleConflict -KnownConflictsPath $Override -WarningAction Stop)
        $Rows.Count | Should -Be 1
        $Rows[0].id | Should -BeExactly 'ab'
        $Rows[0].PSObject.TypeNames[0] | Should -Be 'DLLPickle.ModuleConflict'
        $Rows[0].extra.detail | Should -BeExactly 'preserved'
    }

    It 'warns before any object on request and on each compatibility call' {
        foreach ($Call in 'Find-DPModuleConflict', 'Test-DPLibraryConflict') {
            $Options = @{ KnownConflictsPath = $Override }
            if ($Call -eq 'Find-DPModuleConflict') { $Options.Warn = $true }
            foreach ($Attempt in 1..2) {
                $Streams = @(& $Call @Options -WarningAction Continue 3>&1)
                $Streams.Count | Should -Be 2
                $Streams[0] | Should -BeOfType ([Management.Automation.WarningRecord])
                $Streams[0].Message | Should -Match 'RankNine.A.*ranknine.b'
                $Streams[1].id | Should -Be 'ab'
            }
            { & $Call @Options -WarningAction Stop } | Should -Throw
        }
    }

    It 'rejects an invalid tail before publishing any match or warning' {
        $Path = Join-Path $TestDrive invalid.json
        Set-Content $Path "[$Pair,{`"id`":`"AB`",`"modules`":[`"X`",`"Y`"]}]"
        foreach ($Call in 'Find-DPModuleConflict', 'Test-DPLibraryConflict') {
            $Streams = @(& $Call -KnownConflictsPath $Path -ErrorAction Continue 2>&1 3>&1)
            $Streams.Count | Should -Be 1
            $Streams[0] | Should -BeOfType ([Management.Automation.ErrorRecord])
            $Streams[0].ToString() | Should -Match 'invalid.json.*duplicate'
            { & $Call -KnownConflictsPath $Path -ErrorAction Stop } | Should -Throw
        }
    }

    It 'rejects invalid catalog structure <Case>' -ForEach @(
        @{ Case = 'non-array'; Json = '{"id":"x","modules":["A","B"]}' }
        @{ Case = 'null rule'; Json = '[null]' }
        @{ Case = 'blank ID'; Json = '[{"id":" ","modules":["A","B"]}]' }
        @{ Case = 'missing ID'; Json = '[{"modules":["A","B"]}]' }
        @{ Case = 'numeric ID'; Json = '[{"id":1,"modules":["A","B"]}]' }
        @{ Case = 'repeated ID property'; Json = '[{"id":"x","id":"y","modules":["A","B"]}]' }
        @{ Case = 'repeated modules property'; Json = '[{"id":"x","Modules":["C","D"],"modules":["A","B"]}]' }
        @{ Case = 'scalar'; Json = '[{"id":"x","modules":"A"}]' }
        @{ Case = 'one name'; Json = '[{"id":"x","modules":["A"]}]' }
        @{ Case = 'repeated name'; Json = '[{"id":"x","modules":["A","a"]}]' }
        @{ Case = 'blank name'; Json = '[{"id":"x","modules":["A"," "]}]' }
        @{ Case = 'boolean name'; Json = '[{"id":"x","modules":["A",true]}]' }
        @{ Case = 'ambiguous rule field'; Json = '[{"id":"x","modules":["A","B"],"X":1,"x":2}]' }
        @{ Case = 'empty rule field'; Json = '[{"id":"x","modules":["A","B"],"":1}]' }
        @{ Case = 'missing modules'; Json = '[{"id":"x"}]' }
    ) {
        $Path = Join-Path $TestDrive structure.json
        Set-Content $Path $Json
        { Find-DPModuleConflict -KnownConflictsPath $Path -ErrorAction Stop } | Should -Throw '*structure.json*'
    }

    It 'preserves ISO-like strings and nested custom metadata as written' {
        $Path = Join-Path $TestDrive iso.json
        $Stamp = '2025-03-01T00:00:00Z'
        $Fixture = New-Module -Name $Stamp -ScriptBlock { Export-ModuleMember }
        Import-Module $Fixture -Scope Local
        try {
            Set-Content $Path '[{"id":"2025-03-01T00:00:00Z","modules":["RankNine.A","2025-03-01T00:00:00Z"],"evidence":{"dates":["2025-03-01T00:00:00Z"],"flag":true,"count":3,"missing":null}}]'
            $Result = Find-DPModuleConflict -KnownConflictsPath $Path
            $Result.id | Should -BeOfType ([string])
            $Result.id | Should -BeExactly $Stamp
            $Result.modules[1] | Should -BeOfType ([string])
            $Result.modules[1] | Should -BeExactly $Stamp
            $Result.evidence.dates[0] | Should -BeExactly $Stamp
            $Result.evidence.dates[0] | Should -BeOfType ([string])
            $Result.evidence.flag | Should -BeTrue
            $Result.evidence.count | Should -Be 3
            $Result.evidence.missing | Should -BeNullOrEmpty
        } finally {
            Remove-Module -ModuleInfo $Fixture -Force
        }
    }

    It 'uses the bundle beside the combined module when planning a profile' {
        $Bin = New-Item -Path "$Combined/bin/net$([Environment]::Version.Major).0" -ItemType Directory -Force
        Copy-Item "$Root/SupportedRuntimeProfiles.json" $Combined
        Copy-Item ([PSObject].Assembly.Location) "$Bin/Fixture.dll"
        Set-Content "$Combined/KnownConflicts.json" '[]'
        Import-Module "$Combined/RankNineFixture.psd1" -Force -Scope Local
        try {
            $Rows = @(Import-DPModuleProfile -ModuleName "$TestDrive/RankNine.C.psm1" -SuppressLogo)
            $Rows.Status | Should -Be @('Succeeded', 'Imported')
            $Rows[0].PreloadResults[0].Path | Should -Be (Join-Path $Bin Fixture.dll)
        } finally {
            Get-Module RankNine.C -All | Where-Object ModuleBase -EQ $TestDrive | Remove-Module -Force
            Get-Module RankNineFixture | Remove-Module -Force
            Import-Module $Manifest -Force -Scope Local
        }
    }

    It 'distinguishes unavailable, blank and malformed paths from a valid empty catalog' {
        $Bad = Join-Path $TestDrive bad.json
        Set-Content $Bad '{'
        $Empty = Join-Path $TestDrive empty.json
        Set-Content $Empty '[]'
        foreach ($Call in 'Find-DPModuleConflict', 'Test-DPLibraryConflict') {
            foreach ($Path in '', ' ', $Bad, "$TestDrive/missing.json", $TestDrive) {
                $Streams = @(& $Call -KnownConflictsPath $Path -ErrorAction Continue 2>&1 3>&1)
                $Streams.Count | Should -Be 1
                $Streams[0] | Should -BeOfType ([Management.Automation.ErrorRecord])
                { & $Call -KnownConflictsPath $Path -ErrorAction Stop } | Should -Throw
            }
            @(& $Call -KnownConflictsPath $Empty -ErrorAction Stop -WarningAction Stop).Count | Should -Be 0
        }
    }

    It 'loads the default catalog in source and combined module layouts and renders the actual help and view' {
        foreach ($Layout in $Root, $Combined) {
            $File = Join-Path $Layout KnownConflicts.json
            $Sentinel = if ($Layout -eq $Root) { "source" } else { "combined" }
            Set-Content $File ('[{"id":"TOKEN","modules":["RankNine.A","RankNine.B"],"issue":"882","assembly":"Synthetic.Core","requiresProcessIsolation":true},{"id":"second","modules":["RankNine.B","RankNine.A"],"workaround":"Restart app"},{"id":"plain","modules":["RankNine.A","RankNine.B"]}]'.Replace("TOKEN", $Sentinel))
            Import-Module "$Layout/RankNineFixture.psd1" -Force -Scope Local
            (Get-Command Find-DPModuleConflict).Module.ModuleBase | Should -Be $Layout
            (Get-Command Test-DPLibraryConflict).Module.ModuleBase | Should -Be $Layout
            $Rows = @(Find-DPModuleConflict -WarningAction Stop)
            $Rows.id | Should -Be @($Sentinel, 'second', 'plain')
            $View = $Rows | Out-String -Width 220
            $View | Should -Match 'Issue\s+Modules\s+Assembly\s+Recommendation'
            $View | Should -Match '882\s+RankNine.A, RankNine.B\s+Synthetic.Core\s+Separate processes'
            $View | Should -Match 'RankNine.B, RankNine.A\s+Restart app'
            $View | Should -Match '(?m)^\s*RankNine.A, RankNine.B *\r?$'
            (Get-Help Import-DPModuleProfile -Full | Out-String -Width 220) | Should -Match 'ImportedWithConflicts'
            (Get-Help Import-DPLibrary -Full | Out-String -Width 220) | Should -Match 'refusal consumes automatic warnings'
            (Get-Help Find-DPModuleConflict -Parameter Warn).Description.Text | Should -Match 'warning'
            (Get-Help Test-DPLibraryConflict).Synopsis | Should -Match 'deprecated'
        }
        Get-Module RankNineFixture | Remove-Module -Force
        Import-Module $Manifest -Force -Scope Local
    }

    Context 'Automatic checks' {
        BeforeAll {
            # Use a copy of an already loaded assembly so the host never locks a test DLL.
            $Framework = 'net{0}.0' -f [Environment]::Version.Major
            $Bin = New-Item -ItemType Directory -Path "$Root/bin/$Framework" -Force
            Copy-Item -LiteralPath ([PSObject].Assembly.Location) -Destination "$Bin/Fixture.dll"
            $Next = '{"id":"ac","modules":["RankNine.A","RankNine.C"]}'
            $Last = '{"id":"bc","modules":["RankNine.B","RankNine.C"]}'
            $ModuleC = Join-Path $TestDrive RankNine.C.psm1
        }

        AfterEach {
            Get-Module RankNine.C -All | Where-Object Path -EQ $ModuleC | Remove-Module -Force
        }

        BeforeEach {
            Set-Content $Catalog "[$Pair,$Next]"
            Import-Module $Manifest -Force -Scope Local
        }

        It 'warns after successful profile imports and shares history with preload only' {
            $Manual = @(Find-DPModuleConflict -Warn -WarningAction SilentlyContinue -WarningVariable Initial)
            $Manual.id | Should -Be 'ab'
            $Initial.Count | Should -Be 1
            $Preload = @(Import-DPLibrary -SuppressLogo -WarningAction SilentlyContinue -WarningVariable First)
            $Preload.Count | Should -Be 1
            $First.Count | Should -Be 1
            $First[0].Message | Should -Match 'ranknine.b'
            $Rows = @(Import-DPModuleProfile -ModuleName $ModuleC -SuppressLogo -WarningAction SilentlyContinue -WarningVariable After)
            $Rows.Kind | Should -Be @('DependencyPreload', 'Module')
            $After.Count | Should -Be 1
            $After[0].Message | Should -Match 'RankNine.C'
            Import-DPModuleProfile -ModuleName $ModuleC -SuppressLogo -WarningAction SilentlyContinue -WarningVariable Repeat | Out-Null
            $Repeat.Count | Should -Be 0
            # Scope after profile return is separate from warning history. Keep only the original pair.
            Set-Content $Catalog "[$Pair]"
            $null = Test-DPLibraryConflict -WarningAction SilentlyContinue -WarningVariable Explicit
            $Explicit.Count | Should -Be 1
            $Explicit[0].Message | Should -Match 'ranknine.b'
            Import-Module $Manifest -Force -Scope Local
            Import-DPLibrary -SuppressLogo -WarningAction SilentlyContinue -WarningVariable Reload | Out-Null
            $Reload.Count | Should -Be 1
            $Reload[0].Message | Should -Match 'ranknine.b'
        }

        It 'attempts both simultaneous matches once even under WarningAction Stop' {
            Set-Content $Catalog "[$Next,$Last]"
            $Rows = @(Import-DPModuleProfile -ModuleName $ModuleC -SuppressLogo -WarningAction Stop -WarningVariable Warnings)
            $Rows.Kind | Should -Be @('DependencyPreload', 'Module')
            $Warnings.Count | Should -Be 2
            $Warnings[0].Message | Should -Match 'RankNine.A'
            $Warnings[1].Message | Should -Match 'RankNine.B'
            Import-DPModuleProfile -ModuleName $ModuleC -SuppressLogo -WarningAction SilentlyContinue -WarningVariable Again | Out-Null
            $Again.Count | Should -Be 0
        }

        It 'keeps the failed last import and earlier rows without a post-failure advisory' {
            Set-Content $Catalog "[$Next]"
            $Rows = [Collections.Generic.List[object]]::new()
            $Missing = "$TestDrive/RankNine.Missing.psm1"
            try {
                Import-DPModuleProfile -ModuleName $ModuleC, $Missing -SuppressLogo -WarningVariable Warnings -WarningAction Stop |
                    ForEach-Object { $Rows.Add($_) }
            } catch {
                $Failure = $_
            }
            $Failure.FullyQualifiedErrorId | Should -BeLike 'DPBaseProfileModuleImportFailed*'
            $Failure.TargetObject | Should -BeExactly $Missing
            $Failure.Exception.Data['DLLPickle.FailedResult'].Name | Should -Be $Missing
            $Rows.Status | Should -Be @('Succeeded', 'Imported', 'Failed')
            $Warnings.Count | Should -Be 0
        }

        It 'rejects invalid UTF-8 after a match without partial results or automatic warnings' {
            $Tail = '{"id":"tail","modules":["RankNine.A","RankNine.?"]}'
            $Bytes = [Text.Encoding]::UTF8.GetBytes("[$Pair,$Tail]")
            $Bytes[[Array]::IndexOf($Bytes, [byte][char]'?')] = 0xFF
            [IO.File]::WriteAllBytes($Catalog, $Bytes)

            foreach ($Mode in 'Find', 'Warn', 'Legacy') {
                $Call = if ($Mode -eq 'Legacy') { 'Test-DPLibraryConflict' } else { 'Find-DPModuleConflict' }
                $Options = @{ KnownConflictsPath = $Catalog }
                if ($Mode -eq 'Warn') { $Options.Warn = $true }
                $Streams = @(& $Call @Options -ErrorAction Continue -WarningAction Continue 2>&1 3>&1)
                $Streams.Count | Should -Be 1
                $Streams[0] | Should -BeOfType ([Management.Automation.ErrorRecord])
                $Streams[0].ToString() | Should -Match 'KnownConflicts.json'
                { & $Call @Options -ErrorAction Stop } | Should -Throw '*KnownConflicts.json*'
            }

            $Streams = @(Import-DPModuleProfile -ModuleName $ModuleC -SuppressLogo -Verbose -ErrorAction Stop -WarningAction Stop -WarningVariable Warnings 4>&1)
            $Warnings.Count | Should -Be 0
            @($Streams | Where-Object { $_ -is [Management.Automation.VerboseRecord] -and $_.Message -match 'Conflict check skipped' }).Count | Should -Be 2
            ($Streams | Where-Object { $_ -isnot [Management.Automation.VerboseRecord] }).Kind | Should -Be @('DependencyPreload', 'Module')
        }

        It 'keeps catalog failure verbose-only for both import commands' {
            Set-Content $Catalog '{'
            $Streams = @(Import-DPModuleProfile -ModuleName $ModuleC -SuppressLogo -Verbose -ErrorAction Stop -WarningAction Stop 4>&1)
            @($Streams | Where-Object { $_ -is [Management.Automation.VerboseRecord] -and $_.Message -match 'Conflict check skipped' }).Count | Should -Be 2
            ($Streams | Where-Object { $_ -isnot [Management.Automation.VerboseRecord] }).Kind | Should -Be @('DependencyPreload', 'Module')
        }
    }

    It 'limits Get-EXO advice to the OData pair even if another rule cites issue 174' {
        $Path = Join-Path $TestDrive issue.json
        $Rule = Get-Content "$Source/KnownConflicts.json" -Raw | ConvertFrom-Json
        $Unrelated = [PSCustomObject]@{ id = 'other'; issue = '174'; modules = @('RankNine.A', 'RankNine.B') }
        ConvertTo-Json -InputObject @($Rule, $Unrelated) -Depth 12 | Set-Content $Path
        try {
            foreach ($Name in 'Az.Storage', 'ExchangeOnlineManagement') {
                Set-Content "$TestDrive/$Name.psm1" 'Export-ModuleMember'
                Import-Module "$TestDrive/$Name.psm1" -Scope Local
            }
            $Rows = @(Find-DPModuleConflict -KnownConflictsPath $Path -Warn -WarningAction SilentlyContinue -WarningVariable Warnings)
            $Rows.Count | Should -Be 2
            $Rows[0].evidence.versions.'Az.Storage' | Should -BeExactly '7.6.4'
            $Warnings[0].Message | Should -Match 'affected versions.*Microsoft.OData.Core.*Get-EXO.*may fail'
            $Warnings[0].Message | Should -Match 'separate PowerShell processes'
            $Warnings[0].Message | Should -Match 'issues/174'
            $Warnings[1].Message | Should -Not -Match 'Get-EXO|OData|cannot be used'
        } finally {
            Get-Module Az.Storage, ExchangeOnlineManagement -All |
                Where-Object { $_.Path.StartsWith($TestDrive) } | Remove-Module -Force
        }
    }

    It 'uses ordinal names, preserves padding and resists unrelated command defaults' {
        $Path = Join-Path $TestDrive ordinal.json
        Set-Content $Path '[{"id":"lookalike","modules":["RankNine.\u00adA","RankNine.B"]},{"id":" kept ","modules":["RankNine.B","RankNine.A"]},{"id":"partial","modules":["RankNine.A","RankNine.B","RankNine.Missing"]}]'
        $PSDefaultParameterValues = @{
            'Get-Module:Name' = 'RankNine.Missing'
            'Get-Content:TotalCount' = 0
        }
        $Rows = @(Find-DPModuleConflict -KnownConflictsPath $Path -ErrorAction Stop)
        $Rows.Count | Should -Be 1
        $Rows[0].id | Should -BeExactly ' kept '
    }

    It 'preserves case-distinct and empty evidence keys without changing ordinary objects' {
        $Path = Join-Path $TestDrive metadata.json
        Set-Content $Path '[{"id":"evidence","modules":["RankNine.A","RankNine.B"],"evidence":{"files":{"File.dll":"a","file.dll":"b"},"labels":{"":"unnamed"}}}]'
        $Rule = Find-DPModuleConflict -KnownConflictsPath $Path -ErrorAction Stop
        $Rule | Should -BeOfType ([PSCustomObject])
        $Rule.evidence | Should -BeOfType ([PSCustomObject])
        $Rule.evidence.files['File.dll'] | Should -BeExactly 'a'
        $Rule.evidence.files['file.dll'] | Should -BeExactly 'b'
        $Rule.evidence.labels[''] | Should -BeExactly 'unnamed'
    }
}
