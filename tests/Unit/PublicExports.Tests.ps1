BeforeAll {
    $ModuleRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../src/DLLPickle')).ProviderPath
    $ManifestPath = Join-Path $ModuleRoot 'DLLPickle.psd1'

    $LiteralName = '\A[A-Za-z]+-[A-Za-z][A-Za-z0-9]*\z'

    function Get-PublicScript {
        $PublicPath = Join-Path $ModuleRoot 'Public'
        $Files = @(Get-ChildItem -LiteralPath $PublicPath -Filter '*.ps1' -File -Recurse -ErrorAction Stop)
        if (!$Files.Count) { throw "No public scripts found under $PublicPath." }

        $Seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($File in $Files) {
            if ($File.BaseName -cnotmatch $LiteralName) { throw "Invalid public script name at $($File.FullName)." }
            if (!$Seen.Add($File.BaseName)) { throw "Duplicate public script name at $($File.FullName)." }
        }
        $Files
    }

    function Assert-PublicFunctionSet {
        param($Scripts, $Names, $Source)

        if (!$Names.Count) { throw "$Source must not be empty." }
        $Seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($Name in $Names) {
            if ($Name -isnot [string] -or $Name -cnotmatch $LiteralName -or !$Seen.Add($Name)) {
                throw "Invalid or duplicate function name '$Name' in $Source."
            }
        }

        $Missing = @($Scripts.BaseName | Where-Object { $_ -cnotin $Names })
        $Extra = @($Names | Where-Object { $_ -cnotin $Scripts.BaseName })
        if ($Scripts.Count -ne $Names.Count -or $Missing.Count -or $Extra.Count) {
            throw "$Source differs from Public scripts. Missing [$($Missing -join ', ')]. Unexpected [$($Extra -join ', ')]."
        }
    }
}

Describe 'DLLPickle public functions' {
    It 'Matches each public script to one top-level function and the explicit manifest exports' {
        $Scripts = @(Get-PublicScript)
        foreach ($Script in $Scripts) {
            $ParseErrors = $null
            $Ast = [System.Management.Automation.Language.Parser]::ParseFile($Script.FullName, [ref]$null, [ref]$ParseErrors)
            if ($ParseErrors) { throw "Cannot parse $($Script.FullName). $($ParseErrors -join ' ')" }

            # Search the script scope, skipping nested script blocks such as function bodies.
            $Definitions = @($Ast.FindAll({
                param($Node)
                $Node -is [System.Management.Automation.Language.FunctionDefinitionAst]
            }, $false))
            if ($Definitions.Count -ne 1 -or $Definitions[0].IsFilter -or
                $Definitions[0].Parent.Parent -ne $Ast -or !$Definitions[0].Name.Equals($Script.BaseName, [StringComparison]::Ordinal)) {
                $Found = foreach ($Definition in $Definitions) {
                    if ($Definition.IsFilter) { "filter $($Definition.Name)" }
                    elseif ($Definition.Parent.Parent -ne $Ast) { "non-top-level $($Definition.Name)" }
                    else { $Definition.Name }
                }
                throw "Expected one top-level function named '$($Script.BaseName)' in $($Script.FullName). Found [$($Found -join ', ')]."
            }
        }

        $Manifest = Import-PowerShellDataFile -LiteralPath $ManifestPath -ErrorAction Stop
        Assert-PublicFunctionSet -Scripts $Scripts -Names @($Manifest.FunctionsToExport) -Source 'FunctionsToExport'
    }

    It 'Exports exactly the public script names from the imported checkout' {
        $Scripts = @(Get-PublicScript)
        Get-Module DLLPickle | Remove-Module -Force -ErrorAction Stop
        # Hide installed copies from the import-time update check.
        $PreviousModulePath = $env:PSModulePath
        try {
            $env:PSModulePath = $TestDrive
            $Checkout = @(Import-Module -Name $ManifestPath -Force -PassThru -ErrorAction Stop)
        } finally {
            $env:PSModulePath = $PreviousModulePath
        }
        $Checkout.Count | Should -Be 1
        $Checkout[0].Path | Should -BeExactly (Join-Path $ModuleRoot 'DLLPickle.psm1')
        Assert-PublicFunctionSet -Scripts $Scripts -Names @($Checkout[0].ExportedFunctions.Keys) -Source 'Checkout ExportedFunctions'
    }
}
