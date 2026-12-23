BeforeAll {
    $Manifest = (Resolve-Path "$PSScriptRoot/../../src/DLLPickle/DLLPickle.psd1").Path
    $Child = {
        param($Manifest, $Root, $Guard)
        $ErrorActionPreference = 'Stop'
        $env:PSModulePath = Join-Path $PSHOME Modules
        function Get-UnexpectedHttpResponse {
            $script:HttpAttempted = $true
            throw 'Unexpected HTTP request'
        }
        Set-Alias Invoke-RestMethod Get-UnexpectedHttpResponse
        . $Guard
        Enable-BlockedUpdateProxy
        Set-Alias New-DPUpdateHttpHandler Get-UnexpectedHttpResponse
        Set-Alias Invoke-WebRequest Get-UnexpectedHttpResponse
        if (Get-Module DLLPickle -ListAvailable) { throw 'Installed DLLPickle visible' }
        Import-Module -Name $Manifest -ErrorAction Stop

        $Dynamic = [Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly(
            [Reflection.AssemblyName]::new('DPTransient, Version=3.2.1.0'), 'Run'
        )
        function Get-FixturePath {
            param($Version)
            $Path = Join-Path $Root "$Version.dll"
            $Source = '[assembly: System.Reflection.AssemblyVersion("' + $Version + '")] public class Marker {}'
            $Tree = [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText($Source)
            $Core = [Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile([object].Assembly.Location)
            $Options = [Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions]::new('DynamicallyLinkedLibrary')
            $Compilation = [Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create(
                'DPShared', [Microsoft.CodeAnalysis.SyntaxTree[]]@($Tree), [Microsoft.CodeAnalysis.MetadataReference[]]@($Core), $Options
            )
            $File = [IO.File]::Create($Path)
            try {
                $Result = $Compilation.Emit($File)
                if (!$Result.Success) { throw ($Result.Diagnostics -join [Environment]::NewLine) }
            } finally {
                $File.Dispose()
            }
            $Path
        }

        $Newer = Get-FixturePath '1.10.0.0'
        $Older = Get-FixturePath '1.2.0.0'
        $Copy = Join-Path $Root 'copy.dll'
        [IO.File]::Copy($Newer, $Copy)
        $Instances = @(
            [Runtime.Loader.AssemblyLoadContext]::Default.LoadFromAssemblyPath($Newer)
            [Runtime.Loader.AssemblyLoadContext]::new('Default').LoadFromAssemblyPath($Newer)
            [Runtime.Loader.AssemblyLoadContext]::new('Named').LoadFromAssemblyPath($Copy)
            [Runtime.Loader.AssemblyLoadContext]::new('Named').LoadFromAssemblyPath($Newer)
            foreach ($Index in 1..2) {
                $Stream = [IO.File]::OpenRead($Newer)
                try {
                    [Runtime.Loader.AssemblyLoadContext]::new($null).LoadFromStream($Stream)
                } finally {
                    $Stream.Dispose()
                }
            }
            [Runtime.Loader.AssemblyLoadContext]::new('Older').LoadFromAssemblyPath($Older)
        )
        $All = @(Get-DPLoadedAssembly)
        $Transient = @($All | Where-Object AssemblyName -CEQ DPTransient)
        $Rejected = $false
        $Emitted = 0
        try {
            Get-DPLoadedAssembly -Name '*', '[abc' | ForEach-Object { $Emitted++ }
        } catch {
            $Rejected = $true
        }
        [PSCustomObject]@{
            Inherited = & (Get-Module DLLPickle) {
                $PSDefaultParameterValues = @{ 'Sort-Object:Unique' = $true }
                $Rows = @(Get-DPLoadedAssembly -Name DPShared)
                [PSCustomObject]@{
                    Rows = $Rows
                    Unique = $PSDefaultParameterValues['Sort-Object:Unique']
                }
            }
            View = Get-DPLoadedAssembly -Name DPShared | Out-String -Width 240
            Synopsis = (Get-Help Get-DPLoadedAssembly -Full).Synopsis
            Rejected = $Rejected
            Emitted = $Emitted
            PowerShell = $PSVersionTable.PSVersion.ToString()
            Architecture = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()
            Literal = @(Get-DPLoadedAssembly -Name dptransient)
            Overlap = @(Get-DPLoadedAssembly -Name 'dpSh?red', 'DPS*', 'DPTransient')
            Missing = @(Get-DPLoadedAssembly -Name 'DPNotLoaded*')
            Shared = @($All | Where-Object AssemblyName -CEQ DPShared)
            Transient = $Transient
            TypeName = $Transient[0].PSObject.TypeNames[0]
            Typed = $Transient[0].AssemblyVersion -is [version] -and $Transient[0].IsDynamic -is [bool] -and $Transient[0].IsDefault -is [bool]
        } | Export-Clixml -LiteralPath "$Root/result.xml" -Depth 5
        if ($script:HttpAttempted) { throw 'Update check attempted HTTP' }
        [GC]::KeepAlive($Dynamic)
        [GC]::KeepAlive($Instances)
    }

    $ScriptPath = Join-Path $TestDrive 'inventory.ps1'
    Set-Content -LiteralPath $ScriptPath -Value $Child.ToString()
    $Start = [Diagnostics.ProcessStartInfo]::new([Environment]::ProcessPath)
    $Start.UseShellExecute = $false
    foreach ($Argument in '-NoProfile', '-NonInteractive', '-File', $ScriptPath, $Manifest, $TestDrive, "$PSScriptRoot/../UpdateGuard.ps1") {
        $Start.ArgumentList.Add($Argument)
    }
    foreach ($Key in 'HOME', 'USERPROFILE', 'XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_CACHE_HOME') {
        $Start.Environment[$Key] = $TestDrive
    }
    $Start.Environment['PSModulePath'] = Join-Path $PSHOME Modules
    $Process = [Diagnostics.Process]::Start($Start)
    try {
        $Process.WaitForExit()
        $Process.ExitCode | Should -Be 0
    } finally {
        $Process.Dispose()
    }
    $Evidence = Import-Clixml -LiteralPath "$TestDrive/result.xml"
    $Evidence.PowerShell | Should -BeExactly $PSVersionTable.PSVersion.ToString()
    $Evidence.Architecture | Should -BeExactly ([Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString())
}

Describe 'Get-DPLoadedAssembly' {
    It 'returns a typed dynamic assembly without a file location in the unfiltered snapshot' {
        $Evidence.Transient | Should -HaveCount 1
        $Evidence.TypeName | Should -BeExactly 'DLLPickle.LoadedAssembly'
        $Evidence.Typed | Should -BeTrue
        $Evidence.Transient[0].AssemblyVersion | Should -Be ([version]'3.2.1.0')
        $Evidence.Transient[0].IsDynamic | Should -BeTrue
        $Evidence.Transient[0].Location | Should -BeNullOrEmpty
    }

    It 'orders every instance by numeric version, context and location while preserving identical rows' {
        $Rows = $Evidence.Shared
        $Rows | Should -HaveCount 7
        $Rows[0].AssemblyVersion | Should -Be ([version]'1.2.0.0')
        $Rows[0].LoadContext | Should -BeExactly 'Older'
        $Rows[1..6].AssemblyVersion | ForEach-Object { $_ | Should -Be ([version]'1.10.0.0') }
        foreach ($Row in $Rows[1..2]) {
            $Row.LoadContext | Should -BeNullOrEmpty
            $Row.Location | Should -BeNullOrEmpty
            $Row.IsDefault | Should -BeFalse
            $Row.IsDynamic | Should -BeFalse
        }
        $Rows[3..4].LoadContext | Should -Be @('Default', 'Default')
        @($Rows[3..4] | Where-Object IsDefault) | Should -HaveCount 1
        $Rows[5..6].LoadContext | Should -Be @('Named', 'Named')
        $Rows[5].Location | Should -Match '[/\\]1\.10\.0\.0\.dll$'
        $Rows[6].Location | Should -Match '[/\\]copy\.dll$'
    }

    It 'matches simple names once per instance across overlapping case-insensitive patterns' {
        $Evidence.Literal | Should -HaveCount 1
        $Evidence.Literal[0].AssemblyName | Should -BeExactly 'DPTransient'
        $Evidence.Missing | Should -HaveCount 0
        $Rows = $Evidence.Overlap
        $Rows | Should -HaveCount 8
        $Rows[7].AssemblyName | Should -BeExactly 'DPTransient'
        foreach ($Index in 0..6) {
            foreach ($Property in 'AssemblyName', 'AssemblyVersion', 'LoadContext', 'Location', 'IsDefault', 'IsDynamic') {
                $Rows[$Index].$Property | Should -BeExactly $Evidence.Shared[$Index].$Property
            }
        }
    }

    It 'rejects malformed wildcards before emitting any rows even after a catch-all' {
        $Evidence.Rejected | Should -BeTrue
        $Evidence.Emitted | Should -Be 0
    }

    It 'explains the snapshot and distinguishes private and unnamed contexts in the four-column view' {
        $Evidence.View | Should -Match '(?m)^\s*AssemblyName\s+AssemblyVersion\s+LoadContext\s+Location\s*$'
        $Evidence.View | Should -Match 'DPShared\s+1\.10\.0\.0\s+Private: Default\s+'
        $Evidence.View | Should -Match 'DPShared\s+1\.10\.0\.0\s+Default\s+'
        $Evidence.View | Should -Match 'DPShared\s+1\.10\.0\.0\s+<unnamed>'
        $Evidence.Synopsis | Should -Match 'current PowerShell process'
    }

    It 'retains both unnamed instances without changing inherited Sort-Object defaults' {
        $Evidence.Inherited.Rows | Should -HaveCount 7
        @($Evidence.Inherited.Rows | Where-Object { !$_.LoadContext -and !$_.Location }) | Should -HaveCount 2
        $Evidence.Inherited.Unique | Should -BeTrue
    }
}
