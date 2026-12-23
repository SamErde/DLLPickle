BeforeAll {
    #-------------------------------------------------------------------------
    Set-Location -Path $PSScriptRoot
    #-------------------------------------------------------------------------
    $ModuleName = 'DLLPickle'
    $PathToManifest = Resolve-Path ( [System.IO.Path]::Combine('..', '..', 'src', "$ModuleName", "$ModuleName.psd1") )
    #-------------------------------------------------------------------------
    if (Get-Module -Name $ModuleName -ErrorAction 'SilentlyContinue') {
        Remove-Module -Name $ModuleName -Force
    }
    $OriginalPath = $env:PSModulePath
    try {
        $env:PSModulePath = $TestDrive
        Import-Module $PathToManifest -Force -ErrorAction Stop
    } finally {
        $env:PSModulePath = $OriginalPath
    }
    #-------------------------------------------------------------------------

    # Create test environment
    $TestModulePath = Join-Path -Path $TestDrive -ChildPath 'Modules'
    $null = New-Item -Path $TestModulePath -ItemType Directory -Force

    # Mock DLL content for testing
    $script:MockDLLPath1 = Join-Path -Path $TestModulePath -ChildPath 'TestModule1\Microsoft.Identity.Test.dll'
    $script:MockDLLPath2 = Join-Path -Path $TestModulePath -ChildPath 'TestModule2\Microsoft.Identity.Test.dll'
    $script:MockDLLPath3 = Join-Path -Path $TestModulePath -ChildPath 'TestModule3\OtherProduct.dll'
    $script:MockDLLPath4 = Join-Path -Path $TestModulePath -ChildPath 'TestModule1\en-US\Microsoft.Identity.Test.dll'

    # Create directory structure
    $null = New-Item -Path (Split-Path $script:MockDLLPath1) -ItemType Directory -Force
    $null = New-Item -Path (Split-Path $script:MockDLLPath2) -ItemType Directory -Force
    $null = New-Item -Path (Split-Path $script:MockDLLPath3) -ItemType Directory -Force
    $null = New-Item -Path (Split-Path $script:MockDLLPath4) -ItemType Directory -Force

    # Create mock DLL files
    $null = New-Item -Path $script:MockDLLPath1 -ItemType File -Force
    $null = New-Item -Path $script:MockDLLPath2 -ItemType File -Force
    $null = New-Item -Path $script:MockDLLPath3 -ItemType File -Force
    $null = New-Item -Path $script:MockDLLPath4 -ItemType File -Force

    # Create mock FileVersionInfo objects
    $script:MockVersionInfo1 = [PSCustomObject]@{
        PSTypeName       = 'System.Diagnostics.FileVersionInfo'
        OriginalFilename = 'Microsoft.Identity.Test.dll'
        InternalName     = 'Microsoft.Identity.Test.dll'
        ProductName      = 'Microsoft Identity Client'
        ProductVersion   = '4.56.0.0'
        FileVersion      = '4.56.0.0'
        FileName         = $script:MockDLLPath1
    }

    $script:MockVersionInfo2 = [PSCustomObject]@{
        PSTypeName       = 'System.Diagnostics.FileVersionInfo'
        OriginalFilename = 'Microsoft.Identity.Test.dll'
        InternalName     = 'Microsoft.Identity.Test.dll'
        ProductName      = 'Microsoft Identity Client'
        ProductVersion   = '4.57.0.0'
        FileVersion      = '4.57.0.0'
        FileName         = $script:MockDLLPath2
    }

    $script:MockVersionInfo3 = [PSCustomObject]@{
        PSTypeName       = 'System.Diagnostics.FileVersionInfo'
        OriginalFilename = 'OtherProduct.dll'
        InternalName     = 'OtherProduct.dll'
        ProductName      = 'Other Product Name'
        ProductVersion   = '1.0.0.0'
        FileVersion      = '1.0.0.0'
        FileName         = $script:MockDLLPath3
    }

    $script:MockVersionInfo4 = [PSCustomObject]@{
        PSTypeName       = 'System.Diagnostics.FileVersionInfo'
        OriginalFilename = 'Microsoft.Identity.Test.dll'
        InternalName     = 'Microsoft.Identity.Test.dll'
        ProductName      = 'Microsoft Identity Client'
        ProductVersion   = '4.56.0.0'
        FileVersion      = '4.56.0.0'
        FileName         = $script:MockDLLPath4
    }
}

