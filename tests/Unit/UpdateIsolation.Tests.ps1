BeforeAll {
    . "$PSScriptRoot/../Integration/Invoke-DLLPickleScenario.ps1"
}

Describe 'Isolated scenario evidence' -Tag Unit {
    It 'refuses stale output if a child exits before writing the current result' {
        $Path = "$TestDrive/stale.json"
        Set-Content $Path '{"Success":true,"InvocationId":"old"}'
        { Invoke-DLLPickleScenario -Name Stale -OutputPath $Path -TimeoutSeconds 90 -Step @(
                @{ Name = 'Stop'; Script = 'exit 1' }
            ) } | Should -Throw '*fresh*'
    }

    It 'treats a shadowed handler as a fixture failure even if scenario errors are expected' {
        $Manifest = (Resolve-Path "$PSScriptRoot/../../src/DLLPickle/DLLPickle.psd1").Path
        $Path = "$TestDrive/guard.json"
        Set-Content $Path '{"Success":false,"InvocationId":"old"}'
        { Invoke-DLLPickleScenario -Name Guard -ModuleManifestPath $Manifest -OutputPath $Path -TimeoutSeconds 90 -Step @(
                @{
                    Name = 'Import DLLPickle'
                    GuardPreload = $true
                    Script = 'Import-Module $ScenarioModuleManifestPath -Force; Set-Alias -Scope Script New-DPUpdateHttpHandler Get-Date; Assert-ScenarioPreload'
                }
            ) } | Should -Throw '*fixture guard*'
    }
}
