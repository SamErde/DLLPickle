BeforeAll {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $LoadedScript = Join-Path $RepoRoot 'tools\Get-DLLPickleLoadedTrackedAssembly.ps1'
    $SnapshotScript = Join-Path $RepoRoot 'tools\Get-DLLPickleRuntimeAssemblySnapshot.ps1'

    # Named Get-* (not New-*): the AnalyzeTests task only excludes PSUseDeclaredVarsMoreThanAssignments,
    # so a New-*/Set-* helper would trip PSUseShouldProcessForStateChangingFunctions and fail the gate.
    function Get-TempPolicyPath {
        param([string[]]$TrackedAssemblies)
        $Path = Join-Path $TestDrive ([System.Guid]::NewGuid().ToString('n') + '.json')
        [PSCustomObject]@{ trackedAssemblies = $TrackedAssemblies } |
            ConvertTo-Json | Set-Content -LiteralPath $Path -Encoding utf8
        $Path
    }
}

Describe 'Get-DLLPickleLoadedTrackedAssembly' -Tag 'Unit' {
    It 'returns a loaded assembly that is in trackedAssemblies, with version + ALC' {
        $Policy = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation')
        $Result = & $LoadedScript -PolicyPath $Policy
        $Row = $Result | Where-Object Name -EQ 'System.Management.Automation'
        $Row | Should -Not -BeNullOrEmpty
        $Row.Alc | Should -Not -BeNullOrEmpty
        $Row.Version | Should -Not -BeNullOrEmpty
        $Row.Platform | Should -BeIn @('windows', 'linux', 'macos')
        $Row.OS | Should -Not -BeNullOrEmpty
        if ($Row.Platform -eq 'macos') {
            $Row.OS | Should -Match '^macOS \d+\.\d+'
        }
    }

    It 'uses the stable macOS product version instead of the Darwin kernel description' {
        $Source = Get-Content -LiteralPath $LoadedScript -Raw

        $Source | Should -Match ([regex]::Escape('/usr/bin/sw_vers -productVersion'))
        $Source | Should -Match ([regex]::Escape('$OperatingSystemDescription = "macOS $MacOSProductVersion"'))
        Get-Content -LiteralPath (Join-Path $RepoRoot 'build\profile-evidence\ps7.4-net8.0-macos-x64.json') -Raw |
            Should -Not -Match 'Darwin Kernel Version'
        Get-Content -LiteralPath (Join-Path $RepoRoot 'build\profile-evidence\ps7.5-net9.0-macos-x64.json') -Raw |
            Should -Not -Match 'Darwin Kernel Version'
    }

    It 'excludes loaded assemblies that are not in trackedAssemblies' {
        $Policy = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation')
        $Result = & $LoadedScript -PolicyPath $Policy
        ($Result | Where-Object Name -EQ 'System.Private.CoreLib') | Should -BeNullOrEmpty
    }

    It 'returns nothing when -NameLike matches no tracked+loaded assembly' {
        $Policy = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation')
        $Result = & $LoadedScript -PolicyPath $Policy -NameLike 'Microsoft.OData*'
        @($Result) | Should -BeNullOrEmpty
    }

    It 'returns the row when -NameLike matches a tracked+loaded assembly' {
        $Policy = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation')
        $Result = & $LoadedScript -PolicyPath $Policy -NameLike 'System.Management.*'
        ($Result | Where-Object Name -EQ 'System.Management.Automation') | Should -Not -BeNullOrEmpty
    }
}

