BeforeAll {
    $Root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    $Sdk = (Get-Content -LiteralPath (Join-Path $Root 'global.json') -Raw | ConvertFrom-Json).sdk
    $Dockerfile = Get-Content -LiteralPath (Join-Path $Root '.oss-scanner/Dockerfile') -Raw
}

Describe 'Scanner and CI toolchain' -Tag 'Unit' {
    It 'pins a stable SDK and a matching digest-qualified Resolute image' {
        $Sdk.version | Should -Match '^11\.\d+\.\d+$'
        $Sdk.rollForward | Should -BeExactly 'disable'
        $Sdk.allowPrerelease | Should -BeFalse
        $Image = 'mcr.microsoft.com/dotnet/sdk:{0}-resolute@sha256:' -f $Sdk.version
        $Dockerfile | Should -MatchExactly ('(?m)^FROM ' + [regex]::Escape($Image) + '[a-f0-9]{64}\r?$')
    }

    It 'selects global.json in every .NET setup step without a second SDK selector' {
        $Workflows = Get-ChildItem -LiteralPath (Join-Path $Root '.github/workflows') -File |
            Where-Object Extension -In '.yml', '.yaml'
        $RequiredSteps = @{
            'Build Module.yml' = 3
            'Upstream-Compatibility.yml' = 3
            'Validate-Packages.yml' = 1
        }
        foreach ($Workflow in $Workflows) {
            $Yaml = Get-Content -LiteralPath $Workflow.FullName -Raw
            $Yaml -match '(?m)(?:^ +|[{,] *)["'']?dotnet-version["'']?\s*:' | Should -BeFalse -Because $Workflow.Name
            $Steps = [regex]::Matches($Yaml, '(?ims)^ +(?:- +)?["'']?uses["'']?: +["'']?actions/setup-dotnet@.*?(?=^ *- |\z)')
            if ($RequiredSteps.ContainsKey($Workflow.Name)) {
                $Steps.Count | Should -Be $RequiredSteps[$Workflow.Name] -Because $Workflow.Name
            }
            foreach ($Step in $Steps) {
                $Step.Value | Should -MatchExactly '(?m)^ +global-json-file: +(["'']?)global\.json\1 *(?:#.*)?\r?$' -Because $Workflow.Name
            }
        }
        foreach ($Name in $RequiredSteps.Keys) {
            $Workflows.Name | Should -Contain $Name
        }
    }

    It 'routes root SDK changes to package validation on push and pull requests' {
        $Workflow = Get-Content -LiteralPath (Join-Path $Root '.github/workflows/Validate-Packages.yml') -Raw
        $Events = [regex]::Match($Workflow, '(?ms)^on:\r?\n(?<Events>.*?)(?=^[A-Za-z][\w-]*:|\z)').Groups['Events'].Value
        $Expected = @('  workflow_dispatch:')
        foreach ($Trigger in 'push', 'pull_request') {
            $Expected += "  ${Trigger}:", '    branches: [main]', '    paths:'
            foreach ($Path in 'global.json', 'src/DLLPickle.Build/**', 'src/DLLPickle.Build/packages.lock.json', '.github/workflows/Validate-Packages.yml') {
                $Expected += "      - '$Path'"
            }
        }
        # Check the complete canonical event block so later exclusions cannot be hidden by comments or scalar syntax.
        ($Events.TrimEnd() -replace '\r\n', "`n") | Should -BeExactly ($Expected -join "`n")
    }

    It 'rejects a different installed SDK before downloading any tools' {
        $Scanner = New-Item -ItemType Directory -Path (Join-Path $TestDrive '.oss-scanner')
        Copy-Item -LiteralPath (Join-Path $Root '.oss-scanner/setup.ps1') -Destination $Scanner.FullName
        Copy-Item -LiteralPath (Join-Path $Root 'global.json') -Destination $TestDrive
        function dotnet {
            '0.0.0'
        }
        # Simulate a successful dotnet invocation that reports the wrong SDK.
        Set-Variable -Name LASTEXITCODE -Value 0
        Push-Location
        try {
            { & (Join-Path $Scanner.FullName 'setup.ps1') } | Should -Throw '*must match global.json exactly*'
        } finally {
            Pop-Location
        }
    }

    It 'pins every direct APT dependency and verifies the bootstrap archive' {
        $Install = [regex]::Match($Dockerfile, '(?s)apt-get install -y --no-install-recommends (.*?)&&').Groups[1].Value
        $Packages = ($Install -replace '\\\r?\n', ' ').Trim() -split '\s+'
        foreach ($Package in $Packages) {
            $Package | Should -Match '^[a-z0-9+.-]+=[0-9][a-z0-9.+:~-]*$'
        }
        ($Packages -replace '=.*$' | Sort-Object) | Should -Be @('ca-certificates', 'curl', 'git', 'jq', 'libunwind8', 'procps', 'python3')
        $Dockerfile | Should -Match 'apt-get update --error-on=any &&'
        $Dockerfile | Should -Match 'git=1:'
        $Dockerfile | Should -Match 'sha256sum --check --strict'
    }

    It 'discards the online build intermediates before offline acceptance' {
        $Instructions = $Dockerfile -replace '(?m)^[ \t]*#.*$', ''
        $LastBuild = $Instructions.LastIndexOf('BuildCrossPlatform', [StringComparison]::OrdinalIgnoreCase)
        $LastBuild | Should -BeGreaterOrEqual 0
        $Instructions.Substring($LastBuild) | Should -Match '(?m)^RUN rm -rf src/DLLPickle\.Build/bin src/DLLPickle\.Build/obj \\\r?\n +&&'
    }

    It 'limits both users to the image cache and defaults to the scanner user' {
        [xml]$Config = Get-Content -LiteralPath (Join-Path $Root '.oss-scanner/NuGet.Config') -Raw
        $Config.SelectNodes('/configuration/packageSources/*').Name | Should -Be @('clear', 'add')
        $Config.configuration.packageSources.add.value | Should -BeExactly '/opt/nuget/packages'
        foreach ($HomePath in '/root', '/home/scanner') {
            $Dockerfile | Should -Match ([regex]::Escape("cp .oss-scanner/NuGet.Config $HomePath/.nuget/NuGet/NuGet.Config"))
        }
        $Dockerfile | Should -Match '(?m)^USER scanner\r?$'
    }
}
