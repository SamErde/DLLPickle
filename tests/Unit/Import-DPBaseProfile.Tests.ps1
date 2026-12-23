BeforeAll {
    Set-Location -Path $PSScriptRoot
    . (Resolve-Path ([System.IO.Path]::Combine('..', '..', 'src', 'DLLPickle', 'Public', 'Import-DPBaseProfile.ps1')))
}

Describe 'Import-DPBaseProfile' -Tag 'Unit' {
    BeforeEach {
        Mock -CommandName Import-DPLibrary -MockWith {
            [PSCustomObject]@{
                DLLName = 'Microsoft.Identity.Client.dll'
                Status  = 'Imported'
            }
        }

        Mock -CommandName Import-Module -MockWith {
            [PSCustomObject]@{
                Name    = $Name
                Version = [version]'1.0.0'
            }
        }
    }

    It 'imports the validated base profile order after preloading libraries' {
        $Result = Import-DPBaseProfile -SuppressLogo

        Should -Invoke -CommandName Import-DPLibrary -Times 1 -Exactly
        Should -Invoke -CommandName Import-Module -Times 1 -Exactly -ParameterFilter { $Name -eq 'ExchangeOnlineManagement' }
        Should -Invoke -CommandName Import-Module -Times 1 -Exactly -ParameterFilter { $Name -eq 'MicrosoftTeams' }
        Should -Invoke -CommandName Import-Module -Times 1 -Exactly -ParameterFilter { $Name -eq 'Microsoft.Graph.Authentication' }
        Should -Invoke -CommandName Import-Module -Times 1 -Exactly -ParameterFilter { $Name -eq 'Az.Accounts' }

        @($Result) | Should -HaveCount 5
        $Result[0].Kind | Should -Be 'DependencyPreload'
        $Result[1..4].Name | Should -Be @(
            'ExchangeOnlineManagement'
            'MicrosoftTeams'
            'Microsoft.Graph.Authentication'
            'Az.Accounts'
        )
    }

    It 'supports a caller-provided module order' {
        $Result = Import-DPBaseProfile -ModuleName 'Microsoft.Graph.Authentication', 'Az.Accounts' -SuppressLogo

        Should -Invoke -CommandName Import-Module -Times 1 -Exactly -ParameterFilter { $Name -eq 'Microsoft.Graph.Authentication' }
        Should -Invoke -CommandName Import-Module -Times 1 -Exactly -ParameterFilter { $Name -eq 'Az.Accounts' }
        @($Result) | Should -HaveCount 3
        $Result[1].Name | Should -Be 'Microsoft.Graph.Authentication'
        $Result[2].Name | Should -Be 'Az.Accounts'
    }

    It 'preserves the setup error without emitting a summary or importing modules' {
        Mock Import-DPLibrary {
            Write-Error 'Invalid preferences' -ErrorId DPConfigReadFailed -TargetObject 'config.json' -ErrorAction Stop
        }
        $Rows = [Collections.Generic.List[object]]::new()
        try {
            Import-DPBaseProfile -ErrorAction SilentlyContinue | ForEach-Object { $Rows.Add($_) }
        } catch {
            $Failure = $_
        }
        $Failure.FullyQualifiedErrorId | Should -BeLike 'DPConfigReadFailed*'
        $Failure.TargetObject | Should -Be 'config.json'
        $Rows | Should -HaveCount 0
        Should -Invoke Import-Module -Times 0 -Exactly
    }

    It 'terminates after the failed summary for <Case> under <Preference>' -ForEach @(
        @{ Case = 'mixed failures'; Preference = 'Stop' }
        @{ Case = 'empty'; Preference = 'Continue' }
        @{ Case = 'unknown'; Preference = 'SilentlyContinue' }
        @{ Case = 'missing'; Preference = 'Stop' }
        @{ Case = 'array'; Preference = 'Stop' }
        @{ Case = 'blank error'; Preference = 'Stop' }
    ) {
        $Preload = @(
            [PSCustomObject]@{ DLLName = 'First.dll'; Status = 'Imported' }
            [PSCustomObject]@{ DLLName = 'Microsoft.Identity.Client.dll'; Status = 'Failed'; Error = 'Could not load Microsoft.Identity.Client.dll' }
        )
        switch ($Case) {
            'empty' { $Preload = @() }
            'unknown' { $Preload[1].Status = 'Other' }
            'missing' { $Preload[1] = 'unexpected output' }
            'array' { $Preload[1].Status = @('Imported') }
            'blank error' { $Preload[1] = [PSCustomObject]@{ Status = 'Failed'; Error = [Text.StringBuilder]::new() } }
        }
        Mock Import-DPLibrary { $Preload }
        $Rows = [Collections.Generic.List[object]]::new()
        try {
            Import-DPBaseProfile -SuppressLogo -ErrorAction $Preference | ForEach-Object { $Rows.Add($_) }
        } catch {
            $Failure = $_
        }

        Should -Invoke Import-Module -Times 0 -Exactly
        $Rows | Should -HaveCount 1
        $Rows[0].Kind | Should -Be 'DependencyPreload'
        $Rows[0].Status | Should -Be 'Failed'
        if ($Case -eq 'mixed failures') {
            $Rows[0].Error | Should -Be 'Microsoft.Identity.Client.dll: Could not load Microsoft.Identity.Client.dll'
        } else {
            $Rows[0].Error | Should -Not -BeNullOrEmpty
        }
        $Rows[0].PreloadResults | Should -HaveCount $Preload.Count
        if ($Preload.Count) {
            $Rows[0].PreloadResults | Should -Be $Preload
        }
        $Failure.FullyQualifiedErrorId | Should -Be 'DPBaseProfilePreloadFailed,Import-DPBaseProfile'
        $Failure.TargetObject.Status | Should -Be 'Failed'
        $Failure.TargetObject.Error | Should -Be $Rows[0].Error
        $Failure.TargetObject.PreloadResults | Should -HaveCount $Preload.Count
    }

    It 'retains successful preload details and attaches the failed service row before stopping' {
        Mock Import-DPLibrary {
            [PSCustomObject]@{ DLLName = 'First.dll'; Status = 'Already Loaded' }
            [PSCustomObject]@{ DLLName = 'Second.dll'; Status = 'Runtime Provided' }
        }
        Mock Import-Module { throw 'Offline import failed' } -ParameterFilter { $Name -eq 'Broken' }
        $Rows = [Collections.Generic.List[object]]::new()
        try {
            Import-DPBaseProfile -ModuleName 'First', 'Broken', 'Last' | ForEach-Object { $Rows.Add($_) }
        } catch {
            $Failure = $_
        }
        $Rows.Name | Should -Be @('DLLPickle', 'First', 'Broken')
        $Rows.Status | Should -Be @('Imported', 'Imported', 'Failed')
        $Rows[0].PreloadResults.Status | Should -Be @('Already Loaded', 'Runtime Provided')
        Should -Invoke Import-Module -Times 0 -Exactly -ParameterFilter { $Name -eq 'Last' }
        $Failure.FullyQualifiedErrorId | Should -Be 'DPBaseProfileModuleImportFailed,Import-DPBaseProfile'
        $Failure.TargetObject | Should -Be 'Broken'
        [object]::ReferenceEquals($Failure.Exception.Data['DLLPickle.FailedResult'], $Rows[2]) | Should -BeTrue
    }

    It 'stops even when the pipeline rewrites the emitted failure status' {
        Mock Import-DPLibrary { [PSCustomObject]@{ DLLName = 'Broken.dll'; Status = 'Failed'; Error = 'load error' } }
        try {
            Import-DPBaseProfile | ForEach-Object { $_.Status = 'Imported' }
        } catch {
            $Failure = $_
        }
        Should -Invoke Import-Module -Times 0 -Exactly
        $Failure.TargetObject.Status | Should -Be 'Failed'
        $Failure.TargetObject.PreloadResults[0].Error | Should -Be 'load error'
    }

    It 'keeps detailed preload rows out of the default profile view' {
        Update-FormatData -PrependPath "$PSScriptRoot/../../src/DLLPickle/DLLPickle.Format.ps1xml"
        $Display = Import-DPBaseProfile -SuppressLogo | Out-String -Width 160
        $Display | Should -Match 'DependencyPreload'
        $Display | Should -Match 'ExchangeOnlineManagement'
        $Display | Should -Not -Match 'PreloadResults|Microsoft.Identity.Client.dll'
    }
}