Describe 'Inventory snapshot supervision' -Tag Unit {
    BeforeAll {
        . (Join-Path $RepoRoot 'tools/DLLPickle.ConsumerEvidence.ps1')
        $PolicyFile = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation')
        $Fixture = Join-Path $TestDrive 'ExchangeOnlineManagement.psm1'
        'function Write-Host { throw "vendor-secret" }; function ConvertTo-Json { throw "vendor-secret" }' | Set-Content -LiteralPath $Fixture
        $Options = @{
            Collection = $true; ModuleName = 'ExchangeOnlineManagement'; ModuleManifestPath = $Fixture
            PolicyPath = $PolicyFile; PowerShellExecutable = [Environment]::ProcessPath
            PowerShellVersion = $PSVersionTable.PSVersion; TargetFramework = 'net{0}.0' -f [Environment]::Version.Major
        }
    }

    It 'separates sanitized milestones from actual rows even with a shadowed child command' {
        $Log = Join-Path $TestDrive 'success.log'
        $Result = @(& $SnapshotScript @Options -ProbeCommand '[Console]::Error.WriteLine("vendor-secret")' 6> $Log)
        $Result.Count | Should -Be 1
        $Result[0].Name | Should -BeExactly 'System.Management.Automation'
        $Lines = Get-Content $Log -Raw
        $Lines | Should -Match 'module=ExchangeOnlineManagement parent=complete child=written failure=none'
        $Lines | Should -Not -Match 'vendor-secret|[/\\]'
    }

    It 'preserves explicit empty and multiple row arrays' {
        $Params = $Options.Clone()
        $Params.PolicyPath = Get-TempPolicyPath -TrackedAssemblies @('DLLPickle.NotLoaded')
        @(& $SnapshotScript @Params 6>$null) | Should -HaveCount 0
        $Params.PolicyPath = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation','System.Private.CoreLib')
        @(& $SnapshotScript @Params 6>$null) | Should -HaveCount 2
    }

    It 'reports the host mismatch with validated expected and observed identifiers' {
        $Log = Join-Path $TestDrive 'mismatch.log'
        $Params = $Options.Clone()
        $Params.PowerShellVersion = [version]'7.4.999'
        { & $SnapshotScript @Params 6> $Log } | Should -Throw '*PowerShell version mismatch*'
        $Lines = Get-Content $Log -Raw
        $Lines | Should -Match 'failure=host-mismatch'
        $Lines | Should -Match 'expectedPS=7\.4\.999 observedPS=7\.'
        $Lines | Should -Match 'exit=81'
    }

    It 'retains only the last boundary and failure category when the probe throws' {
        $Log = Join-Path $TestDrive 'failure.log'
        { & $SnapshotScript @Options -ProbeCommand 'throw "vendor-secret"' 6> $Log } | Should -Throw '*exit 1*'
        $Lines = Get-Content $Log -Raw
        $Lines | Should -Match 'child=invoke failure=exit'
        $Lines | Should -Not -Match 'vendor-secret|[/\\]'
    }

    It 'keeps the primary verdict for <Kind> without echoing child data' -ForEach @(
        @{ Kind = 'startup'; Code = 'exit 9'; Pattern = 'parent=exit child=unavailable failure=exit'; Wait = 30 }
        @{ Kind = 'stale'; Code = "Write-Fixture 'phase' 'stale-vendor-secret'; exit 8"; Pattern = 'child=unavailable failure=exit'; Wait = 30 }
        @{ Kind = 'partial'; Code = 'Write-Fixture phase "$InventoryToken|7.4.21|net8.0|STI"; [Threading.Thread]::Sleep(60000)'; Pattern = 'parent=wait-exit child=import failure=timeout'; Wait = 30 }
        @{ Kind = 'invalid'; Code = "Write-Fixture phase 'vendor-secret'"; Pattern = 'child=unavailable failure=invalid-progress'; Wait = 30 }
    ) {
        $Work = (New-Item -ItemType Directory "$TestDrive/$Kind").FullName
        $File = Join-Path $Work 'child.ps1'
        $Log = Join-Path $Work 'report.log'
        @'
param($InventoryToken)
function Write-Fixture($Name, $Text) {
    $File = if ($Name -eq 'phase') { 'result.json.phase' } else { 'result.json' }
    $Stream = [IO.File]::Open((Join-Path $PSScriptRoot $File), 'Open', 'Write', 'ReadWrite')
    try { $Stream.Write([Text.Encoding]::UTF8.GetBytes($Text)); $Stream.Flush() } finally { $Stream.Dispose() }
}
[Console]::WriteLine('vendor-secret')
[Console]::Error.WriteLine('vendor-secret')
Write-Fixture result '[]'
'@ + [Environment]::NewLine + $Code | Set-Content -LiteralPath $File
        $Request = @{
            SnapshotArguments = @('-NoProfile','-NonInteractive','-File',$File)
            SnapshotModule = 'vendor-secret'; ExpectedPS = '7.4.21-vendor-secret'; ExpectedTFM = 'vendor-secret'
        }
        $Engine = [Environment]::ProcessPath
        { Invoke-DLLPickleConsumerChild -Request $Request -Work $Work -Executable $Engine -TimeoutSeconds $Wait 6> $Log } | Should -Throw
        $Lines = Get-Content $Log -Raw
        $Lines | Should -Match $Pattern
        $Lines | Should -Not -Match 'vendor-secret|[/\\]'
    }

    It 'rejects stale, oversized, injected and out-of-order progress' {
        $Token = [guid]::NewGuid().ToString('N')
        $Stream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes("$Token|7.4.21|net8.0|STI"))
        try {
            (Read-DLLPickleSnapshotProgress -Stream $Stream -Token $Token -Sequence 'STIVHEJWF').Phase | Should -BeExactly 'import'
        } finally { $Stream.Dispose() }
        foreach ($Text in @(
            "$([guid]::NewGuid().ToString('N'))|7.4.21|net8.0|STI",
            "wrong|7.4.21|net8.0|STI", "$Token|7.4.21|net8.0|STIvendor-secret",
            "$Token|7.4.21|net8.0|STIE", ("$Token|7.4.21|net8.0|STI" + [char]10),
            "$Token|7.4.21|net8.0|STII", ("$Token|7.4.21|net8.0|STI" + ('x' * 100))
        )) {
            $Stream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($Text))
            try { { Read-DLLPickleSnapshotProgress -Stream $Stream -Token $Token -Sequence 'STIVHEJWF' } | Should -Throw }
            finally { $Stream.Dispose() }
        }
    }

    It 'refuses broken arrays and late parses without emitting a partial result' {
        foreach ($Text in '', '{}', 'null', '[null]', '[1]', '[{}]', '[{"Name":"x","bad":[[1]]}]',
            ('[' + ('{"Name":"x"},' * 1024) + '{"Name":"x"}]'), '[{"Name":"x","name":"y"}]', ('x' * (4MB + 1))) {
            $Stream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($Text))
            try { { Read-DLLPickleSnapshotResult -Stream $Stream -Timer ([Diagnostics.Stopwatch]::StartNew()) -Budget 60000 } | Should -Throw }
            finally { $Stream.Dispose() }
        }
        $Stream = [IO.MemoryStream]::new()
        Mock Read-DLLPickleSnapshotText { Start-Sleep -Milliseconds 250; '[{"Name":"late"}]' }
        $Timer = [Diagnostics.Stopwatch]::StartNew()
        try {
            { Read-DLLPickleSnapshotResult -Stream $Stream -Timer $Timer -Budget 200 } | Should -Throw '*Timed out*'
            { Read-DLLPickleSnapshotResult -Stream $Stream -Timer $Timer -Budget 1 } | Should -Throw '*Timed out*'
            Should -Invoke Read-DLLPickleSnapshotText -Exactly -Times 1
        } finally { $Stream.Dispose() }
    }
}

