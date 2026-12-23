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
}
