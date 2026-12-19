BeforeDiscovery {
    # Pester expands both loops before BeforeAll imports the checkout.
    $ManifestPath = Join-Path $PSScriptRoot '../../src/DLLPickle/DLLPickle.psd1'
    $ExpectedFunctions = @((Import-PowerShellDataFile -LiteralPath $ManifestPath -ErrorAction Stop).FunctionsToExport)
    $Seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (!$ExpectedFunctions.Count) { throw 'FunctionsToExport must not be empty.' }
    foreach ($Name in $ExpectedFunctions) {
        if ($Name -isnot [string] -or $Name -cnotmatch '\A[A-Za-z]+-[A-Za-z][A-Za-z0-9]*\z' -or !$Seen.Add($Name)) {
            throw 'FunctionsToExport must contain distinct literal function names.'
        }
    }
}

BeforeAll {
    $ModuleRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../src/DLLPickle')).ProviderPath
    $ManifestPath = Join-Path $ModuleRoot 'DLLPickle.psd1'
    $ManifestExported = @((Import-PowerShellDataFile -LiteralPath $ManifestPath -ErrorAction Stop).FunctionsToExport)
    Get-Module DLLPickle | Remove-Module -Force -ErrorAction Stop
    $Checkout = Import-Module -Name $ManifestPath -Force -PassThru -ErrorAction Stop
    $Checkout.Path | Should -BeExactly (Join-Path $ModuleRoot 'DLLPickle.psm1')
    $ModuleExported = @($Checkout.ExportedFunctions.Keys)
}

Describe 'DLLPickle' {

    Context 'Exported Commands' -Fixture {

        Context 'Number of commands' -Fixture {

            It 'Exports the same number of public functions as what is listed in the Module Manifest' {
                $ManifestExported.Count | Should -BeExactly $ModuleExported.Count
            }

        }

        Context 'Explicitly exported commands' {

            It 'Includes <_> in the Module Manifest ExportedFunctions' -ForEach $ExpectedFunctions {
                $ModuleExported | Should -Contain $_
            }

        }
    } #context_ExportedCommands

    Context 'Command Help' -Fixture {
        Context '<_>' -ForEach $ExpectedFunctions {

            BeforeEach {
                $QualifiedName = "DLLPickle\$_"
                $Command = Get-Command -Name $QualifiedName -CommandType Function -ErrorAction Stop
                $Command.Module.Path | Should -BeExactly $Checkout.Path
                $Help = Get-Help -Name $QualifiedName -Full -ErrorAction Stop
                $Help.ModuleName | Should -BeExactly $Checkout.Name
            }

            It -Name 'Includes a Synopsis' -Test {
                $Help.Synopsis | Should -Not -BeNullOrEmpty
            }

            It -Name 'Includes a Description' -Test {
                $Help.Description.Text | Should -Not -BeNullOrEmpty
            }

            It -Name 'Includes an Example' -Test {
                $Help.Examples.Example | Should -Not -BeNullOrEmpty
            }
        }
    } #context_CommandHelp
}