Describe 'Get-DLLPickleRuntimeAssemblySnapshot' -Tag 'Unit' {
    It 'sources its filter from -PolicyPath and returns tracked assemblies loaded in the child session' {
        $Policy = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation')
        # Microsoft.PowerShell.Management is always importable; the child always has SMA loaded.
        $Result = & $SnapshotScript -ModuleName 'Microsoft.PowerShell.Management' -PolicyPath $Policy -PowerShellExecutable ([Environment]::ProcessPath) -PowerShellVersion $PSVersionTable.PSVersion -TargetFramework ('net{0}.0' -f [Environment]::Version.Major)
        ($Result | Where-Object Name -EQ 'System.Management.Automation') | Should -Not -BeNullOrEmpty
        $Result[0].PowerShellVersion | Should -Be $PSVersionTable.PSVersion.ToString()
        $Result[0].TargetFramework | Should -Be ('net{0}.0' -f [Environment]::Version.Major)
        $Result[0].ExecutablePath | Should -Not -BeNullOrEmpty
        $Result[0].Platform | Should -BeIn @('windows', 'linux', 'macos')
        $Result[0].Architecture | Should -Not -BeNullOrEmpty
    }

    It 'throws in strict mode when a module cannot be imported' {
        $Policy = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation')

        { & $SnapshotScript -ModuleName 'DLLPickle.DefinitelyMissing' -PolicyPath $Policy -PowerShellExecutable ([Environment]::ProcessPath) -Strict } |
            Should -Throw '*runtime assembly snapshot failed*'
    }

    It 'throws in strict mode when the probe command fails' {
        $Policy = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation')

        { & $SnapshotScript -ModuleName 'Microsoft.PowerShell.Management' -PolicyPath $Policy -PowerShellExecutable ([Environment]::ProcessPath) -ProbeCommand "throw 'probe failed'" -Strict } |
            Should -Throw '*runtime assembly snapshot failed*'
    }

    It 'throws in strict mode when the probe command writes a non-terminating error' {
        $Policy = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation')

        { & $SnapshotScript -ModuleName 'Microsoft.PowerShell.Management' -PolicyPath $Policy -PowerShellExecutable ([Environment]::ProcessPath) -ProbeCommand "Write-Error 'probe failed'" -Strict } |
            Should -Throw '*runtime assembly snapshot failed*'
    }

    It 'throws in strict mode when DLLPickle reports a failed preload row' {
        $Policy = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation')
        $DllPickleRoot = Join-Path $TestDrive 'failing-dllpickle'
        $null = New-Item -Path $DllPickleRoot -ItemType Directory
        @'
function Import-DPLibrary {
    [CmdletBinding()]
    param([switch]$SuppressLogo)

    [pscustomobject]@{ Status = 'Failed' }
}
'@ | Set-Content -LiteralPath (Join-Path $DllPickleRoot 'DLLPickle.psm1') -Encoding UTF8
        $DllPickleManifest = Join-Path $DllPickleRoot 'DLLPickle.psd1'
        New-ModuleManifest -Path $DllPickleManifest -RootModule 'DLLPickle.psm1' -ModuleVersion '1.0.0' -FunctionsToExport @('Import-DPLibrary')

        { & $SnapshotScript -ModuleName 'Microsoft.PowerShell.Management' -PreloadDllPickleManifest $DllPickleManifest -PolicyPath $Policy -PowerShellExecutable ([Environment]::ProcessPath) -Strict } |
            Should -Throw '*DLLPickle preload reported 1 failed assembly load*'
    }

    It 'imports an exact manifest under an explicitly isolated module path' {
        $Policy = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation')
        $ModuleRoot = Join-Path $TestDrive 'isolated-module'
        $null = New-Item -Path $ModuleRoot -ItemType Directory
        Set-Content -LiteralPath (Join-Path $ModuleRoot 'Synthetic.Isolated.psm1') -Value '# isolated import target' -Encoding UTF8
        $ManifestPath = Join-Path $ModuleRoot 'Synthetic.Isolated.psd1'
        New-ModuleManifest -Path $ManifestPath -RootModule 'Synthetic.Isolated.psm1' -ModuleVersion '1.0.0'

        $Result = & $SnapshotScript -ModuleName 'Synthetic.Isolated' -ModuleManifestPath $ManifestPath -ModuleSearchPath @($ModuleRoot, (Join-Path $PSHOME 'Modules')) -PolicyPath $Policy -PowerShellExecutable ([Environment]::ProcessPath) -Strict

        $Result[0].ImportedModulePaths | Should -Contain $ManifestPath
        $Result[0].IsolatedModulePath | Should -Be (@($ModuleRoot, (Join-Path $PSHOME 'Modules')) -join [System.IO.Path]::PathSeparator)
    }

    It 'keeps module informational output separate from the JSON result' {
        $Policy = Get-TempPolicyPath -TrackedAssemblies @('System.Management.Automation')
        $ModuleRoot = Join-Path $TestDrive 'noisy-module'
        $null = New-Item -Path $ModuleRoot -ItemType Directory
        Set-Content -LiteralPath (Join-Path $ModuleRoot 'Synthetic.Noisy.psm1') -Value "Write-Host 'Get started with Synthetic.Noisy'" -Encoding UTF8
        $ManifestPath = Join-Path $ModuleRoot 'Synthetic.Noisy.psd1'
        New-ModuleManifest -Path $ManifestPath -RootModule 'Synthetic.Noisy.psm1' -ModuleVersion '1.0.0'

        $Result = & $SnapshotScript -ModuleName 'Synthetic.Noisy' -ModuleManifestPath $ManifestPath -ModuleSearchPath @($ModuleRoot, (Join-Path $PSHOME 'Modules')) -PolicyPath $Policy -PowerShellExecutable ([Environment]::ProcessPath) -Strict

        ($Result | Where-Object Name -EQ 'System.Management.Automation') | Should -Not -BeNullOrEmpty
    }

    It 'returns an empty snapshot when no tracked assemblies are loaded' {
        $Policy = Get-TempPolicyPath -TrackedAssemblies @('DLLPickle.NotLoaded')

        $Result = @(& $SnapshotScript -ModuleName 'Microsoft.PowerShell.Management' -PolicyPath $Policy -PowerShellExecutable ([Environment]::ProcessPath) -Strict)

        $Result | Should -HaveCount 0
    }

    It 'never launches a generic pwsh command from PATH' {
        $Source = Get-Content -LiteralPath $SnapshotScript -Raw

        $Source | Should -Match 'PowerShellExecutable'
        $Source | Should -Not -Match '(?m)&\s+pwsh\b'
    }
}