Describe 'Find-DLLInPSModulePath' -Tag 'Unit' {
    It 'finds exact filenames without product metadata and excludes sidecars and excluded directories' {
        $null = New-Item -ItemType File -Path "$script:MockDLLPath1.config"
        $Rows = @(Find-DLLInPSModulePath -Path $TestModulePath -FileName 'Microsoft.Identity.Test.dll' -ErrorAction Stop)
        $Rows.Count | Should -Be 2
        $Rows.FullName | Should -Be @($script:MockDLLPath1, $script:MockDLLPath2)
        $Pattern = @(Find-DLLInPSModulePath -Path $TestModulePath -FileName '*.dll' -ErrorAction Stop)
        $Pattern.Count | Should -Be 3
        $Pattern.FullName | Should -Contain $script:MockDLLPath3
    }

    It 'reports only active search criteria when filename searches have no matches' {
        $Trace = Find-DLLInPSModulePath -Path $TestModulePath -FileName 'Missing*.dll' -Verbose -WarningVariable Warnings -WarningAction SilentlyContinue -ErrorAction Stop 4>&1
        $Warnings.Count | Should -Be 1
        $Warnings[0].Message | Should -Match 'Missing\*\.dll'
        (@($Trace) + $Warnings | Out-String) | Should -Not -Match 'ProductName|Microsoft Identity'
    }

    It 'resolves literal relative and PSDrive roots once and attributes overlapping searches to the nearest directory' {
        $Parent = [IO.Directory]::CreateDirectory("$TestDrive/[base]").FullName
        $Child = [IO.Directory]::CreateDirectory("$Parent/Module").FullName
        $Dll = [IO.Path]::Combine($Child, 'local.dll')
        [IO.File]::WriteAllText($Dll, '')
        Push-Location -LiteralPath $TestDrive
        try {
            foreach ($Paths in @(@('./[base]', 'TestDrive:/[base]/Module', $Child), @($Child, $Parent))) {
                $Rows = @(Find-DLLInPSModulePath -Path $Paths -FileName local.dll -ErrorAction Stop -WarningAction Stop)
                $Rows.Count | Should -Be 1
                $Rows[0].FullName | Should -BeExactly $Dll
                $Rows[0].ModuleRoot | Should -BeExactly $Child
                $Rows[0].PathScope | Should -Be Unknown
            }
        } finally {
            Pop-Location
        }
    }

    It 'keeps unknown versions in inventory and warns for unrankable names without losing numeric zero' {
        Mock Get-ChildItem -ModuleName DLLPickle {
            foreach ($Item in @($script:MockDLLPath1, $script:MockDLLPath2, $script:MockDLLPath3)) {
                [pscustomobject]@{
                    UnixStat      = @{ ItemType = 'File' }
                    Name          = [IO.Path]::GetFileName($Item)
                    FullName      = $Item
                    DirectoryName = [IO.Path]::GetDirectoryName($Item)
                    VersionInfo   = if ($Item -eq $script:MockDLLPath2) {
                        @{ FileVersion = '0.0.0.0' }
                    } elseif ($Item -eq $script:MockDLLPath1) {
                        @{ FileVersion = 'invalid' }
                    }
                }
            }
        }
        $Files = @(Find-DLLInPSModulePath -Path $TestModulePath -FileName '*.dll' -ErrorAction Stop)
        $Files.Count | Should -Be 3
        $Files[0].FileVersion | Should -BeExactly 'invalid'
        $Files[0].ParsedFileVersion | Should -BeNullOrEmpty
        $Files[2].VersionInfo | Should -BeNullOrEmpty
        $Rows = @(Find-DLLInPSModulePath -Path $TestModulePath -FileName '*.dll' -NewestVersion -WarningVariable Warnings -ErrorAction Stop)
        $Rows.Count | Should -Be 1
        $Rows[0].FullName | Should -BeExactly $script:MockDLLPath2
        $Warnings.Count | Should -Be 1
        $Warnings[0].Message | Should -Match 'OtherProduct\.dll.*without -NewestVersion'
    }

    It 'reads only regular files without following links or blocking on Unix FIFOs' {
        $Root = [IO.Directory]::CreateDirectory("$TestDrive/pipes").FullName
        $Outside = [IO.Directory]::CreateDirectory("$TestDrive/outside").FullName
        [IO.File]::WriteAllText("$Root/regular.dll", '')
        [IO.File]::WriteAllText("$Outside/outside.dll", '')
        if (!$IsWindows) {
            $Literal = [IO.Directory]::CreateDirectory("$Root/literal\folder")
            [IO.File]::WriteAllText("$($Literal.FullName)/literal.dll", '')
            & mkfifo "$Root/pipe.dll" "$($Literal.FullName)/pipe.dll"
            $LASTEXITCODE | Should -Be 0
            $null = [IO.File]::CreateSymbolicLink("$Root/link.dll", "$Root/pipe.dll")
            $null = [IO.Directory]::CreateSymbolicLink("$Root/linked", $Outside)
        } else {
            $null = New-Item -ItemType Junction -Path "$Root/linked" -Target $Outside
        }

        $Start = [Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
        $Start.UseShellExecute = $false
        $Start.Environment['DP_TEST_MANIFEST'] = $PathToManifest.Path
        $Start.Environment['DP_TEST_ROOT'] = $Root
        $Start.ArgumentList.Add('-NoProfile')
        $Start.ArgumentList.Add('-NonInteractive')
        $Start.ArgumentList.Add('-Command')
        $Start.ArgumentList.Add(@'
$ErrorActionPreference = 'Stop'
function global:Invoke-RestMethod { throw 'Offline test' }
$env:PSModulePath = $env:DP_TEST_ROOT
Import-Module $env:DP_TEST_MANIFEST -Force
$PSDefaultParameterValues['Get-ChildItem:FollowSymlink'] = $true
$Rows = @(Find-DLLInPSModulePath -Path $env:DP_TEST_ROOT -FileName '*.dll')
if ($Rows.FullName -cnotcontains [IO.Path]::Combine($env:DP_TEST_ROOT, 'regular.dll')) { exit 2 }
if ($IsWindows) {
    if ($Rows.Count -ne 1) { exit 3 }
} else {
    if ($Rows.Count -ne 2 -or $Rows.FullName -cnotcontains "$env:DP_TEST_ROOT/literal\folder/literal.dll") { exit 4 }
}
'@)
        $Child = [Diagnostics.Process]::Start($Start)
        try {
            $Child.WaitForExit(120000) | Should -BeTrue -Because 'reading FIFO metadata can block indefinitely'
            $Child.ExitCode | Should -Be 0
        } finally {
            if (!$Child.HasExited) {
                $Child.Kill($true)
                $null = $Child.WaitForExit(5000)
            }
            $Child.Dispose()
            if ($IsWindows) {
                [IO.Directory]::Delete("$Root/linked")
            } else {
                $Literal.Delete($true)
            }
        }
    }

    It 'honors a selected root through a directory alias without descending into other links' {
        $Real = [IO.Directory]::CreateDirectory("$TestDrive/real/nested").FullName
        [IO.File]::WriteAllText("$Real/under.dll", '')
        $Rows = @(Find-DLLInPSModulePath -Path $Real -FileName under.dll -ErrorAction Stop)
        $Rows.Count | Should -Be 1
        $Rows[0].FullName | Should -BeExactly (Join-Path $Real under.dll)
        $Link = Join-Path $TestDrive linked
        if ($IsWindows) {
            $null = New-Item -ItemType Junction -Path $Link -Target "$TestDrive/real"
        } else {
            $null = [IO.Directory]::CreateSymbolicLink($Link, "$TestDrive/real")
        }
        try {
            foreach ($Search in $Link, "$Link/nested") {
                $Selected = @(Find-DLLInPSModulePath -Path $Search -FileName under.dll -WarningAction Stop -ErrorAction Stop)
                $Selected.Count | Should -Be 1
                $Selected[0].FullName | Should -BeExactly ([IO.Path]::Combine($Link, 'nested', 'under.dll'))
                $Selected[0].ModuleRoot | Should -BeExactly ([IO.Path]::GetFullPath($Search))
            }
        } finally {
            [IO.Directory]::Delete($Link)
        }
    }

    It 'keeps literal search roots separate from wildcard and separator lookalikes' {
        $Names = @('base[1]')
        if (!$IsWindows) { $Names += 'base*', 'base?', 'base\1' }
        foreach ($Name in $Names) {
            $Exact = [IO.Directory]::CreateDirectory("$TestDrive/$Name").FullName
            $Other = [IO.Directory]::CreateDirectory("$TestDrive/base1").FullName
            $Nested = [IO.Directory]::CreateDirectory("$TestDrive/base/1").FullName
            try {
                foreach ($Folder in $Exact, $Other, $Nested) {
                    [IO.File]::WriteAllText("$Folder/fixture.dll", '')
                }
                $Rows = @(Find-DLLInPSModulePath -Path $Exact -FileName fixture.dll -ErrorAction Stop -WarningAction Stop)
                $Rows.Count | Should -Be 1
                $Rows[0].FullName | Should -BeExactly ([IO.Path]::Combine($Exact, 'fixture.dll'))
                $Rows[0].ModuleRoot | Should -BeExactly $Exact
            } finally {
                [IO.Directory]::Delete($Exact, $true)
            }
        }
    }

    It 'shows finder help and file version columns without formatting away pipeline properties' {
        $Output = & (Get-Process -Id $PID).Path -NoProfile -NonInteractive -Command {
            param($Manifest, $Root)
            $ErrorActionPreference = 'Stop'
            function global:Invoke-RestMethod { throw 'Offline test' }
            $env:PSModulePath = $Root, "$PSHOME/Modules" -join [IO.Path]::PathSeparator
            Import-Module $Manifest -Force
            $Row = Find-DLLInPSModulePath -FileName OtherProduct.dll
            $Help = Get-Help DLLPickle\Find-DLLInPSModulePath -Full
            [pscustomobject]@{
                Help       = $Help.Description.Text -join ' '
                View       = $Row | Out-String -Width 400
                Source     = (Get-Command Find-DLLInPSModulePath).Module.ModuleBase
                Properties = $Row.PSObject.Properties.Name
            } | ConvertTo-Json -Compress
        } -Args $PathToManifest.Path, $TestModulePath
        $LASTEXITCODE | Should -Be 0
        $Report = $Output | ConvertFrom-Json
        $Report.Source | Should -BeExactly (Split-Path $PathToManifest.Path)
        $Report.Properties | Should -Contain 'ProductVersion'
        $Report.Properties | Should -Contain 'ParsedFileVersion'
        $Report.View | Should -Match 'FileName\s+FileVersion\s+PathScope\s+FullName'
        $Report.View | Should -Match ([regex]::Escape($script:MockDLLPath3))
        $Report.Help | Should -Match 'Microsoft Identity'
        $Report.Help | Should -Match 'without.*product'
        $Report.Help | Should -Match 'tied'
    }

    It 'orders equal internal names by ordinal full path independently of root order' {
        $Lower = [IO.Directory]::CreateDirectory("$TestDrive/alpha").FullName
        $Upper = [IO.Directory]::CreateDirectory("$TestDrive/Zulu").FullName
        [IO.File]::WriteAllText("$Lower/order.dll", '')
        [IO.File]::WriteAllText("$Upper/order.dll", '')
        $Expected = @((Join-Path $Upper order.dll), (Join-Path $Lower order.dll))
        foreach ($Search in @(@($Lower, $Upper), @($Upper, $Lower))) {
            $Rows = @(Find-DLLInPSModulePath -Path $Search -FileName order.dll -ErrorAction Stop)
            $Rows.FullName | Should -BeExactly $Expected
        }
    }

    It 'ignores inherited enumeration filters and depth when searching by filename' {
        $Rows = @(& (Get-Module DLLPickle) {
                param($Root)
                $PSDefaultParameterValues = @{
                    'Get-ChildItem:Depth'  = 0
                    'Get-ChildItem:Filter' = '*.txt'
                }
                Find-DLLInPSModulePath -Path $Root -FileName 'Microsoft.Identity.Test.dll' -ErrorAction Stop
            } $TestModulePath)
        $Rows.Count | Should -Be 2
        $Rows.FullName | Should -BeExactly @($script:MockDLLPath1, $script:MockDLLPath2)
    }

    It 'distinguishes relative Unix backslashes from nested paths and preserves ordinary PowerShell paths' {
        $Nested = [IO.Directory]::CreateDirectory("$TestDrive/lib/1").FullName
        [IO.File]::WriteAllText("$Nested/nested.dll", '')
        Push-Location -LiteralPath $TestDrive
        try {
            $Rows = @(Find-DLLInPSModulePath -Path '.\lib\1' -FileName '*.dll' -ErrorAction Stop)
            $Rows.Count | Should -Be 1
            $Rows[0].FullName | Should -BeExactly (Join-Path $Nested nested.dll)
            if (!$IsWindows) {
                $Literal = [IO.Directory]::CreateDirectory("$TestDrive/lib\1")
                [IO.File]::WriteAllText("$($Literal.FullName)/literal.dll", '')
                $Rows = @(Find-DLLInPSModulePath -Path './lib\1' -FileName '*.dll' -ErrorAction Stop)
                $Rows.Count | Should -Be 1
                $Rows[0].FullName | Should -BeExactly "$($Literal.FullName)/literal.dll"
            }
        } finally {
            Pop-Location
            if (!$IsWindows -and $Literal) { $Literal.Delete($true) }
        }
    }

    It 'keeps the most specific overlapping case alias and preserves distinct case siblings in either order' {
        $Parent = [IO.Directory]::CreateDirectory("$TestDrive/overlap").FullName
        $Upper = [IO.Directory]::CreateDirectory("$Parent/Module").FullName
        $Lower = [IO.Path]::Combine($Parent, 'module')
        $Distinct = ![IO.Directory]::Exists($Lower)
        [IO.File]::WriteAllText("$Upper/peer.dll", '')
        if ($Distinct) {
            $null = [IO.Directory]::CreateDirectory($Lower)
            [IO.File]::WriteAllText("$Lower/peer.dll", '')
        }
        foreach ($Search in @(@($Parent, $Lower), @($Lower, $Parent))) {
            $Rows = @(Find-DLLInPSModulePath -Path $Search -FileName peer.dll -ErrorAction Stop -WarningAction Stop)
            $Rows.Count | Should -Be (1 + [int]$Distinct)
            $Rows[-1].ModuleRoot | Should -BeExactly $Lower
            $Rows[-1].FullName | Should -BeExactly (Join-Path $Lower peer.dll)
            if ($Distinct) {
                $Rows[0].FullName | Should -BeExactly (Join-Path $Upper peer.dll)
                $Rows[0].ModuleRoot | Should -BeExactly $Parent
            }
        }
    }

    It 'retains equal-length roots and every newest tie despite inherited sort uniqueness' {
        $Roots = @((Split-Path $script:MockDLLPath1), (Split-Path $script:MockDLLPath2))
        Mock Get-ChildItem -ModuleName DLLPickle {
            foreach ($Folder in $LiteralPath) {
                [pscustomobject]@{
                    Name          = 'Microsoft.Identity.Test.dll'
                    DirectoryName = $Folder
                    FullName      = [IO.Path]::Combine($Folder, 'Microsoft.Identity.Test.dll')
                    UnixStat      = @{ ItemType = 'File' }
                    VersionInfo   = $script:MockVersionInfo1
                }
            }
        }
        $Rows = @(& (Get-Module DLLPickle) {
                param($Search)
                $PSDefaultParameterValues = @{ 'Sort-Object:Unique' = $true }
                Find-DLLInPSModulePath -Path $Search -FileName Microsoft.Identity.Test.dll -NewestVersion -ErrorAction Stop
            } $Roots)
        $Rows.Count | Should -Be 2
        $Rows.FullName | Should -BeExactly @($script:MockDLLPath1, $script:MockDLLPath2)
    }

    It 'classifies verified case aliases of recognized bases and their descendants without admitting case siblings' {
        $Data = Join-Path $TestDrive 'scopeData'
        $OriginalData = $env:XDG_DATA_HOME
        $OriginalPrograms = $env:ProgramFiles
        try {
            if ($IsWindows) {
                $env:ProgramFiles = $Data
                $ScopeName = 'AllUsers'
                $OtherScope = 'CurrentUser'
                $Root = [IO.Directory]::CreateDirectory("$Data/PowerShell/Modules").FullName
            } else {
                $env:XDG_DATA_HOME = $Data
                $ScopeName = 'CurrentUser'
                $OtherScope = 'AllUsers'
                $Root = [IO.Directory]::CreateDirectory("$Data/powershell/Modules").FullName
            }
            $AliasRoot = [IO.Path]::Combine($Data, 'POWERSHELL', 'Modules')
            $Distinct = ![IO.Directory]::Exists($AliasRoot)
            $Original = [IO.Directory]::CreateDirectory("$Root/Original").FullName
            [IO.File]::WriteAllText("$Original/known.dll", '')
            $Child = [IO.Directory]::CreateDirectory("$AliasRoot/Child").FullName
            [IO.File]::WriteAllText("$Child/scope.dll", '')
            $ExpectedScope = if ($Distinct) { 'Unknown' } else { $ScopeName }
            foreach ($Search in $AliasRoot, $Child) {
                $Rows = @(Find-DLLInPSModulePath -Path $Search -Scope Both -FileName scope.dll -ErrorAction Stop)
                $Rows.Count | Should -Be 1
                $Rows[0].PathScope | Should -Be $ExpectedScope
                $Rows[0].ModuleRoot | Should -BeExactly $(if ($Distinct) { $Search } else { $Child })
                $Rows[0].FullName | Should -BeExactly (Join-Path $Child scope.dll)
                { Find-DLLInPSModulePath -Path $Search -Scope $OtherScope -FileName scope.dll -ErrorAction Stop } | Should -Throw -ErrorId 'ScopePathsNotFound*'
                if ($Distinct) {
                    { Find-DLLInPSModulePath -Path $Search -Scope $ScopeName -FileName scope.dll -ErrorAction Stop } | Should -Throw -ErrorId 'ScopePathsNotFound*'
                } else {
                    $Filtered = @(Find-DLLInPSModulePath -Path $Search -Scope $ScopeName -FileName scope.dll -ErrorAction Stop)
                    $Filtered.Count | Should -Be 1
                    $Filtered[0].FullName | Should -BeExactly (Join-Path $Child scope.dll)
                }
            }
            $Known = @(Find-DLLInPSModulePath -Path $Root -Scope $ScopeName -FileName known.dll -ErrorAction Stop)
            $Known.Count | Should -Be 1
            $Known[0].ModuleRoot | Should -BeExactly $Original
        } finally {
            $env:XDG_DATA_HOME = $OriginalData
            $env:ProgramFiles = $OriginalPrograms
        }
    }

    Context 'Parameter Validation' {
        It 'Should have parameter <ParameterName>' -TestCases @(
            @{ ParameterName = 'ProductName' }
            @{ ParameterName = 'FileName' }
            @{ ParameterName = 'Path' }
            @{ ParameterName = 'ExcludeDirectories' }
            @{ ParameterName = 'Scope' }
            @{ ParameterName = 'NewestVersion' }
        ) {
            param($ParameterName)

            $Command = Get-Command -Name Find-DLLInPSModulePath
            $Command.Parameters.Keys | Should -Contain $ParameterName
        }

        It 'ProductName parameter should not be mandatory' {
            $Command = Get-Command -Name Find-DLLInPSModulePath
            $Command.Parameters['ProductName'].Attributes.Mandatory | Should -Not -Contain $true
        }

        It 'FileName parameter should not be mandatory' {
            $Command = Get-Command -Name Find-DLLInPSModulePath
            $Command.Parameters['FileName'].Attributes.Mandatory | Should -Not -Contain $true
        }

        It 'Scope should validate against CurrentUser, AllUsers, and Both' {
            $Command = Get-Command -Name Find-DLLInPSModulePath
            $ValidateSet = $Command.Parameters['Scope'].Attributes.Where{ $_ -is [System.Management.Automation.ValidateSetAttribute] }
            $ValidateSet.ValidValues | Should -Be @('CurrentUser', 'AllUsers', 'Both')
        }

        It 'NewestVersion should be a switch parameter' {
            $Command = Get-Command -Name Find-DLLInPSModulePath
            $Command.Parameters['NewestVersion'].SwitchParameter | Should -BeTrue
        }

    }

    Context 'Basic Functionality' {
        BeforeEach {
            Mock -CommandName Get-ChildItem -ModuleName DLLPickle -MockWith {
                param($Path, $Filter, [switch]$File, [switch]$Recurse)
                [void]$Path, $Filter, $File, $Recurse
                $items = @(
                    [PSCustomObject]@{
                        UnixStat    = @{ ItemType = 'File' }
                        Name        = 'Microsoft.Identity.Test.dll'
                        FullName    = $script:MockDLLPath1
                        Directory   = [PSCustomObject]@{ Name = 'TestModule1' }
                        VersionInfo = $script:MockVersionInfo1
                    }
                    [PSCustomObject]@{
                        UnixStat    = @{ ItemType = 'File' }
                        Name        = 'Microsoft.Identity.Test.dll'
                        FullName    = $script:MockDLLPath2
                        Directory   = [PSCustomObject]@{ Name = 'TestModule2' }
                        VersionInfo = $script:MockVersionInfo2
                    }
                    [PSCustomObject]@{
                        UnixStat    = @{ ItemType = 'File' }
                        Name        = 'OtherProduct.dll'
                        FullName    = $script:MockDLLPath3
                        Directory   = [PSCustomObject]@{ Name = 'TestModule3' }
                        VersionInfo = $script:MockVersionInfo3
                    }
                )
                return $items
            }
        }

        It 'retains the default identity product and intersects an explicit product and filename' {
            $OriginalPath = $env:PSModulePath
            try {
                $env:PSModulePath = $TestModulePath
                $Rows = @(Find-DLLInPSModulePath -ErrorAction Stop)
                $Rows.FullName | Should -Be @($script:MockDLLPath1, $script:MockDLLPath2)
                $Both = @(Find-DLLInPSModulePath -FileName '*.dll' -ProductName 'Other*' -ErrorAction Stop)
                $Both.Count | Should -Be 1
                $Both[0].FullName | Should -BeExactly $script:MockDLLPath3
            } finally {
                $env:PSModulePath = $OriginalPath
            }
        }

        It 'adds the parsed numeric version while preserving the raw file version' {
            $Row = @(Find-DLLInPSModulePath -Path $TestModulePath -ErrorAction Stop)[0]
            $Row.FileVersion | Should -BeOfType [string]
            $Row.FileVersion | Should -BeExactly '4.56.0.0'
            $Row.ParsedFileVersion | Should -BeOfType [version]
            $Row.ParsedFileVersion | Should -Be ([version]'4.56.0.0')
        }

        It 'Should return DLLs matching the ProductName pattern' {
            $Result = Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'Microsoft Identity'
            $Result | Should -Not -BeNullOrEmpty
            $Result.Count | Should -Be 2
        }

        It 'Should filter by FileName pattern' {
            Mock -CommandName Get-ChildItem -ModuleName DLLPickle -MockWith {
                param($Path, $Filter, [switch]$File, [switch]$Recurse)
                [void]$Path, $Filter, $File, $Recurse
                $items = @(
                    [PSCustomObject]@{
                        UnixStat    = @{ ItemType = 'File' }
                        Name        = 'Microsoft.Identity.Test.dll'
                        FullName    = $script:MockDLLPath1
                        Directory   = [PSCustomObject]@{ Name = 'TestModule1' }
                        VersionInfo = $script:MockVersionInfo1
                    }
                )
                return $items
            }

            $Result = @(Find-DLLInPSModulePath -Path $TestModulePath -FileName 'Microsoft.Identity*.dll' -ErrorAction Stop)
            $Result.Count | Should -Be 1
            $Result[0].FullName | Should -BeExactly $script:MockDLLPath1
        }

        It 'Should add custom type name to output objects' {
            $Result = Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'Microsoft Identity'
            $Result[0].PSObject.TypeNames[0] | Should -Be 'DLLPickle.ModuleDllInfo'
        }

        It 'Should return rich module DLL objects' {
            $Result = Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'Microsoft Identity'
            $Result | Should -Not -BeNullOrEmpty
            $Result[0].PSObject.TypeNames[0] | Should -Be 'DLLPickle.ModuleDllInfo'
            $Result[0].PSObject.Properties.Name | Should -Contain 'PathScope'
            $Result[0].PSObject.Properties.Name | Should -Contain 'VersionInfo'
        }
    }

    Context 'ExcludeDirectories Functionality' {
        BeforeEach {
            Mock -CommandName Get-ChildItem -ModuleName DLLPickle -MockWith {
                param($Path, $Filter, [switch]$File, [switch]$Recurse)
                [void]$Path, $Filter, $File, $Recurse
                $items = @(
                    [PSCustomObject]@{
                        UnixStat    = @{ ItemType = 'File' }
                        Name        = 'Microsoft.Identity.Test.dll'
                        FullName    = $script:MockDLLPath1
                        Directory   = [PSCustomObject]@{ Name = 'TestModule1' }
                        VersionInfo = $script:MockVersionInfo1
                    }
                    [PSCustomObject]@{
                        UnixStat    = @{ ItemType = 'File' }
                        Name        = 'Microsoft.Identity.Test.dll'
                        FullName    = $script:MockDLLPath4
                        Directory   = [PSCustomObject]@{ Name = 'en-US' }
                        VersionInfo = $script:MockVersionInfo4
                    }
                )
                return $items
            }
        }

        It 'Should exclude directories specified in ExcludeDirectories parameter' {
            $Result = Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'Microsoft Identity' -ExcludeDirectories @('en-US')
            $Result.Count | Should -Be 1
            $Result[0].FileName | Should -Not -Match 'en-US'
        }
    }

    Context 'NewestVersion Functionality' {
        BeforeEach {
            Mock -CommandName Get-ChildItem -ModuleName DLLPickle -MockWith {
                param($Path, $Filter, [switch]$File, [switch]$Recurse)
                [void]$Path, $Filter, $File, $Recurse
                $items = @(
                    [PSCustomObject]@{
                        UnixStat    = @{ ItemType = 'File' }
                        Name        = 'Microsoft.Identity.Test.dll'
                        FullName    = $script:MockDLLPath1
                        Directory   = [PSCustomObject]@{ Name = 'TestModule1' }
                        VersionInfo = $script:MockVersionInfo1
                    }
                    [PSCustomObject]@{
                        UnixStat    = @{ ItemType = 'File' }
                        Name        = 'Microsoft.Identity.Test.dll'
                        FullName    = $script:MockDLLPath2
                        Directory   = [PSCustomObject]@{ Name = 'TestModule2' }
                        VersionInfo = $script:MockVersionInfo2
                    }
                )
                return $items
            }
        }

        It 'keeps all highest numeric ties per case-insensitive actual filename across the filtered inventory' {
            $Roots = @('A', 'B', 'C', 'D', 'E') | ForEach-Object { [IO.Directory]::CreateDirectory("$TestDrive/$_").FullName }
            $Files = @(
                @{ Leaf = 'Sample.dll'; Version = '6.9'; Product = '99.0'; Original = 'Old.dll' }
                @{ Leaf = 'Sample.dll'; Version = '6.10'; Product = '3.0'; Original = 'Other.dll' }
                @{ Leaf = 'SAMPLE.dll'; Version = '6.10'; Product = '2.0'; Original = 'Other.dll' }
                @{ Leaf = 'Renamed.dll'; Version = '1.0'; Product = '1.0'; Original = 'Other.dll' }
                @{ Leaf = 'Sample.dll'; Version = '7.0'; Product = '0.0'; Original = 'Other.dll' }
            )
            Mock Get-ChildItem -ModuleName DLLPickle {
                for ($i = 0; $i -lt $Files.Count; $i++) {
                    if ($Roots[$i] -cnotin $LiteralPath) { continue }
                    $File = $Files[$i]
                    [pscustomobject]@{
                        UnixStat      = @{ ItemType = 'File' }
                        Name          = $File.Leaf
                        FullName      = Join-Path $Roots[$i] $File.Leaf
                        DirectoryName = $Roots[$i]
                        VersionInfo   = [pscustomobject]@{
                            OriginalFilename = $File.Original
                            InternalName     = 'Same.dll'
                            ProductName      = if ($i -eq 4) { 'Excluded' } else { 'Included' }
                            ProductVersion   = $File.Product
                            FileVersion      = $File.Version
                        }
                    }
                }
            }
            $Rows = @(Find-DLLInPSModulePath -Path $Roots -ProductName Included -NewestVersion -ErrorAction Stop)
            $Rows.Count | Should -Be 3
            $Rows.ModuleRoot | Should -BeExactly @($Roots[1], $Roots[2], $Roots[3])
            $Rows.FullName | Should -BeExactly @(
                (Join-Path $Roots[1] Sample.dll)
                (Join-Path $Roots[2] SAMPLE.dll)
                (Join-Path $Roots[3] Renamed.dll)
            )
        }

        It 'Should return only the newest version when NewestVersion is specified' {
            $Result = Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'Microsoft Identity' -NewestVersion
            $Result.Count | Should -Be 1
            $Result[0].FileVersion | Should -Be '4.57.0.0'
        }

        It 'Should sort by semantic version instead of string order' {
            $MockVersionInfo10 = [PSCustomObject]@{
                PSTypeName       = 'System.Diagnostics.FileVersionInfo'
                OriginalFilename = 'Microsoft.Identity.Test.dll'
                InternalName     = 'Microsoft.Identity.Test.dll'
                ProductName      = 'Microsoft Identity Client'
                ProductVersion   = '10.0.0.0'
                FileVersion      = '10.0.0.0'
                FileName         = $script:MockDLLPath2
            }

            Mock -CommandName Get-ChildItem -ModuleName DLLPickle -MockWith {
                param($Path, $Filter, [switch]$File, [switch]$Recurse)
                [void]$Path, $Filter, $File, $Recurse
                @(
                    [PSCustomObject]@{
                        UnixStat      = @{ ItemType = 'File' }
                        Name          = 'Microsoft.Identity.Test.dll'
                        FullName      = $script:MockDLLPath1
                        Directory     = [PSCustomObject]@{ Name = 'TestModule1'; Parent = [PSCustomObject]@{ FullName = $TestDrive } }
                        DirectoryName = (Split-Path -Path $script:MockDLLPath1 -Parent)
                        VersionInfo   = $script:MockVersionInfo1
                    }
                    [PSCustomObject]@{
                        UnixStat      = @{ ItemType = 'File' }
                        Name          = 'Microsoft.Identity.Test.dll'
                        FullName      = $script:MockDLLPath2
                        Directory     = [PSCustomObject]@{ Name = 'TestModule2'; Parent = [PSCustomObject]@{ FullName = $TestDrive } }
                        DirectoryName = (Split-Path -Path $script:MockDLLPath2 -Parent)
                        VersionInfo   = $MockVersionInfo10
                    }
                )
            }

            $Result = Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'Microsoft Identity' -NewestVersion
            $Result.Count | Should -Be 1
            $Result[0].FileVersion | Should -Be '10.0.0.0'
        }
    }

    Context 'Scope Functionality' {
        BeforeEach {
            $OriginalData = $env:XDG_DATA_HOME
            $env:XDG_DATA_HOME = Join-Path $TestDrive 'redirected'
            $Base = if ($IsWindows) {
                Join-Path ([Environment]::GetFolderPath('MyDocuments')) PowerShell/Modules
            } else {
                Join-Path $env:XDG_DATA_HOME powershell/Modules
            }
            $UserRoot = Join-Path $Base Contoso.Module
            $SharedRoot = Join-Path $PSHOME Modules/Shared.Module
            $Neighbor = "$Base-extra"
            Mock Test-Path -ModuleName DLLPickle { $true }
            Mock Get-ChildItem -ModuleName DLLPickle {
                foreach ($Location in $LiteralPath) {
                    [pscustomobject]@{
                        UnixStat      = @{ ItemType = 'File' }
                        Name          = 'Scope.dll'
                        DirectoryName = $Location
                        FullName      = [IO.Path]::Combine($Location, 'Scope.dll')
                        VersionInfo   = $script:MockVersionInfo1
                    }
                }
            }
        }

        AfterEach {
            $env:XDG_DATA_HOME = $OriginalData
        }

        It 'attributes a file directly in a recognized base to that directory' {
            $Rows = @(Find-DLLInPSModulePath -Path $Base -Scope CurrentUser -ErrorAction Stop)
            $Rows.Count | Should -Be 1
            $Rows[0].FullName | Should -BeExactly (Join-Path $Base Scope.dll)
            $Rows[0].ModuleRoot | Should -BeExactly $Base
        }

        It 'Should filter paths when Scope is CurrentUser' {
            $Rows = @(Find-DLLInPSModulePath -Path $UserRoot, $SharedRoot, $Neighbor -Scope CurrentUser -ErrorAction Stop)
            $Rows.Count | Should -Be 1
            $Rows[0].FullName | Should -BeExactly (Join-Path $UserRoot Scope.dll)
            $Rows[0].PathScope | Should -Be CurrentUser
        }

        It 'Should filter paths when Scope is AllUsers' {
            $Rows = @(Find-DLLInPSModulePath -Path $UserRoot, $SharedRoot, $Neighbor -Scope AllUsers -ErrorAction Stop)
            $Rows.Count | Should -Be 1
            $Rows[0].FullName | Should -BeExactly (Join-Path $SharedRoot Scope.dll)
            $Rows[0].PathScope | Should -Be AllUsers
        }

        It 'Should classify paths as Unknown when roots do not match known scopes' {
            $Rows = @(Find-DLLInPSModulePath -Path $Neighbor -Scope Both -ErrorAction Stop)
            $Rows.Count | Should -Be 1
            $Rows[0].FullName | Should -BeExactly (Join-Path $Neighbor Scope.dll)
            $Rows[0].PathScope | Should -Be Unknown
        }

        It 'Should write error when Scope produces no valid paths' {
            Mock -CommandName Test-Path -ModuleName DLLPickle -MockWith { $true }
            $UnknownScopedPath = Join-Path -Path $TestDrive -ChildPath 'UnknownScopedPath'
            { Find-DLLInPSModulePath -Path @($UnknownScopedPath) -Scope CurrentUser -ProductName 'Microsoft Identity' -ErrorAction Stop } | Should -Throw -ErrorId 'ScopePathsNotFound*'
        }

        It 'Should write error when no valid paths are provided' {
            Mock -CommandName Test-Path -ModuleName DLLPickle -MockWith { $false }
            { Find-DLLInPSModulePath -Path @('C:\InvalidA', 'C:\InvalidB') -Scope Both -ProductName 'Microsoft Identity' -ErrorAction Stop } | Should -Throw -ErrorId 'NoValidModulePaths*'
        }
    }

    Context 'Warning and Error Handling' {
        BeforeEach {
            Mock -CommandName Get-ChildItem -ModuleName DLLPickle -MockWith {
                param($Path, $Filter, [switch]$File, [switch]$Recurse)
                [void]$Path, $Filter, $File, $Recurse
                return @()
            }
        }

        It 'Should write warning when path does not exist' {
            $NonExistentPath = Join-Path -Path $TestDrive -ChildPath 'NonExistent'
            Mock -CommandName Test-Path -ModuleName DLLPickle -MockWith {
                param($LiteralPath)
                return $LiteralPath -ne $NonExistentPath
            }

            $Result = Find-DLLInPSModulePath -Path @($NonExistentPath, $TestModulePath) -ProductName 'Test' -WarningVariable warnings -WarningAction SilentlyContinue -ErrorAction SilentlyContinue
            [void]$Result
            $warnings | Should -Not -BeNullOrEmpty
            ($warnings | Out-String) | Should -Match 'Path does not exist or is not accessible'
        }

        It 'Should write warning when no DLLs are found' {
            Mock -CommandName Test-Path -ModuleName DLLPickle -MockWith { $true }
            $Result = Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'NonExistentProduct' -WarningVariable warnings -WarningAction SilentlyContinue
            [void]$Result
            $warnings | Should -Not -BeNullOrEmpty
        }
    }

    Context 'Output Type' {
        BeforeEach {
            Mock -CommandName Get-ChildItem -ModuleName DLLPickle -MockWith {
                param($Path, $Filter, [switch]$File, [switch]$Recurse)
                [void]$Path, $Filter, $File, $Recurse
                $items = @(
                    [PSCustomObject]@{
                        UnixStat      = @{ ItemType = 'File' }
                        Name          = 'Microsoft.Identity.Test.dll'
                        FullName      = $script:MockDLLPath1
                        Directory     = [PSCustomObject]@{ Name = 'TestModule1'; Parent = [PSCustomObject]@{ FullName = $TestDrive } }
                        DirectoryName = (Split-Path -Path $script:MockDLLPath1 -Parent)
                        VersionInfo   = $script:MockVersionInfo1
                    }
                )
                return $items
            }
        }

        It 'Should return objects with DLLPickle.ModuleDllInfo type' {
            $Result = Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'Microsoft Identity'
            $Result[0].PSObject.TypeNames | Should -Contain 'DLLPickle.ModuleDllInfo'
            $Result[0].VersionInfo.PSObject.TypeNames | Should -Contain 'System.Diagnostics.FileVersionInfo'
        }

        It 'Should populate mapped properties for rich output objects' {
            $Base = if ($IsWindows) {
                Join-Path ([Environment]::GetFolderPath('MyDocuments')) PowerShell/Modules
            } elseif ([IO.Path]::IsPathFullyQualified([string]$env:XDG_DATA_HOME)) {
                Join-Path $env:XDG_DATA_HOME powershell/Modules
            } else {
                Join-Path $HOME .local/share/powershell/Modules
            }
            $ScopedModuleRoot = Join-Path $Base Contoso.Module
            $ScopedDirectory = Join-Path -Path $ScopedModuleRoot -ChildPath 'lib'
            $ScopedFullName = Join-Path -Path $ScopedDirectory -ChildPath 'Microsoft.Identity.Test.dll'

            Mock -CommandName Test-Path -ModuleName DLLPickle -MockWith { $true }
            Mock -CommandName Get-ChildItem -ModuleName DLLPickle -MockWith {
                param($Path, $Filter, [switch]$File, [switch]$Recurse)
                [void]$Path, $Filter, $File, $Recurse
                @(
                    [PSCustomObject]@{
                        UnixStat      = @{ ItemType = 'File' }
                        Name          = 'Microsoft.Identity.Test.dll'
                        FullName      = $ScopedFullName
                        Directory     = [PSCustomObject]@{ Name = 'lib'; Parent = [PSCustomObject]@{ FullName = $ScopedModuleRoot } }
                        DirectoryName = $ScopedDirectory
                        VersionInfo   = $script:MockVersionInfo1
                    }
                )
            }

            $Result = Find-DLLInPSModulePath -Path @($ScopedModuleRoot) -Scope CurrentUser -ProductName 'Microsoft Identity'

            $Result | Should -Not -BeNullOrEmpty
            $Result[0].FileName | Should -Be 'Microsoft.Identity.Test.dll'
            $Result[0].FullName | Should -Be $ScopedFullName
            $Result[0].Directory | Should -Be $ScopedDirectory
            $Result[0].ModuleRoot | Should -Be $ScopedModuleRoot
            $Result[0].PathScope | Should -Be 'CurrentUser'
            $Result[0].VersionInfo | Should -Not -BeNullOrEmpty
        }
    }

    Context 'Pattern and Version Edge Cases' {
        It 'Should respect wildcard ProductName patterns directly' {
            Mock -CommandName Test-Path -ModuleName DLLPickle -MockWith { $true }
            Mock -CommandName Get-ChildItem -ModuleName DLLPickle -MockWith {
                param($Path, $Filter, [switch]$File, [switch]$Recurse)
                [void]$Path, $Filter, $File, $Recurse
                @(
                    [PSCustomObject]@{
                        UnixStat      = @{ ItemType = 'File' }
                        Name          = 'Microsoft.Identity.Test.dll'
                        FullName      = $script:MockDLLPath1
                        Directory     = [PSCustomObject]@{ Name = 'TestModule1'; Parent = [PSCustomObject]@{ FullName = $TestDrive } }
                        DirectoryName = (Split-Path -Path $script:MockDLLPath1 -Parent)
                        VersionInfo   = $script:MockVersionInfo1
                    }
                )
            }

            $Result = Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'Microsoft*Client'
            $Result | Should -Not -BeNullOrEmpty
            $Result.Count | Should -Be 1
        }

        It 'Should ignore entries with null VersionInfo and not throw' {
            Mock -CommandName Test-Path -ModuleName DLLPickle -MockWith { $true }
            Mock -CommandName Get-ChildItem -ModuleName DLLPickle -MockWith {
                param($Path, $Filter, [switch]$File, [switch]$Recurse)
                [void]$Path, $Filter, $File, $Recurse
                @(
                    [PSCustomObject]@{
                        UnixStat      = @{ ItemType = 'File' }
                        Name          = 'Microsoft.Identity.Test.dll'
                        FullName      = $script:MockDLLPath1
                        Directory     = [PSCustomObject]@{ Name = 'TestModule1'; Parent = [PSCustomObject]@{ FullName = $TestDrive } }
                        DirectoryName = (Split-Path -Path $script:MockDLLPath1 -Parent)
                        VersionInfo   = $null
                    }
                )
            }

            { Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'Microsoft Identity' -WarningAction SilentlyContinue } | Should -Not -Throw
            $Result = Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'Microsoft Identity' -WarningAction SilentlyContinue
            $Result | Should -BeNullOrEmpty
        }

        It 'Should use fallback ordering when FileVersion cannot be parsed' {
            $InvalidVersionInfo = [PSCustomObject]@{
                PSTypeName       = 'System.Diagnostics.FileVersionInfo'
                OriginalFilename = 'Microsoft.Identity.Test.dll'
                InternalName     = 'Microsoft.Identity.Test.dll'
                ProductName      = 'Microsoft Identity Client'
                ProductVersion   = 'unknown'
                FileVersion      = 'not.a.version'
                FileName         = $script:MockDLLPath1
            }

            Mock -CommandName Test-Path -ModuleName DLLPickle -MockWith { $true }
            Mock -CommandName Get-ChildItem -ModuleName DLLPickle -MockWith {
                param($Path, $Filter, [switch]$File, [switch]$Recurse)
                [void]$Path, $Filter, $File, $Recurse
                @(
                    [PSCustomObject]@{
                        UnixStat      = @{ ItemType = 'File' }
                        Name          = 'Microsoft.Identity.Test.dll'
                        FullName      = $script:MockDLLPath1
                        Directory     = [PSCustomObject]@{ Name = 'TestModule1'; Parent = [PSCustomObject]@{ FullName = $TestDrive } }
                        DirectoryName = (Split-Path -Path $script:MockDLLPath1 -Parent)
                        VersionInfo   = $InvalidVersionInfo
                    }
                    [PSCustomObject]@{
                        UnixStat      = @{ ItemType = 'File' }
                        Name          = 'Microsoft.Identity.Test.dll'
                        FullName      = $script:MockDLLPath2
                        Directory     = [PSCustomObject]@{ Name = 'TestModule2'; Parent = [PSCustomObject]@{ FullName = $TestDrive } }
                        DirectoryName = (Split-Path -Path $script:MockDLLPath2 -Parent)
                        VersionInfo   = $script:MockVersionInfo2
                    }
                )
            }

            $Result = Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'Microsoft Identity' -NewestVersion
            $Result | Should -Not -BeNullOrEmpty
            $Result.Count | Should -Be 1
            $Result[0].FileVersion | Should -Be '4.57.0.0'
        }
    }

    Context 'Help Metadata' {
        It 'Should include complete comment-based help sections' {
            $Help = Get-Help -Name Find-DLLInPSModulePath -Full

            $Help.Synopsis | Should -Not -BeNullOrEmpty
            $Help.Description.Text | Should -Not -BeNullOrEmpty
            $Help.Parameters.Parameter | Where-Object { $_.Name -eq 'Scope' } | Should -Not -BeNullOrEmpty
            $Help.Examples.Example | Should -Not -BeNullOrEmpty
        }
    }

    Context 'Verbose Output' {
        BeforeEach {
            Mock -CommandName Get-ChildItem -ModuleName DLLPickle -MockWith {
                param($Path, $Filter, [switch]$File, [switch]$Recurse)
                [void]$Path, $Filter, $File, $Recurse
                return @()
            }
            Mock -CommandName Test-Path -ModuleName DLLPickle -MockWith { $true }
        }

        It 'Should write verbose messages when -Verbose is used' {
            $VerboseMessages = Find-DLLInPSModulePath -Path $TestModulePath -ProductName 'Test' -Verbose 4>&1
            $VerboseMessages | Where-Object { $_ -match 'Enumerating DLLs' } | Should -Not -BeNullOrEmpty
        }
    }
}
