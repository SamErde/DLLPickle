BeforeAll {
    $Manifest = (Resolve-Path "$PSScriptRoot/../../src/DLLPickle/DLLPickle.psd1").Path
    # The import-time update check stops before HTTP when no installed copy is discoverable.
    $OriginalPath = $env:PSModulePath
    try {
        $env:PSModulePath = $TestDrive
        Import-Module $Manifest -Force -ErrorAction Stop
    } finally {
        $env:PSModulePath = $OriginalPath
    }

    function Initialize-TestInstallation {
        param($Root, $Name, $Version = '1.0.0')

        $Base = [IO.Path]::Combine($Root, $Name, $Version)
        $null = [IO.Directory]::CreateDirectory($Base)
        Set-Content -LiteralPath "$Base/$Name.psd1" -Value "@{ ModuleVersion = '$Version'; RootModule = '$Name.psm1'; FunctionsToExport = @() }"
        Set-Content -LiteralPath "$Base/$Name.psm1" -Value "throw 'Discovery must not import $Name'"
        $Base
    }

    function Initialize-TestLibrary {
        param($Base, $Version)

        $Class = 'Fixture' + [guid]::NewGuid().ToString('N')
        $null = [IO.Directory]::CreateDirectory($Base)
        $Source = @"
using System.Reflection;
[assembly: AssemblyVersion("1.2.3.4")]
[assembly: AssemblyFileVersion("$Version")]
[assembly: AssemblyInformationalVersion("9.8.7.6")]
public class $Class {}
"@
        # Windows reads a Win32 version resource. Add-Type alone emits only the managed attributes.
        $Tree = [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText($Source)
        $Core = [Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile([object].Assembly.Location)
        $Options = [Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions]::new([Microsoft.CodeAnalysis.OutputKind]::DynamicallyLinkedLibrary)
        $Compilation = [Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create($Class, [Microsoft.CodeAnalysis.SyntaxTree[]]@($Tree), [Microsoft.CodeAnalysis.MetadataReference[]]@($Core), $Options)
        $Resources = $Compilation.CreateDefaultWin32Resources($true, $true, $null, $null)
        $File = [IO.File]::Create("$Base/Microsoft.Identity.Client.dll")
        try {
            $Result = $Compilation.Emit($File, $null, $null, $Resources, $null, $null, [Threading.CancellationToken]::None)
            if (!$Result.Success) { throw ($Result.Diagnostics -join [Environment]::NewLine) }
        } finally {
            $File.Dispose()
            $Resources.Dispose()
        }
    }

    $First = Join-Path $TestDrive first
    $Second = Join-Path $TestDrive second
    $Alpha = Initialize-TestInstallation $First DPAlpha
    Initialize-TestLibrary $Alpha '6.9.0.0'
}

Describe 'Module discovery' {
    BeforeEach {
        $OriginalPath = $env:PSModulePath
        $env:PSModulePath = $First, $Second -join [IO.Path]::PathSeparator
    }

    AfterEach {
        $env:PSModulePath = $OriginalPath
    }

    It 'summarizes one installation with four typed properties using file version' {
        $Rows = @(Get-ModulesWithVersionSortedIdentityClient -Name DPAlpha -ErrorAction Stop)
        $Rows.Count | Should -Be 1
        $Row = $Rows[0]
        $Row.PSObject.Properties.Name | Should -Be @('Name', 'ModuleBase', 'ModuleVersion', 'DLLVersion')
        $Row.Name | Should -BeOfType [string]
        $Row.Name | Should -BeExactly DPAlpha
        $Row.ModuleBase | Should -BeOfType [string]
        $Row.ModuleBase | Should -BeExactly $Alpha
        $Row.ModuleVersion | Should -BeOfType [version]
        $Row.ModuleVersion | Should -Be ([version]'1.0.0')
        $Row.DLLVersion | Should -BeOfType [version]
        $Row.DLLVersion | Should -Be ([version]'6.9.0.0')
    }

    It 'keeps the valid row and reports the missing name without including the working directory' {
        $Unrelated = Join-Path $TestDrive unrelated
        Initialize-TestLibrary $Unrelated '8.0.0.0'
        Push-Location $Unrelated
        try {
            $Rows = @(Get-ModulesWithVersionSortedIdentityClient -Name DPAlpha, DPMissing -ErrorVariable Problems -ErrorAction SilentlyContinue -WarningVariable Warnings)
            $Rows.Count | Should -Be 1
            $Rows[0].ModuleBase | Should -BeExactly $Alpha
            $Problems.Count | Should -Be 1
            $Problems[0].ToString() | Should -Match 'DPMissing'
            $Warnings | Should -BeNullOrEmpty
        } finally {
            Pop-Location
        }
    }

    It 'returns one decorated candidate at the highest version in the first root despite a duplicate and newer copy elsewhere' {
        $null = Initialize-TestInstallation $First DPTwin '1.0.0'
        $Expected = Initialize-TestInstallation $First DPTwin '2.0.0'
        $null = Initialize-TestInstallation $Second DPTwin '2.0.0'
        $null = Initialize-TestInstallation $Second DPTwin '3.0.0'
        $Candidates = @(Get-ModuleImportCandidate DPTwin -ErrorAction Stop)
        $Candidates.Count | Should -Be 1
        $Candidate = $Candidates[0]
        $Candidate | Should -BeOfType [System.Management.Automation.PSModuleInfo]
        $Candidate.PSTypeNames[0] | Should -BeExactly 'DLLPickle.ModuleImportCandidate'
        $Candidate.ModuleBase | Should -BeExactly $Expected
        $Candidate.Version | Should -Be ([version]'2.0.0')
    }

    It 'compares property-bound records together like a name array' {
        $Beta = Initialize-TestInstallation $Second DPBeta
        Initialize-TestLibrary $Beta '7.0.0.0'
        $Pair = [pscustomobject]@{ Name = 'DPAlpha' }, [pscustomobject]@{ Name = 'DPBeta' }
        $Direct = Get-ModulesWithVersionSortedIdentityClient -Name $Pair.Name -ErrorAction Stop
        $Piped = $Pair | Get-ModulesWithVersionSortedIdentityClient -ErrorAction Stop
        $Piped.Name | Should -Be @('DPBeta', 'DPAlpha')
        $Piped.ModuleBase | Should -Be $Direct.ModuleBase
        $Piped.DLLVersion | Should -Be $Direct.DLLVersion
    }

    It 'selects file version 6.10 over 6.9 within one installation' {
        $Multi = Initialize-TestInstallation $First DPMulti
        Initialize-TestLibrary "$Multi/legacy" '6.9.0.0'
        Initialize-TestLibrary "$Multi/current" '6.10.0.0'
        $Rows = @(Get-ModulesWithVersionSortedIdentityClient DPMulti -ErrorAction Stop)
        $Rows.Count | Should -Be 1
        $Rows[0].DLLVersion | Should -Be ([version]'6.10.0.0')
    }

    It 'reports unusable metadata once and preserves other usable file versions' {
        $Bad = Initialize-TestInstallation $First DPBad
        Set-Content "$Bad/Microsoft.Identity.Client.dll" 'No version resource'
        $Mixed = Initialize-TestInstallation $First DPMixed
        Initialize-TestLibrary $Mixed '4.2.0.0'
        $null = New-Item "$Mixed/other" -ItemType Directory
        Copy-Item "$Bad/Microsoft.Identity.Client.dll" "$Mixed/other/"
        $Rows = @(Get-ModulesWithVersionSortedIdentityClient DPBad, DPMixed -ErrorAction SilentlyContinue -ErrorVariable Problems)
        $Rows.Count | Should -Be 1
        $Rows[0].DLLVersion | Should -Be ([version]'4.2.0.0')
        $Problems.Count | Should -Be 1
        $Problems[0].ToString() | Should -Match 'DPBad'
        { Get-ModulesWithVersionSortedIdentityClient DPBad -ErrorAction Stop } | Should -Throw '*DPBad*'
    }

    It 'resolves each name once for arrays and piped strings' {
        $Names = 'DPAlpha', 'DPAlpha', 'DPMissing', 'DPMissing'
        $Direct = @(Get-ModuleImportCandidate -Name $Names -ErrorAction SilentlyContinue -ErrorVariable DirectErrors)
        $Piped = @($Names | Get-ModuleImportCandidate -ErrorAction SilentlyContinue -ErrorVariable PipelineErrors)
        $Direct.Count | Should -Be 1
        $Piped.Count | Should -Be 1
        $Piped[0].ModuleBase | Should -BeExactly $Direct[0].ModuleBase
        $DirectErrors.Count | Should -Be 1
        $PipelineErrors.Count | Should -Be 1
        @(Get-ModulesWithVersionSortedIdentityClient DPAlpha, DPAlpha).Count | Should -Be 1
    }

    It 'orders distinct candidates with equal file versions by name' {
        $Zulu = Initialize-TestInstallation $Second DPZulu
        Initialize-TestLibrary $Zulu '6.9.0.0'
        $Rows = Get-ModulesWithVersionSortedIdentityClient DPZulu, DPAlpha
        $Rows.Name | Should -Be @('DPAlpha', 'DPZulu')
    }

    It 'keeps unknown roots unrestricted and selects the copy in the requested scope' {
        $OriginalData = $env:XDG_DATA_HOME
        $OriginalProgramFiles = $env:ProgramFiles
        try {
            if ($IsWindows) {
                $env:ProgramFiles = Join-Path $TestDrive shared
                $KnownRoot = Join-Path $env:ProgramFiles PowerShell/Modules
                $Scope = 'AllUsers'
            } else {
                $env:XDG_DATA_HOME = Join-Path $TestDrive user
                $KnownRoot = Join-Path $env:XDG_DATA_HOME powershell/Modules
                $Scope = 'CurrentUser'
            }
            $Expected = Initialize-TestInstallation $KnownRoot DPAlpha
            $env:PSModulePath = $First, $KnownRoot -join [IO.Path]::PathSeparator
            (Get-ModuleImportCandidate DPAlpha).Scope | Should -BeExactly 'Unknown'
            $Scoped = Get-ModuleImportCandidate DPAlpha -Scope $Scope -ErrorAction Stop
            $Scoped.Scope | Should -BeExactly $Scope
            $Scoped.ModuleBase | Should -BeExactly $Expected
        } finally {
            $env:ProgramFiles = $OriginalProgramFiles
            $env:XDG_DATA_HOME = $OriginalData
        }
    }

    It 'excludes a case-only lookalike from scoped discovery and still finds the known root' {
        $OriginalData = $env:XDG_DATA_HOME
        $OriginalProgramFiles = $env:ProgramFiles
        try {
            if ($IsWindows) {
                $env:ProgramFiles = Join-Path $TestDrive caseShared
                $Parent = Join-Path $env:ProgramFiles PowerShell
                $Scope = 'AllUsers'
            } else {
                $env:XDG_DATA_HOME = Join-Path $TestDrive caseUser
                $Parent = Join-Path $env:XDG_DATA_HOME powershell
                $Scope = 'CurrentUser'
            }
            $Other = Join-Path $Parent modules
            $Known = Join-Path $Parent Modules
            $null = Initialize-TestInstallation $Other DPScopeCase '2.0.0'
            $env:PSModulePath = $Other
            (Get-ModuleImportCandidate DPScopeCase -ErrorAction Stop).Scope | Should -BeExactly 'Unknown'
            { Get-ModuleImportCandidate DPScopeCase -Scope $Scope -ErrorAction Stop } | Should -Throw '*No usable installation*'

            $Distinct = !(Test-Path -LiteralPath $Known)
            $Expected = if ($Distinct) {
                Initialize-TestInstallation $Known DPScopeCase
            } else {
                Join-Path $Known DPScopeCase/2.0.0
            }
            $env:PSModulePath = $Other, $Known -join [IO.Path]::PathSeparator
            $Scoped = Get-ModuleImportCandidate DPScopeCase -Scope $Scope -ErrorAction Stop
            $Scoped.Scope | Should -BeExactly $Scope
            $Scoped.ModuleBase | Should -BeExactly $Expected
            if (!$Distinct) {
                $Aliases = @(Get-ModuleImportCandidate dpscopecase, DPScopeCase -Scope $Scope -ErrorAction Stop)
                $Aliases.Count | Should -Be 1
                $Aliases[0].ModuleBase | Should -BeExactly $Expected
            }
        } finally {
            $env:ProgramFiles = $OriginalProgramFiles
            $env:XDG_DATA_HOME = $OriginalData
        }
    }

    It 'recurses only at the literal validated base and never for missing names' {
        Mock Get-ChildItem -ModuleName DLLPickle -ParameterFilter { $Recurse } {
            if ($Path -or @($LiteralPath).Count -ne 1 -or $LiteralPath[0] -cne $Alpha -or $FollowSymlink) {
                throw 'Recursive search escaped the candidate'
            }
            Get-Item -LiteralPath "$Alpha/Microsoft.Identity.Client.dll"
        }
        $Rows = @(Get-ModulesWithVersionSortedIdentityClient DPMissing, DPAbsent -ErrorAction SilentlyContinue -ErrorVariable Problems)
        $Rows.Count | Should -Be 0
        $Problems.Count | Should -Be 2
        Should -Invoke Get-ChildItem -ModuleName DLLPickle -ParameterFilter { $Recurse } -Exactly -Times 0
        $Valid = Get-ModulesWithVersionSortedIdentityClient DPAlpha, DPMissing -ErrorAction SilentlyContinue
        $Valid.ModuleBase | Should -BeExactly $Alpha
        Should -Invoke Get-ChildItem -ModuleName DLLPickle -ParameterFilter { $Recurse } -Exactly -Times 1
    }

    It 'rejects a module directory linked outside its root and ignores linked files' {
        $Outside = Initialize-TestInstallation "$TestDrive/outside" DPLinked
        Initialize-TestLibrary $Outside '8.0.0.0'
        $LinkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        $null = New-Item "$First/DPLinked" -ItemType $LinkType -Target (Split-Path $Outside)
        $Local = Initialize-TestInstallation $Second DPLocal
        $null = New-Item "$Local/redirect" -ItemType $LinkType -Target $Outside
        if (!$IsWindows) {
            $null = New-Item "$Local/Microsoft.Identity.Client.dll" -ItemType SymbolicLink -Target "$Outside/Microsoft.Identity.Client.dll"
        }
        $Rows = @(Get-ModulesWithVersionSortedIdentityClient DPLinked, DPLocal -ErrorVariable Problems -ErrorAction SilentlyContinue)
        $Rows.Count | Should -Be 0
        $Problems.Count | Should -Be 1
        $Problems[0].ToString() | Should -Match 'DPLinked'
    }

    It 'rejects a linked version that exposes a differently cased installation' {
        $Local = Initialize-TestInstallation $First dpversionlink
        $OtherRoot = if (Test-Path -LiteralPath "$First/DPVersionLink") { $Second } else { $First }
        $Higher = Initialize-TestInstallation $OtherRoot DPVersionLink '2.0.0'
        $LinkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        $null = New-Item "$First/dpversionlink/2.0.0" -ItemType $LinkType -Target $Higher
        (Get-ModuleImportCandidate dpversionlink -ErrorAction Stop).ModuleBase | Should -BeExactly $Local
    }

    It 'rejects paths, wildcards and blank names without dropping valid peers' {
        $Names = '../second/DPAlpha', '..', '.', "$First/DPAlpha", 'DP*', ' ', '', 'DPAlpha'
        $Rows = @(Get-ModulesWithVersionSortedIdentityClient -Name $Names -ErrorAction SilentlyContinue -ErrorVariable Problems)
        $Rows.Count | Should -Be 1
        $Rows[0].ModuleBase | Should -BeExactly $Alpha
        $Problems.Count | Should -Be 7
        { Get-ModulesWithVersionSortedIdentityClient DPMissing, DPAlpha -ErrorAction Stop } | Should -Throw '*DPMissing*'
    }

    It 'shows candidate scope and the four comparison fields in a clean process without loading the inspected module or DLL' {
        $Output = & (Get-Process -Id $PID).Path -NoProfile -NonInteractive -Command {
            param($Manifest, $Root, $Base)
            $ErrorActionPreference = 'Stop'
            function global:Invoke-RestMethod { throw 'Offline test' }
            Import-Module $Manifest -Force
            $env:PSModulePath = $Root
            $Candidate = Get-ModuleImportCandidate DPAlpha
            $Summary = Get-ModulesWithVersionSortedIdentityClient DPAlpha
            $Identity = [Reflection.AssemblyName]::GetAssemblyName("$Base/Microsoft.Identity.Client.dll")
            [pscustomobject]@{
                CandidateSource = (Get-Command Get-ModuleImportCandidate).Module.ModuleBase
                ComparisonSource = (Get-Command Get-ModulesWithVersionSortedIdentityClient).Module.ModuleBase
                Candidate = $Candidate | Out-String -Width 300
                Summary = $Summary | Out-String -Width 300
                Imported = [bool](Get-Module DPAlpha)
                Loaded = $Identity.FullName -in [AppDomain]::CurrentDomain.GetAssemblies().FullName
            } | ConvertTo-Json -Compress
        } -Args $Manifest, $First, $Alpha
        $LASTEXITCODE | Should -Be 0
        $Report = $Output | ConvertFrom-Json
        $Report.CandidateSource | Should -BeExactly (Split-Path $Manifest)
        $Report.ComparisonSource | Should -BeExactly (Split-Path $Manifest)
        $Report.Imported | Should -BeFalse
        $Report.Loaded | Should -BeFalse
        foreach ($Label in 'Name', 'Version', 'ModuleBase', 'Scope') {
            $Report.Candidate | Should -Match "\b$Label\b"
        }
        foreach ($Label in 'Name', 'ModuleVersion', 'ModuleBase', 'DLLVersion') {
            $Report.Summary | Should -Match "\b$Label\b"
        }
    }

    It 'explains string and property-name pipeline input in the imported command help' {
        $CandidateHelp = Get-Help DLLPickle\Get-ModuleImportCandidate -Parameter Name
        $SummaryHelp = Get-Help DLLPickle\Get-ModulesWithVersionSortedIdentityClient -Parameter Name
        $CandidateHelp.Description.Text | Should -Match 'pipeline.*strings|strings.*pipeline'
        $SummaryHelp.Description.Text | Should -Match 'Name property'
    }

    It 'omits a candidate with only a similarly named file and provides verbose context' {
        $Empty = Initialize-TestInstallation $First DPEmpty
        Copy-Item "$Alpha/Microsoft.Identity.Client.dll" "$Empty/Microsoft.Identity.Client.dll.bak"
        $Records = @(Get-ModulesWithVersionSortedIdentityClient DPEmpty -Verbose -ErrorAction Stop 4>&1)
        @($Records | Where-Object { $_ -isnot [System.Management.Automation.VerboseRecord] }).Count | Should -Be 0
        $Records.Message -join ' ' | Should -Match 'No .*Microsoft.Identity.Client.dll.*DPEmpty'
    }

    It 'retains a correctly spelled installation after a differently cased request' {
        $Rows = @(Get-ModulesWithVersionSortedIdentityClient dpalpha, DPAlpha -ErrorAction SilentlyContinue)
        $Rows.Count | Should -Be 1
        $Rows[0].ModuleBase | Should -BeExactly $Alpha
    }

    It 'diagnoses malformed names individually without losing valid candidate peers' {
        $Names = $null, ('DP' + [char]0 + 'Bad'), 'DPAlpha'
        $Candidates = @(Get-ModuleImportCandidate -Name $Names -ErrorVariable Problems -ErrorAction SilentlyContinue)
        $Candidates.Count | Should -Be 1
        $Candidates[0].ModuleBase | Should -BeExactly $Alpha
        $Problems.Count | Should -Be 2
    }

    It 'reports an explicitly null Name like the equivalent array and distinguishes omitted input' {
        $Pair = [pscustomobject]@{ Name = $null }, [pscustomobject]@{ Name = 'DPMissing' }
        Get-ModulesWithVersionSortedIdentityClient -Name $Pair.Name -ErrorAction SilentlyContinue -ErrorVariable DirectErrors
        $Pair | Get-ModulesWithVersionSortedIdentityClient -ErrorAction SilentlyContinue -ErrorVariable PipelineErrors
        $DirectErrors.Count | Should -Be 2
        $PipelineErrors.Count | Should -Be 2
        { $Pair | Get-ModulesWithVersionSortedIdentityClient -ErrorAction Stop } | Should -Throw '*literal module name*'
        { Get-ModulesWithVersionSortedIdentityClient -ErrorAction Stop } | Should -Not -Throw
    }

    It 'resolves a literal module name containing a backtick' {
        $Expected = Initialize-TestInstallation $First 'DP`Tick'
        $Candidate = Get-ModuleImportCandidate 'DP`Tick' -ErrorAction Stop
        $Candidate.ModuleBase | Should -BeExactly $Expected
    }

    It 'keeps equal-version rows in the same order when names differ by case' {
        $Upper = Initialize-TestInstallation $First DPCase
        Initialize-TestLibrary $Upper '5.0.0.0'
        $Distinct = !(Test-Path -LiteralPath "$First/dpcase")
        if ($Distinct) {
            $Lower = Initialize-TestInstallation $First dpcase
            Initialize-TestLibrary $Lower '5.0.0.0'
        }
        $Forward = @(Get-ModulesWithVersionSortedIdentityClient DPCase, dpcase -ErrorAction Stop)
        $Reverse = @(Get-ModulesWithVersionSortedIdentityClient dpcase, DPCase -ErrorAction Stop)
        $Forward.Count | Should -Be (1 + [int]$Distinct)
        $Forward.Name | Should -BeExactly $Reverse.Name
    }

    It 'distinguishes a separate installation from an alias even with a matching manifest filename' {
        $Root = Join-Path $TestDrive Identity
        $env:PSModulePath = $Root
        $Expected = [IO.Directory]::CreateDirectory("$Root/DPCase/1.0.0").FullName
        Set-Content -LiteralPath "$Expected/DPCase.psd1" -Value "@{ ModuleVersion = '1.0.0' }"
        if (!(Test-Path -LiteralPath "$Root/dpcase")) {
            foreach ($Spelling in 'dpcase', 'DPCase') {
                $null = [IO.Directory]::CreateDirectory("$Root/$Spelling/2.0.0")
                Set-Content -LiteralPath "$Root/$Spelling/2.0.0/dpcase.psd1" -Value "@{ ModuleVersion = '2.0.0' }"
            }
        } else {
            (Get-ModuleImportCandidate dpcase -ErrorAction Stop).ModuleBase | Should -BeExactly $Expected
        }
        (Get-ModuleImportCandidate DPCase -ErrorAction Stop).ModuleBase | Should -BeExactly $Expected
    }

    It 'identifies an unusable file under verbose without treating lower versions as invalid' {
        $Base = Initialize-TestInstallation $First DPPartial
        Initialize-TestLibrary "$Base/current" '6.10.0.0'
        Initialize-TestLibrary "$Base/older" '6.9.0.0'
        $BadFile = Join-Path $Base Microsoft.Identity.Client.dll
        Set-Content -LiteralPath $BadFile -Value 'No version resource'
        $Records = Get-ModulesWithVersionSortedIdentityClient DPPartial -Verbose -ErrorAction Stop 4>&1
        $Messages = @($Records | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] -and $_.Message -like '*Microsoft.Identity.Client.dll*' })
        $Messages.Count | Should -Be 1
        $Messages[0].Message | Should -Match ([regex]::Escape($BadFile))
        $Records.DLLVersion | Should -Be ([version]'6.10.0.0')
    }

    It 'orders distinct Unicode spellings consistently when the filesystem preserves both' {
        $Composed = 'DPCaf' + [char]0xe9
        $Decomposed = 'DPCafe' + [char]0x301
        $One = Initialize-TestInstallation $First $Composed
        Initialize-TestLibrary $One '5.0.0.0'
        $Distinct = !(Test-Path -LiteralPath "$First/$Decomposed")
        if ($Distinct) {
            $Two = Initialize-TestInstallation $First $Decomposed
            Initialize-TestLibrary $Two '5.0.0.0'
        }
        $Forward = @(Get-ModulesWithVersionSortedIdentityClient $Composed, $Decomposed -ErrorAction Stop)
        $Reverse = @(Get-ModulesWithVersionSortedIdentityClient $Decomposed, $Composed -ErrorAction Stop)
        $Forward.Count | Should -Be (1 + [int]$Distinct)
        $Forward[0].Name.Length | Should -Be $Reverse[0].Name.Length
    }

    It 'keeps root precedence when search paths differ only in case' {
        $Early = Join-Path $TestDrive Early
        $Late = Join-Path $TestDrive early
        $FirstCopy = Initialize-TestInstallation $Early DPRoot '1.0.0'
        $Distinct = !(Test-Path -LiteralPath $Late)
        $SecondCopy = Initialize-TestInstallation $Late DPRoot '2.0.0'
        if ($IsWindows -and $Early -match '^[a-z]:') {
            $Early = $Early.Substring(0, 1).ToLowerInvariant() + $Early.Substring(1)
        }
        $env:PSModulePath = $Early, $Late -join [IO.Path]::PathSeparator
        $Expected = if ($Distinct) { $FirstCopy } else { $SecondCopy }
        (Get-ModuleImportCandidate DPRoot -ErrorAction Stop).ModuleBase | Should -Be $Expected
    }

    It 'returns a file row from the first candidate for an exact DLL leaf' {
        $Base = Initialize-TestInstallation $First DPInventory
        $Other = Initialize-TestInstallation $Second DPInventory '2.0.0'
        foreach ($Folder in $Base, $Other) {
            Copy-Item -LiteralPath "$Alpha/Microsoft.Identity.Client.dll" -Destination "$Folder/Shared.dll"
        }
        Copy-Item -LiteralPath "$Base/Shared.dll" -Destination "$Base/Shared.dll.bak"
        $Rows = @(Get-DPModuleDll -ModuleName DPInventory, DPInventory -FileName shared.dll -ErrorAction Stop)
        $Rows.Count | Should -Be 1
        $Rows[0].PSTypeNames[0] | Should -BeExactly 'DLLPickle.ModuleDll'
        $Rows[0].ModuleName | Should -BeExactly DPInventory
        $Rows[0].ModuleVersion | Should -Be ([version]'1.0.0')
        $Rows[0].ModuleBase | Should -BeExactly $Base
        $Rows[0].FileName | Should -BeExactly 'Shared.dll'
        $Rows[0].RelativePath | Should -BeExactly 'Shared.dll'
        $Rows[0].FullName | Should -BeExactly (Join-Path $Base Shared.dll)
    }

    It 'keeps raw file product and managed identity metadata separate' {
        $Row = Get-DPModuleDll -ModuleName DPAlpha -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
        $Row.PSObject.Properties.Name | Should -Be @(
            'ModuleName', 'ModuleVersion', 'ModuleBase', 'FileName', 'RelativePath', 'FullName',
            'FileVersion', 'FileVersionRaw', 'ProductName', 'ProductVersion', 'AssemblyName', 'AssemblyVersion'
        )
        $Row.ModuleVersion | Should -BeOfType [version]
        $Row.FileVersion | Should -BeOfType [version]
        $Row.FileVersion | Should -Be ([version]'6.9.0.0')
        $Row.FileVersionRaw | Should -BeExactly '6.9.0.0'
        $Row.ProductVersion | Should -BeExactly '9.8.7.6'
        $Row.AssemblyName | Should -Match '^Fixture[0-9a-f]{32}$'
        $Row.AssemblyVersion | Should -BeOfType [version]
        $Row.AssemblyVersion | Should -Be ([version]'1.2.3.4')
    }

    It 'inspects the exact older piped installation once even alongside a resolved candidate' {
        $Old = Initialize-TestInstallation $First DPExact '1.0.0'
        $New = Initialize-TestInstallation $First DPExact '2.0.0'
        Initialize-TestLibrary $Old '6.10.0.0'
        Initialize-TestLibrary $New '6.9.0.0'
        $Selected = Get-Module -ListAvailable -Name DPExact | Where-Object Version -EQ ([version]'1.0.0')
        $Candidate = Get-ModuleImportCandidate DPExact
        $Rows = @($Selected, $Selected, $Candidate | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop)
        $Rows.ModuleBase | Should -BeExactly @($Old, $New)
    }

    It 'retains nonmanaged copies without fabricating a file or assembly version' {
        $Base = Initialize-TestInstallation $First DPNative
        Set-Content -LiteralPath "$Base/Native.dll" -Value 'no managed metadata'
        $Row = Get-DPModuleDll -ModuleName DPNative -FileName Native.dll -ErrorAction Stop
        $Row.FileName | Should -BeExactly Native.dll
        $Row.FileVersion | Should -BeNullOrEmpty
        $Row.FileVersionRaw | Should -BeNullOrEmpty
        $Row.AssemblyVersion | Should -BeNullOrEmpty
        $Row.AssemblyName | Should -BeNullOrEmpty
    }

    It 'orders all piped copies numerically with unknowns last and ordinal name and path ties' {
        $Base = Initialize-TestInstallation $First DPOrder
        Initialize-TestLibrary "$Base/z" '6.9.0.0'
        Initialize-TestLibrary "$Base/a" '6.9.0.0'
        Initialize-TestLibrary "$Base/new" '6.10.0.0'
        Set-Content -LiteralPath "$Base/Microsoft.Identity.Client.dll" -Value 'no metadata'
        $Modules = Get-Module -ListAvailable -Name DPOrder, DPAlpha
        $Rows = @($Modules | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop)
        $Rows.Count | Should -Be 5
        $Rows.ModuleName | Should -BeExactly @('DPOrder', 'DPAlpha', 'DPOrder', 'DPOrder', 'DPOrder')
        $Rows[0].FileVersion | Should -Be ([version]'6.10.0.0')
        $Rows[2].RelativePath | Should -BeExactly (Join-Path a Microsoft.Identity.Client.dll)
        $Rows[3].RelativePath | Should -BeExactly (Join-Path z Microsoft.Identity.Client.dll)
        $Rows[4].FileVersion | Should -BeNullOrEmpty
    }

    It 'rejects filename patterns and paths before discovery' {
        foreach ($Invalid in 'Shared', '*.dll', 'A?.dll', '[ab].dll', 'a/b.dll', 'a\b.dll', 'C:file.dll', ('a' + [char]0 + '.dll')) {
            { Get-DPModuleDll -ModuleName DPAlpha -FileName $Invalid -ErrorAction Stop } | Should -Throw '*FileName*'
        }
    }

    It 'distinguishes an absent file from failed candidates without broadening the search' {
        $null = Initialize-TestInstallation $First DPAbsentFile
        $Records = @(Get-DPModuleDll -ModuleName DPAbsentFile -FileName Nothing.dll -Verbose -ErrorAction Stop 4>&1)
        @($Records | Where-Object { $_ -isnot [System.Management.Automation.VerboseRecord] }).Count | Should -Be 0
        $Records.Message -join ' ' | Should -Match 'No .*Nothing.dll.*DPAbsentFile'

        Mock Get-DPInstallationEntry -ModuleName DLLPickle {
            if (@($LiteralPath).Count -ne 1 -or $LiteralPath -cne $Alpha) {
                throw 'Recursive search escaped the candidate'
            }
            Get-Item -LiteralPath "$Alpha/Microsoft.Identity.Client.dll"
        }
        $Rows = @(Get-DPModuleDll -ModuleName DPMissing, DPAbsent -FileName Nothing.dll -ErrorAction SilentlyContinue -ErrorVariable Missing)
        $Rows.Count | Should -Be 0
        $Missing.Count | Should -Be 2
        Should -Invoke Get-DPInstallationEntry -ModuleName DLLPickle -Exactly -Times 0
        $Names = $null, ' ', 'DPAlpha', 'DPMissing'
        $Valid = Get-DPModuleDll -ModuleName $Names -FileName Microsoft.Identity.Client.dll -ErrorAction SilentlyContinue -ErrorVariable Problems
        $Valid.ModuleBase | Should -BeExactly $Alpha
        $Problems.Count | Should -Be 3
        { Get-DPModuleDll -ModuleName DPMissing, DPAlpha -FileName Nothing.dll -ErrorAction Stop } | Should -Throw '*DPMissing*'
    }

    It 'rejects stale and linked installations before recursion while keeping a valid peer' {
        $Gone = Initialize-TestInstallation $First DPGone
        $Linked = Initialize-TestInstallation $First DPParent
        $Redirect = Initialize-TestInstallation $First DPRedirect
        $Selections = @(Get-Module -ListAvailable -Name DPGone, DPParent, DPRedirect)
        $Selections.Count | Should -Be 3
        Rename-Item -LiteralPath "$Gone/DPGone.psd1" -NewName old.psd1
        $LinkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        $Parent = Split-Path $Linked
        Move-Item -LiteralPath $Parent -Destination "$TestDrive/savedParent"
        $null = New-Item -Path $Parent -ItemType $LinkType -Target "$TestDrive/savedParent"
        Move-Item -LiteralPath $Redirect -Destination "$TestDrive/savedVersion"
        $null = New-Item -Path $Redirect -ItemType $LinkType -Target "$TestDrive/savedVersion"
        Mock Get-DPInstallationEntry -ModuleName DLLPickle {
            if ($LiteralPath -cne $Alpha) { throw 'Invalid recursion' }
            Get-Item -LiteralPath "$Alpha/Microsoft.Identity.Client.dll"
        }
        $Selections += Get-ModuleImportCandidate DPAlpha
        $Rows = @($Selections | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction SilentlyContinue -ErrorVariable Problems)
        $Rows.Count | Should -Be 1
        $Rows[0].ModuleBase | Should -BeExactly $Alpha
        $Problems.Count | Should -Be 3
        Should -Invoke Get-DPInstallationEntry -ModuleName DLLPickle -Exactly -Times 1
        { $Selections | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } | Should -Throw '*installation*'
    }

    It 'reports an inaccessible installation without claiming a successful empty search' {
        $Base = Initialize-TestInstallation $First DPDenied
        Mock Get-DPInstallationEntry -ModuleName DLLPickle -ParameterFilter { $LiteralPath -eq $Base } {
            throw [UnauthorizedAccessException]::new('Access denied')
        }
        $Records = @(Get-DPModuleDll -ModuleName DPDenied, DPAlpha -FileName Microsoft.Identity.Client.dll -Verbose -ErrorVariable Problems -ErrorAction SilentlyContinue 4>&1)
        $Rows = @($Records | Where-Object { $_ -isnot [System.Management.Automation.VerboseRecord] })
        $Rows.Count | Should -Be 1
        $Rows[0].ModuleName | Should -BeExactly DPAlpha
        $Problems[-1].ToString() | Should -Match 'DPDenied'
        $Records.Message -join ' ' | Should -Not -Match 'No .*found in .*DPDenied'
        { Get-DPModuleDll -ModuleName DPDenied -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } | Should -Throw '*DPDenied*'
    }

    It 'ignores caller link traversal defaults for file rows and MSAL summaries' {
        $Base = Initialize-TestInstallation $First DPNoLinks
        $Outside = Initialize-TestInstallation $Second DPOutside
        Initialize-TestLibrary $Outside '9.0.0.0'
        $LinkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        $null = New-Item "$Base/redirect" -ItemType $LinkType -Target $Outside
        if (!$IsWindows) {
            $null = New-Item "$Base/Microsoft.Identity.Client.dll" -ItemType SymbolicLink -Target "$Outside/Microsoft.Identity.Client.dll"
        }
        & (Get-Module DLLPickle) {
            $PSDefaultParameterValues = @{ 'Get-ChildItem:FollowSymlink' = $true }
            Get-DPModuleDll -ModuleName DPNoLinks -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
            Get-ModulesWithVersionSortedIdentityClient DPNoLinks -ErrorAction Stop
        } | Should -BeNullOrEmpty
    }

    It 'shows file rows and exact installation help without importing modules or loading inspected assemblies' {
        $Output = & (Get-Process -Id $PID).Path -NoProfile -NonInteractive -Command {
            param($Manifest, $Root)
            $ErrorActionPreference = 'Stop'
            function global:Invoke-RestMethod { throw 'Offline test' }
            Import-Module $Manifest -Force
            $env:PSModulePath = $Root
            $Row = Get-Module -ListAvailable -Name DPAlpha | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll
            $Help = Get-Help DLLPickle\Get-DPModuleDll -Parameter InputObject
            [pscustomobject]@{
                Source = (Get-Command Get-DPModuleDll).Module.ModuleBase
                Help = $Help.Description.Text -join ' '
                View = $Row | Out-String -Width 300
                Imported = [bool](Get-Module DPAlpha)
                Loaded = $Row.AssemblyName -in [AppDomain]::CurrentDomain.GetAssemblies().GetName().Name
            } | ConvertTo-Json -Compress
        } -Args $Manifest, $First
        $LASTEXITCODE | Should -Be 0
        $Report = $Output | ConvertFrom-Json
        $Report.Source | Should -BeExactly (Split-Path $Manifest)
        $Report.Imported | Should -BeFalse
        $Report.Loaded | Should -BeFalse
        $Report.Help | Should -Match 'exact installation'
        $Report.View | Should -Match 'ModuleName\s+ModuleVersion\s+FileVersion\s+RelativePath'
        $Report.View | Should -Not -Match 'FullName'
    }

    It 'rejects an unrelated directory overlaid on a file-backed object without searching it' {
        $Selected = Get-Module -ListAvailable -Name DPAlpha
        $Selected | Add-Member -MemberType NoteProperty -Name ModuleBase -Value $First -Force
        Mock Get-DPInstallationEntry -ModuleName DLLPickle { throw 'Unexpected search' }
        { $Selected | Get-DPModuleDll -FileName Anything.dll -ErrorAction Stop } | Should -Throw '*installation*'
        Should -Invoke Get-DPInstallationEntry -ModuleName DLLPickle -Exactly -Times 0
    }

    It 'reports a locked DLL while retaining its path and accessible peers' {
        $Base = Initialize-TestInstallation $First DPLocked
        Initialize-TestLibrary $Base '5.3.0.0'
        $Path = Join-Path $Base Microsoft.Identity.Client.dll
        $Lock = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $Rows = @(Get-DPModuleDll -ModuleName DPLocked, DPAlpha -FileName Microsoft.Identity.Client.dll -ErrorAction SilentlyContinue -ErrorVariable Problems)
            $Rows.Count | Should -Be 2
            $Rows.ModuleName | Should -Contain 'DPAlpha'
            $Locked = $Rows | Where-Object ModuleName -EQ DPLocked
            $Locked.FullName | Should -BeExactly $Path
            $Locked.AssemblyName | Should -BeNullOrEmpty
            $Problems[-1].ToString() | Should -Match 'DPLocked'
            { Get-DPModuleDll -ModuleName DPLocked -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } | Should -Throw '*DPLocked*'
        } finally {
            $Lock.Dispose()
        }
    }

    It 'uses the validated installation even when an extended property changes between reads' {
        $Selected = Get-Module -ListAvailable -Name DPAlpha
        $State = @{ Reads = 0; Base = $Alpha; Parent = $First }
        $Getter = {
            $State.Reads++
            if ($State.Reads -le 3) { return $State.Base }
            $State.Parent
        }.GetNewClosure()
        $Selected | Add-Member -MemberType ScriptProperty -Name ModuleBase -Value $Getter -Force
        Mock Get-DPInstallationEntry -ModuleName DLLPickle {
            if ($LiteralPath -cne $Alpha) { throw 'Unexpected search' }
            Get-Item -LiteralPath "$Alpha/Microsoft.Identity.Client.dll"
        }
        $Row = $Selected | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
        $Row.ModuleBase | Should -BeExactly $Alpha
    }

    It 'attributes a shared path to its closest selected installation in either order' {
        $Outer = Initialize-TestInstallation $First DPOuter
        $Nested = Initialize-TestInstallation $Outer DPInner
        Initialize-TestLibrary $Nested '7.0.0.0'
        $Parent = Get-Module -ListAvailable -Name DPOuter
        $Child = Get-Module -ListAvailable -Name "$Nested/DPInner.psd1"
        $Child.ModuleBase | Should -BeExactly $Nested
        $Forward = @($Parent, $Child | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop)
        $Reverse = @($Child, $Parent | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop)
        foreach ($Rows in $Forward, $Reverse) {
            $Rows.Count | Should -Be 1
            $Rows[0].ModuleName | Should -BeExactly DPInner
            $Rows[0].ModuleBase | Should -BeExactly $Nested
            $Rows[0].RelativePath | Should -BeExactly Microsoft.Identity.Client.dll
        }
    }

    It 'ignores inherited enumeration filters and depth when inspecting an exact filename' {
        $Base = Initialize-TestInstallation $First DPDefaults
        Initialize-TestLibrary "$Base/a/b" '7.2.0.0'
        $Rows = @(& (Get-Module DLLPickle) {
                $PSDefaultParameterValues = @{
                    'Get-ChildItem:Depth' = 0
                    'Get-ChildItem:Filter' = '*.txt'
                }
                Get-DPModuleDll -ModuleName DPDefaults -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
            })
        $Rows.Count | Should -Be 1
        $Rows[0].ModuleBase | Should -BeExactly $Base
    }

    It 'inspects a literal provider-like installation path while returning native paths' {
        $Folder = if ($IsWindows) { 'real folder' } else { 'real::folder' }
        $Base = [IO.Directory]::CreateDirectory("$TestDrive/$Folder/DPLiteral/1.0.0").FullName
        [IO.File]::WriteAllText("$Base/DPLiteral.psd1", "@{ ModuleVersion = '1.0.0' }")
        $File = [IO.Path]::Combine($Base, 'Shared.dll')
        [IO.File]::WriteAllText($File, 'non-managed')
        $Selected = Get-Module -Name "FileSystem::$Base/DPLiteral.psd1" -ListAvailable -ErrorAction Stop
        $Selected.ModuleBase | Should -BeExactly $Base
        $Row = $Selected | Get-DPModuleDll -FileName Shared.dll -ErrorAction Stop
        $Row.ModuleBase | Should -BeExactly $Base
        $Row.FullName | Should -BeExactly $File
    }

    It 'reports one read error for an overlapping locked path in either order' {
        $Outer = Initialize-TestInstallation $First DPOuterLock
        $Nested = Initialize-TestInstallation $Outer DPInnerLock
        Initialize-TestLibrary $Nested '7.0.0.0'
        $Parent = Get-Module -ListAvailable -Name DPOuterLock
        $Child = Get-Module -ListAvailable -Name "$Nested/DPInnerLock.psd1"
        $Path = Join-Path $Nested Microsoft.Identity.Client.dll
        $Lock = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $Forward = @($Parent, $Child | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Continue 2>&1)
            $Reverse = @($Child, $Parent | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Continue 2>&1)
            foreach ($Records in $Forward, $Reverse) {
                $Records.Count | Should -Be 2
                $Records[0].TargetObject | Should -BeExactly $Path
                $Records[1].ModuleBase | Should -BeExactly $Nested
            }
        } finally {
            $Lock.Dispose()
        }
    }

    It 'collapses case aliases of an installation while preserving separate directory entries' {
        $Upper = Join-Path $TestDrive InstallRoot
        $Lower = Join-Path $TestDrive installroot
        $Base = Initialize-TestInstallation $Upper DPAlias
        Initialize-TestLibrary $Base '8.0.0.0'
        $Distinct = ![IO.Directory]::Exists($Lower)
        if ($Distinct) {
            $SecondBase = Initialize-TestInstallation $Lower DPAlias
            Initialize-TestLibrary $SecondBase '8.0.0.0'
        }
        $One = Get-Module -ListAvailable -Name "$Upper/DPAlias/1.0.0/DPAlias.psd1"
        $Two = Get-Module -ListAvailable -Name "$Lower/DPAlias/1.0.0/DPAlias.psd1"
        $One.ModuleBase | Should -BeExactly $Base
        $Two.Name | Should -BeExactly DPAlias
        $Forward = @($One, $Two | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop)
        $Reverse = @($Two, $One | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop)
        $Forward.Count | Should -Be (1 + [int]$Distinct)
        $Forward.FullName | Should -BeExactly $Reverse.FullName
    }

    It 'retains accessible peers if a case comparison cannot list the parent' {
        $Parent = [IO.Directory]::CreateDirectory("$TestDrive/limited").FullName
        $FirstPath = Initialize-TestInstallation "$Parent/Upper" DPLimited
        $SecondPath = "$Parent/upper/DPLimited/1.0.0"
        Initialize-TestLibrary $FirstPath '2.0.0.0'
        $Distinct = ![IO.Directory]::Exists($SecondPath)
        if ($Distinct) {
            $null = Initialize-TestInstallation "$Parent/upper" DPLimited
            Initialize-TestLibrary $SecondPath '2.0.0.0'
        }
        $One = Get-Module -ListAvailable -Name "$FirstPath/DPLimited.psd1"
        $Two = Get-Module -ListAvailable -Name "$SecondPath/DPLimited.psd1"
        $AlphaModule = Get-ModuleImportCandidate DPAlpha
        $Pair = $One, $Two, $AlphaModule
        $Available = $Pair | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
        $Available.Count | Should -Be (2 + [int]$Distinct)
        $Available.ModuleName | Should -Contain DPAlpha
        $Available.ModuleName | Should -Contain DPLimited
        if ($IsWindows -or $One.ModuleBase -ceq $Two.ModuleBase) { return }
        $Mode = [IO.File]::GetUnixFileMode($Parent)
        try {
            [IO.File]::SetUnixFileMode($Parent, [IO.UnixFileMode]::UserExecute)
            $Denied = try {
                $null = [IO.Directory]::GetDirectories($Parent)
                $false
            } catch [UnauthorizedAccessException] {
                $true
            }
            if (!$Denied) {
                # A privileged process can still list this parent. Verify ordinary deduplication.
                $Readable = $Pair | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
                $Readable.FullName | Should -BeExactly $Available.FullName
                return
            }
            $Rows = @($Pair | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction SilentlyContinue -ErrorVariable Problems)
            $Rows.Count | Should -Be 3
            $Rows.ModuleName | Should -Contain DPAlpha
            $Rows.ModuleName | Should -Contain DPLimited
            $Problems[-1].ToString() | Should -Match 'compare'
            { $One, $Two | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } | Should -Throw '*compare*'

            # An unverified search root must never be used as an installation.
            $env:PSModulePath = $Two.ModuleBase
            $Records = @($One, $AlphaModule | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Continue 2>&1)
            $Records.Count | Should -Be 2
            $Records[0].CategoryInfo.Category | Should -Be 'ReadError'
            $Records[0].TargetObject | Should -BeExactly $One.ModuleBase
            $Records[1].ModuleName | Should -BeExactly DPAlpha
            { $One | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } | Should -Throw '*verify*'
        } finally {
            [IO.File]::SetUnixFileMode($Parent, $Mode)
        }
    }

    It 'reads regular DLLs without blocking on a matching Unix named pipe' {
        $Base = Initialize-TestInstallation $First DPPipe
        Initialize-TestLibrary "$Base/regular" '8.0.0.0'
        if (!$IsWindows) {
            $PipeFolder = [IO.Directory]::CreateDirectory("$Base/literal\folder")
            & mkfifo "$Base/Microsoft.Identity.Client.dll" "$($PipeFolder.FullName)/Microsoft.Identity.Client.dll"
            $LASTEXITCODE | Should -Be 0
        }

        # Keep the deadline outside the process that might block reading the pipe.
        $Start = [Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
        $Start.UseShellExecute = $false
        $Start.Environment['DP_TEST_MANIFEST'] = $Manifest
        $Start.Environment['DP_TEST_ROOT'] = $First
        $Start.ArgumentList.Add('-NoProfile')
        $Start.ArgumentList.Add('-NonInteractive')
        $Start.ArgumentList.Add('-Command')
        $Start.ArgumentList.Add(@'
$ErrorActionPreference = 'Stop'
function global:Invoke-RestMethod { throw 'Offline test' }
Import-Module $env:DP_TEST_MANIFEST -Force
$env:PSModulePath = $env:DP_TEST_ROOT
$PSNativeCommandUseErrorActionPreference = $true
$global:LASTEXITCODE = 37
$Rows = @(Get-DPModuleDll -ModuleName DPPipe, DPAlpha -FileName Microsoft.Identity.Client.dll)
if ($global:LASTEXITCODE -ne 37) { exit 4 }
if ($Rows.Count -ne 2 -or $Rows[0].FileVersion -ne [version]'8.0.0.0' -or $Rows[1].ModuleName -ne 'DPAlpha') { exit 2 }
$Summary = Get-ModulesWithVersionSortedIdentityClient DPPipe
if ($Summary.DLLVersion -ne [version]'8.0.0.0') { exit 3 }
'@)
        $Child = [Diagnostics.Process]::Start($Start)
        try {
            # Allow for a cold host and module import on a busy runner. A FIFO read never completes.
            $Child.WaitForExit(120000) | Should -BeTrue -Because 'a pipe must never be opened to read DLL metadata'
            $Child.ExitCode | Should -Be 0
        } finally {
            if (!$Child.HasExited) {
                $Child.Kill($true)
                $null = $Child.WaitForExit(5000)
            }
            $Child.Dispose()
            if (!$IsWindows) { $PipeFolder.Delete($true) }
        }
    }

    It 'distinguishes separate case trees before probing an unreadable lower directory' {
        $Upper = Join-Path $TestDrive Tree
        $Lower = Join-Path $TestDrive tree
        $Base = Initialize-TestInstallation "$Upper/Leaf" DPBranch
        Initialize-TestLibrary $Base '8.0.0.0'
        $Distinct = ![IO.Directory]::Exists($Lower)
        if ($Distinct) {
            $Other = Initialize-TestInstallation "$Lower/leaf" DPBranch
            Initialize-TestLibrary $Other '7.0.0.0'
        }
        $One = Get-Module -ListAvailable -Name "$Upper/Leaf/DPBranch/1.0.0/DPBranch.psd1"
        $Two = Get-Module -ListAvailable -Name "$Lower/leaf/DPBranch/1.0.0/DPBranch.psd1"
        try {
            if (!$IsWindows -and $Distinct) {
                $Mode = [IO.File]::GetUnixFileMode($Upper)
                [IO.File]::SetUnixFileMode($Upper, [IO.UnixFileMode]::UserExecute)
            }
            $Rows = @($One, $Two | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop)
            $Rows.Count | Should -Be (1 + [int]$Distinct)
        } finally {
            if (!$IsWindows -and $Distinct) { [IO.File]::SetUnixFileMode($Upper, $Mode) }
        }
    }

    It 'compares literal pattern characters in parent names without matching unrelated siblings' {
        $Literal = if ($IsWindows) { '[x]' } else { '*?' }
        $Fixture = [IO.Directory]::CreateTempSubdirectory("dp-pattern-")
        try {
            $Upper = "$($Fixture.FullName)/Top$Literal"
            $Lower = "$($Fixture.FullName)/top$Literal"
            $Base = Initialize-TestInstallation $Upper DPLiteralCase
            Initialize-TestLibrary $Base '8.0.0.0'
            $null = [IO.Directory]::CreateDirectory("$($Fixture.FullName)/Topxy")
            $Distinct = ![IO.Directory]::Exists($Lower)
            if ($Distinct) {
                $Other = Initialize-TestInstallation $Lower DPLiteralCase
                Initialize-TestLibrary $Other '7.0.0.0'
            }
            $Selected = foreach ($Root in $Upper, $Lower) {
                $ManifestPath = [WildcardPattern]::Escape("$Root/DPLiteralCase/1.0.0/DPLiteralCase.psd1")
                Get-Module -ListAvailable -Name "FileSystem::$ManifestPath" -ErrorAction Stop
            }
            $Selected.Count | Should -Be 2
            $Rows = @($Selected | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop)
            $Rows.Count | Should -Be (1 + [int]$Distinct)
        } finally {
            # Pester 5 cleanup expands the literal wildcard names and can delete a sibling twice.
            $Fixture.Delete($true)
        }
    }

    It 'leaves absent metadata null and preserves nonempty raw version text' {
        $Base = Initialize-TestInstallation $First DPText
        Initialize-TestLibrary $Base '1.0.0.0'
        Initialize-TestLibrary "$Base/other" '2.0.0.0'
        Mock Get-DPInstallationEntry -ModuleName DLLPickle {
            foreach ($File in (Get-Item -LiteralPath "$Base/Microsoft.Identity.Client.dll", "$Base/other/Microsoft.Identity.Client.dll")) {
                $Info = if ($File.Directory.Name -eq 'other') {
                    [pscustomobject]@{ FileVersion = ''; ProductVersion = 'preview'; ProductName = ' ' }
                } else {
                    [pscustomobject]@{ FileVersion = 'preview build'; ProductVersion = ''; ProductName = '' }
                }
                [pscustomobject]@{
                    Name        = $File.Name
                    FullName    = $File.FullName
                    LinkTarget  = $File.LinkTarget
                    UnixStat    = $File.UnixStat
                    VersionInfo = $Info
                }
            }
        }
        $Row, $Other = Get-DPModuleDll -ModuleName DPText -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
        $Row.FileVersionRaw | Should -BeExactly 'preview build'
        ($null -eq $Row.FileVersion) | Should -BeTrue
        ($null -eq $Row.ProductVersion) | Should -BeTrue
        ($null -eq $Row.ProductName) | Should -BeTrue
        $Row.AssemblyVersion | Should -Be ([version]'1.2.3.4')
        ($null -eq $Other.FileVersionRaw) | Should -BeTrue
        $Other.ProductName | Should -BeExactly ' '
        $Other.ProductVersion | Should -BeExactly 'preview'
    }

    It 'scans each literal installation without substituting a matching sibling' {
        $Fixture = [IO.Directory]::CreateTempSubdirectory('dp-siblings-')
        try {
            # On Unix each spelling matches the other as a pattern, in either listing order.
            $Roots = if ($IsWindows) { 'Root[x]', 'Rootx' } else { 'Root*', 'Root?' }
            # Select Root[x] before creating Rootx so Windows module discovery cannot
            # resolve its brackets as a pattern. Scan only after both installations exist.
            $Modules = foreach ($Root in $Roots) {
                $Base = [IO.Path]::Combine($Fixture.FullName, $Root, 'DPSibling', '1.0.0')
                $null = [IO.Directory]::CreateDirectory("$Base/lib")
                [IO.File]::WriteAllText("$Base/DPSibling.psd1", "@{ ModuleVersion = '1.0.0' }")
                [IO.File]::WriteAllText("$Base/lib/Peer.dll", $Root)
                $Path = [WildcardPattern]::Escape("$Base/DPSibling.psd1")
                $Selected = @(Get-Module -ListAvailable -Name "FileSystem::$Path" -ErrorAction Stop)
                $Selected.Count | Should -Be 1
                $Selected[0].ModuleBase | Should -BeExactly $Base
                $Selected[0]
            }
            foreach ($Module in $Modules) {
                $Base = $Module.ModuleBase
                $Rows = @($Module | Get-DPModuleDll -FileName Peer.dll -ErrorAction Stop)
                $Rows.Count | Should -Be 1
                $Rows[0].FullName | Should -BeExactly ([IO.Path]::Combine($Base, 'lib', 'Peer.dll'))
                $Rows[0].RelativePath | Should -BeExactly ([IO.Path]::Combine('lib', 'Peer.dll'))
            }
        } finally {
            $Fixture.Delete($true)
        }
    }

    It 'honors explicit error actions over conflicting candidate defaults' {
        & (Get-Module DLLPickle) {
            $PSDefaultParameterValues = @{ 'Get-ModuleImportCandidate:ErrorAction' = 'Ignore' }
            { Get-DPModuleDll -ModuleName DPMissing, DPAlpha -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
                Should -Throw '*DPMissing*'
            $PSDefaultParameterValues = @{ 'Get-ModuleImportCandidate:ErrorAction' = 'Stop' }
            $Records = @(Get-DPModuleDll -ModuleName DPMissing, DPAlpha -FileName Microsoft.Identity.Client.dll -ErrorAction Continue 2>&1)
            $Records.Count | Should -Be 2
            $Records[0].TargetObject | Should -BeExactly DPMissing
            $Records[1].ModuleName | Should -BeExactly DPAlpha
        }
    }

    It 'retains literal Unix backslashes alongside nested directories under a pattern root' {
        $Fixture = [IO.Directory]::CreateTempSubdirectory('dp-literal-')
        try {
            $Root = if ($IsWindows) { 'Root[x]' } else { 'Root*' }
            $Leaf = if ($IsWindows) { 'lib.extra' } else { 'lib\extra' }
            $Base = [IO.Path]::Combine($Fixture.FullName, $Root, 'DPLeaf', '1.0.0')
            $Literal = [IO.Directory]::CreateDirectory("$Base/$Leaf").FullName
            $Nested = [IO.Directory]::CreateDirectory("$Base/lib/extra").FullName
            [IO.File]::WriteAllText("$Base/DPLeaf.psd1", "@{ ModuleVersion = '1.0.0' }")
            [IO.File]::Copy("$Alpha/Microsoft.Identity.Client.dll", "$Literal/Peer.dll")
            [IO.File]::WriteAllText("$Nested/Peer.dll", 'other')
            $Path = [WildcardPattern]::Escape("$Base/DPLeaf.psd1")
            $Selected = Get-Module -ListAvailable -Name "FileSystem::$Path" -ErrorAction Stop
            $Selected.ModuleBase | Should -BeExactly $Base
            $Rows = @(& {
                    $PSNativeCommandUseErrorActionPreference = $true
                    $LASTEXITCODE = 37
                    $Selected | Get-DPModuleDll -FileName Peer.dll -ErrorAction Stop
                    $LASTEXITCODE | Should -Be 37
                })
            $Rows.Count | Should -Be 2
            $Rows[0].FullName | Should -BeExactly ([IO.Path]::Combine($Literal, 'Peer.dll'))
            $Rows[0].FileVersion | Should -Be ([version]'6.9.0.0')
            $Rows[1].FullName | Should -BeExactly ([IO.Path]::Combine($Nested, 'Peer.dll'))
        } finally {
            $Fixture.Delete($true)
        }
    }

    It 'keeps each selected directory spelling when enumerating case variants' {
        $Upper = [IO.Path]::Combine($TestDrive, 'CaseParent')
        $Lower = [IO.Path]::Combine($TestDrive, 'caseparent')
        $FirstBase = Initialize-TestInstallation $Upper DPCaseScan
        Initialize-TestLibrary $FirstBase '8.0.0.0'
        $Distinct = ![IO.Directory]::Exists($Lower)
        if ($Distinct) {
            $SecondBase = Initialize-TestInstallation $Lower DPCaseScan
            Initialize-TestLibrary $SecondBase '7.0.0.0'
        }
        foreach ($Parent in $Upper, $Lower) {
            $Base = [IO.Path]::Combine($Parent, 'DPCaseScan', '1.0.0')
            $Selected = Get-Module -ListAvailable -Name "$Base/DPCaseScan.psd1"
            $Selected.ModuleBase | Should -BeExactly $Base
            $Rows = @($Selected | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop)
            $Rows.Count | Should -Be 1
            $Rows[0].ModuleBase | Should -BeExactly $Base
            $Rows[0].FullName | Should -BeExactly ([IO.Path]::Combine($Base, 'Microsoft.Identity.Client.dll'))
            $Expected = if ($Distinct -and $Parent -ceq $Lower) { '7.0.0.0' } else { '8.0.0.0' }
            $Rows[0].FileVersion | Should -Be ([version]$Expected)
        }
    }

    It 'descends into readable nonlink reparse entries but never into a linked sibling' {
        $Base = Initialize-TestInstallation $First DPReparse
        $Local = [IO.Directory]::CreateDirectory("$Base/local[1]").FullName
        $File = [IO.Path]::Combine($Local, 'Peer.dll')
        [IO.File]::Copy("$Alpha/Microsoft.Identity.Client.dll", $File)
        $Outside = [IO.Directory]::CreateDirectory("$Second/outside").FullName
        [IO.File]::WriteAllText("$Outside/Peer.dll", 'unrelated')
        $LinkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        $Link = New-Item -Path "$Base/linked" -ItemType $LinkType -Target $Outside
        $Link.LinkTarget | Should -Not -BeNullOrEmpty

        # Simulate the flag on a real directory and file at the point of enumeration.
        # The sibling is a real redirect. Refuse to enumerate it even if asked.
        Mock Get-DPInstallationEntry -ModuleName DLLPickle {
            if ($LiteralPath -cne $Base -and $LiteralPath -cne $Local) { throw 'Unexpected descent' }
            foreach ($Entry in [IO.DirectoryInfo]::new($LiteralPath).EnumerateFileSystemInfos()) {
                if ($Entry.FullName -ceq $Local -or $Entry.FullName -ceq $File) {
                    $Flags = $Entry.Attributes -bor [IO.FileAttributes]::ReparsePoint
                    $Entry | Add-Member -NotePropertyName Attributes -NotePropertyValue $Flags -Force
                    if (!$Entry.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint) -or $Entry.LinkTarget) {
                        throw 'Expected a nonlink reparse entry'
                    }
                }
                $Entry
            }
        }
        $Loop = New-Item -Path "$Local/loop" -ItemType $LinkType -Target $Base
        try {
            $Rows = @(Get-DPModuleDll -ModuleName DPReparse -FileName Peer.dll -ErrorAction Stop)
            Should -Invoke Get-DPInstallationEntry -ModuleName DLLPickle -ParameterFilter { $LiteralPath -ceq $Local } -Exactly -Times 1
            Should -Invoke Get-DPInstallationEntry -ModuleName DLLPickle -ParameterFilter { $LiteralPath -ceq $Link.FullName } -Exactly -Times 0
            $Rows.Count | Should -Be 1
            $Rows[0].FullName | Should -BeExactly $File
            $Rows[0].FileVersion | Should -Be ([version]'6.9.0.0')
            Should -Invoke Get-DPInstallationEntry -ModuleName DLLPickle -ParameterFilter { $LiteralPath -ceq $Loop.FullName } -Exactly -Times 0

            Mock Get-DPInstallationEntry -ModuleName DLLPickle -ParameterFilter { $LiteralPath -ceq $Local } {
                throw [UnauthorizedAccessException]::new('Nested access denied')
            }
            $Records = @(Get-DPModuleDll -ModuleName DPReparse -FileName Peer.dll -ErrorAction Continue 2>&1)
            $Records.Count | Should -Be 1
            $Records[0].TargetObject | Should -BeExactly $Base
            $Records[0].ToString() | Should -Match 'Nested access denied'
            { Get-DPModuleDll -ModuleName DPReparse -FileName Peer.dll -ErrorAction Stop } | Should -Throw '*Nested access denied*'
        } finally {
            $Loop.Delete()
        }
    }

    It 'prefers the highest supplied version for the same installation in either order' {
        $Base = [IO.Directory]::CreateDirectory("$First/DPVersionTie").FullName
        # Some hosts return the manifest twice with -All. Select the script
        # before adding its manifest so the records describe distinct files.
        $ScriptPath = [IO.Path]::Combine($Base, 'DPVersionTie.psm1')
        $ManifestPath = [IO.Path]::Combine($Base, 'DPVersionTie.psd1')
        Set-Content -LiteralPath $ScriptPath -Value "throw 'Must not import DPVersionTie'"
        $ScriptInfo = Get-Module -ListAvailable -Name $ScriptPath
        Set-Content -LiteralPath $ManifestPath -Value "@{ ModuleVersion = '3.4.5'; RootModule = 'DPVersionTie.psm1'; FunctionsToExport = @() }"
        $ManifestInfo = Get-Module -ListAvailable -Name $ManifestPath
        Initialize-TestLibrary "$Base/a" '2.0.0.0'
        Initialize-TestLibrary "$Base/z" '9.0.0.0'
        $ScriptInfo | Should -BeOfType [System.Management.Automation.PSModuleInfo]
        $ManifestInfo | Should -BeOfType [System.Management.Automation.PSModuleInfo]
        $ScriptInfo.Path | Should -BeExactly $ScriptPath
        $ManifestInfo.Path | Should -BeExactly $ManifestPath
        $ManifestInfo.ModuleBase | Should -BeExactly $Base
        $ScriptInfo.ModuleBase | Should -BeExactly $Base
        $ManifestInfo.Version | Should -Be ([version]'3.4.5')
        $ScriptInfo.Version | Should -Be ([version]'0.0')

        $Name = 'Microsoft.Identity.Client.dll'
        $Alone = @($ScriptInfo | Get-DPModuleDll -FileName $Name -ErrorAction Stop)
        $Alone.ModuleVersion | Should -Be @([version]'0.0', [version]'0.0')
        $Forward = @($ManifestInfo, $ScriptInfo | Get-DPModuleDll -FileName $Name -ErrorAction Stop)
        $Reverse = @($ScriptInfo, $ManifestInfo | Get-DPModuleDll -FileName $Name -ErrorAction Stop)
        foreach ($Rows in $Forward, $Reverse) {
            $Rows.Count | Should -Be 2
            $Rows.FullName | Should -BeExactly @([IO.Path]::Combine($Base, 'z', $Name), [IO.Path]::Combine($Base, 'a', $Name))
            $Rows.FileVersion | Should -Be @([version]'9.0.0.0', [version]'2.0.0.0')
            $Rows.ModuleVersion | Should -Be @([version]'3.4.5', [version]'3.4.5')
        }
        Get-Module DPVersionTie | Should -BeNullOrEmpty
    }

    It 'keeps explicit error actions for candidate and installation errors under Write-Error defaults' {
        $Base = Initialize-TestInstallation $First DPStaleDefault
        $Stale = Get-Module -ListAvailable -Name DPStaleDefault
        $Peer = Get-Module -ListAvailable -Name DPAlpha
        Rename-Item -LiteralPath "$Base/DPStaleDefault.psd1" -NewName old.psd1

        & (Get-Module DLLPickle) {
            param($Stale, $Peer)

            $PSDefaultParameterValues = @{ 'Write-Error:ErrorAction' = 'Ignore' }
            { Get-DPModuleDll -ModuleName DPMissingDefault, DPAlpha -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
                Should -Throw '*DPMissingDefault*'
            { Get-DPModuleDll -ModuleName 'DP*', DPAlpha -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
                Should -Throw '*literal module name*'
            { $Stale, $Peer | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
                Should -Throw '*DPStaleDefault*'
            $PSDefaultParameterValues['Write-Error:ErrorAction'] | Should -Be 'Ignore'

            $PSDefaultParameterValues['Write-Error:ErrorAction'] = 'Stop'
            $Names = @(Get-DPModuleDll -ModuleName DPMissingDefault, 'DP*', DPAlpha -FileName Microsoft.Identity.Client.dll -ErrorAction Continue 2>&1)
            $Names.Count | Should -Be 3
            $Names[0].TargetObject | Should -BeExactly DPMissingDefault
            $Names[1].TargetObject | Should -BeExactly 'DP*'
            $Names[2].ModuleName | Should -BeExactly DPAlpha
            $Files = @($Stale, $Peer | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Continue 2>&1)
            $Files.Count | Should -Be 2
            $Files[0].TargetObject.Name | Should -BeExactly DPStaleDefault
            $Files[1].ModuleName | Should -BeExactly DPAlpha
            $PSDefaultParameterValues['Write-Error:ErrorAction'] | Should -Be 'Stop'
        } $Stale $Peer
    }

    It 'rechecks a buffered named candidate before inspecting it' {
        $Base = Initialize-TestInstallation $First DPBuffered
        Initialize-TestLibrary $Base '7.0.0.0'
        $Path = [IO.Path]::Combine($Base, 'DPBuffered.psd1')
        # Both candidates have been selected when enumeration of the first starts.
        Mock Get-DPInstallationEntry -ModuleName DLLPickle -ParameterFilter { $LiteralPath -ceq $Alpha } {
            [IO.File]::Move($Path, "$Path.saved")
            [IO.DirectoryInfo]::new($LiteralPath).EnumerateFileSystemInfos()
        }
        $Records = @(Get-DPModuleDll -ModuleName DPAlpha, DPBuffered -FileName Microsoft.Identity.Client.dll -ErrorAction Continue 2>&1)
        $Records.Count | Should -Be 2
        @($Records | Where-Object ModuleName -EQ DPBuffered).Count | Should -Be 0
        $Records[0].TargetObject.Name | Should -BeExactly DPBuffered
        $Records[0].ToString() | Should -Match 'No usable installation'
        $Records[1].ModuleName | Should -BeExactly DPAlpha
        [IO.File]::Move("$Path.saved", $Path)
        { Get-DPModuleDll -ModuleName DPAlpha, DPBuffered -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
            Should -Throw '*DPBuffered*'
        Should -Invoke Get-DPInstallationEntry -ModuleName DLLPickle -ParameterFilter { $LiteralPath -ceq $Base } -Exactly -Times 0
    }

    It 'reports a queued directory replaced by a link before descent' {
        $Base = Initialize-TestInstallation $First DPQueued
        $Queued = [IO.Directory]::CreateDirectory("$Base/queued").FullName
        $Trigger = [IO.Directory]::CreateDirectory("$Base/trigger").FullName
        $Outside = [IO.Directory]::CreateDirectory("$Second/unselected").FullName
        Initialize-TestLibrary $Outside '9.0.0.0'
        $LinkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }

        # The stack pops trigger first. Replace its queued sibling deterministically.
        Mock Get-DPInstallationEntry -ModuleName DLLPickle -ParameterFilter { $LiteralPath -ceq $Base } {
            [IO.DirectoryInfo]::new($Queued)
            [IO.DirectoryInfo]::new($Trigger)
        }
        Mock Get-DPInstallationEntry -ModuleName DLLPickle -ParameterFilter { $LiteralPath -ceq $Trigger } {
            [IO.Directory]::Move($Queued, "$Queued.saved")
            $null = New-Item -Path $Queued -ItemType $LinkType -Target $Outside -ErrorAction Stop
        }
        $Records = @(Get-DPModuleDll -ModuleName DPQueued, DPAlpha -FileName Microsoft.Identity.Client.dll -ErrorAction Continue 2>&1)
        @($Records | Where-Object ModuleName -EQ DPQueued).Count | Should -Be 0
        $Records.Count | Should -Be 2
        $Records[0].TargetObject | Should -BeExactly $Base
        $Records[0].ToString() | Should -Match 'Directory changed'
        $Records[1].ModuleName | Should -BeExactly DPAlpha

        $Link = [IO.DirectoryInfo]::new($Queued)
        $Link.LinkTarget | Should -Not -BeNullOrEmpty
        $Link.Delete()
        [IO.Directory]::Move("$Queued.saved", $Queued)
        { Get-DPModuleDll -ModuleName DPQueued, DPAlpha -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
            Should -Throw '*Directory changed*'
        Should -Invoke Get-DPInstallationEntry -ModuleName DLLPickle -ParameterFilter { $LiteralPath -ceq $Queued } -Exactly -Times 0
    }

    It 'recognizes a version shaped module name under a linked configured root' {
        $Source = Initialize-TestInstallation "$TestDrive/numeric" '1.2' '1.2'
        Copy-Item -LiteralPath "$Alpha/Microsoft.Identity.Client.dll" -Destination $Source
        $LinkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        foreach ($Leaf in 'modules', '1.2') {
            $Root = New-Item -Path "$TestDrive/$Leaf" -ItemType $LinkType -Target (Split-Path $Source)
            $env:PSModulePath = $Root.FullName
            $Base = Join-Path $Root.FullName '1.2'
            $Candidate = Get-ModuleImportCandidate -Name '1.2' -ErrorAction Stop
            $Candidate.ModuleBase | Should -BeExactly $Base
            $Selected = Get-Module -ListAvailable -Name "$Base/1.2.psd1"
            $Selected.ModuleBase | Should -BeExactly $Base
            $Rows = @(
                Get-DPModuleDll -ModuleName '1.2' -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
                $Selected | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
            )
            $Rows.Count | Should -Be 2
            foreach ($Row in $Rows) {
                $Row.FullName | Should -BeExactly (Join-Path $Base Microsoft.Identity.Client.dll)
                $Row.ModuleName | Should -BeExactly '1.2'
                $Row.ModuleVersion | Should -Be ([version]'1.2')
            }
            if ($IsWindows -and $Root.FullName[1] -eq ':') {
                $Drive = $Root.FullName.Substring(0, 1)
                $OtherCase = if ($Drive -ceq $Drive.ToUpperInvariant()) { $Drive.ToLowerInvariant() } else { $Drive.ToUpperInvariant() }
                $env:PSModulePath = $OtherCase + $Root.FullName.Substring(1)
                $Exact = $Selected | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
                $Exact.FullName | Should -BeExactly (Join-Path $Base Microsoft.Identity.Client.dll)
            }
        }

        # The same path is now a linked module folder containing version 1.2.
        $env:PSModulePath = $TestDrive
        { $Selected | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
            Should -Throw '*No usable installation*'
    }

    It 'rejects a loose script at a shared search root without scanning its siblings' {
        $Shared = [IO.Directory]::CreateDirectory("$TestDrive/Shared").FullName
        $Sibling = Initialize-TestInstallation $Shared DPSibling
        Copy-Item -LiteralPath "$Alpha/Microsoft.Identity.Client.dll" -Destination $Sibling
        Set-Content -LiteralPath "$Shared/DPLoose.psm1" -Value "throw 'Must not import'"
        $Loose = Get-Module -ListAvailable -Name "$Shared/DPLoose.psm1"
        $Loose.ModuleBase | Should -BeExactly $Shared
        $Peer = Get-Module -ListAvailable -Name "$Sibling/DPSibling.psd1"
        $env:PSModulePath = $First, (Join-Path $Shared '.') -join [IO.Path]::PathSeparator
        $Unexpected = @($Loose | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction SilentlyContinue)
        $Unexpected.FullName | Should -BeNullOrEmpty
        $Records = @($Loose, $Peer | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Continue 2>&1)
        $Records.Count | Should -Be 2
        $Records[0].TargetObject | Should -Be $Loose
        $Records[1].ModuleName | Should -BeExactly DPSibling
        { $Loose | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
            Should -Throw '*No usable installation*'

        $OtherCase = Join-Path $TestDrive shared
        $env:PSModulePath = $OtherCase
        if ([IO.Directory]::Exists($OtherCase)) {
            { $Loose | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
                Should -Throw '*No usable installation*'
        } else {
            $null = [IO.Directory]::CreateDirectory($OtherCase)
            $Row = $Loose | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
            $Row.ModuleBase | Should -BeExactly $Shared
        }

        # A directly selected script outside the search roots can own its own folder.
        $Individual = [IO.Directory]::CreateDirectory("$TestDrive/Individual").FullName
        Copy-Item -LiteralPath "$Shared/DPLoose.psm1", "$Alpha/Microsoft.Identity.Client.dll" -Destination $Individual
        $Single = Get-Module -ListAvailable -Name "$Individual/DPLoose.psm1"
        $Row = $Single | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
        $Row.ModuleBase | Should -BeExactly $Individual
    }

    It 'allows a case alias of a linked search root but rejects a separate root' {
        $Source = Initialize-TestInstallation "$TestDrive/aliasTarget" '1.2' '1.2'
        Copy-Item -LiteralPath "$Alpha/Microsoft.Identity.Client.dll" -Destination $Source
        $LinkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        $Link = New-Item -Path "$TestDrive/LinkedSearch" -ItemType $LinkType -Target (Split-Path $Source)
        $Base = Join-Path $Link.FullName '1.2'
        $Selected = Get-Module -ListAvailable -Name "$Base/1.2.psd1"
        $Selected.ModuleBase | Should -BeExactly $Base
        $env:PSModulePath = Join-Path $TestDrive linkedsearch
        if ([IO.Directory]::Exists($env:PSModulePath)) {
            $Row = $Selected | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop
            $Row.FullName | Should -BeExactly (Join-Path $Base Microsoft.Identity.Client.dll)
        } else {
            { $Selected | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
                Should -Throw '*No usable installation*'
            $null = [IO.Directory]::CreateDirectory($env:PSModulePath)
            { $Selected | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
                Should -Throw '*No usable installation*'
        }
    }

    It 'rejects the physical base of a configured directory link while retaining a selected peer' {
        $Shared = [IO.Directory]::CreateDirectory("$TestDrive/Physical").FullName
        $Sibling = Initialize-TestInstallation $Shared DPNeighbor
        Copy-Item -LiteralPath "$Alpha/Microsoft.Identity.Client.dll" -Destination $Sibling
        Set-Content -LiteralPath "$Shared/DPRootScript.psm1" -Value "throw 'Must not import'"
        $Loose = Get-Module -ListAvailable -Name "$Shared/DPRootScript.psm1"
        $Loose.ModuleBase | Should -BeExactly $Shared
        $Peer = Get-Module -ListAvailable -Name "$Sibling/DPNeighbor.psd1"
        $LinkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        $Link = New-Item -Path "$TestDrive/Configured" -ItemType $LinkType -Target $Shared
        $env:PSModulePath = $Link.FullName

        $Records = @($Loose, $Peer | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Continue 2>&1)
        $Records.Count | Should -Be 2
        $Records[0].TargetObject | Should -Be $Loose
        $Records[1].ModuleName | Should -BeExactly DPNeighbor
        $Records[1].FullName | Should -BeExactly (Join-Path $Sibling Microsoft.Identity.Client.dll)
        { $Loose | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
            Should -Throw '*No usable installation*'

        if (!$IsWindows) {
            $env:PSModulePath = '//' + $Link.FullName
            { $Loose | Get-DPModuleDll -FileName Microsoft.Identity.Client.dll -ErrorAction Stop } |
                Should -Throw '*No usable installation*'
        }
    }
}
