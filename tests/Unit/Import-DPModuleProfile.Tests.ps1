BeforeAll {
    Set-Location -Path $PSScriptRoot
    . "$PSScriptRoot/../../src/DLLPickle/Private/Get-DPHiddenCommand.ps1"
    . "$PSScriptRoot/../../src/DLLPickle/Private/Resolve-DPDLLLoadOrder.ps1"
    $Installed = @{}
    foreach ($Name in 'ExchangeOnlineManagement', 'MicrosoftTeams', 'Microsoft.Graph.Authentication', 'Az.Accounts', 'First') {
        $File = "$TestDrive/$Name.psm1"
        Set-Content $File 'Export-ModuleMember'
        $Installed[$Name] = Import-Module $File -Scope Local -PassThru
    }
    . "$PSScriptRoot/../../src/DLLPickle/Private/Invoke-DPPreload.ps1"
    . "$PSScriptRoot/../../src/DLLPickle/Private/Get-DPPreloadPlan.ps1"
    . "$PSScriptRoot/../../src/DLLPickle/Public/Get-DPConfig.ps1"
    . (Resolve-Path ([System.IO.Path]::Combine('..', '..', 'src', 'DLLPickle', 'Public', 'Import-DPModuleProfile.ps1')))
}

Describe 'Import-DPModuleProfile' -Tag 'Unit' {
    BeforeEach {
        Mock Get-DPConfig { [PSCustomObject]@{} }
        Mock Get-DPPreloadPlan {
            [PSCustomObject]@{ Description = 'Fixture'; Files = @([IO.FileInfo]"$TestDrive/Microsoft.Identity.Client.dll") }
        }
        Mock -CommandName Invoke-DPPreload -MockWith {
            [PSCustomObject]@{
                DLLName = 'Microsoft.Identity.Client.dll'
                Path    = [IO.Path]::GetFullPath("$TestDrive/Microsoft.Identity.Client.dll")
                Status  = 'Imported'
            }
        }

        Mock -CommandName Import-Module -MockWith {
            $Installed[$Name]
        }
    }

    It 'imports the validated base profile order after preloading libraries' {
        $Result = Import-DPModuleProfile -SuppressLogo

        Should -Invoke -CommandName Invoke-DPPreload -Times 1 -Exactly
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

    It 'rejects ambiguous inputs before preload' {
        foreach ($Names in @('First', 'FIRST'), @('Valid', ' '), @('Valid', 'Other*')) {
            { Import-DPModuleProfile -ModuleName $Names } | Should -Throw
        }
        Should -Invoke Invoke-DPPreload -Times 0 -Exactly
        Should -Invoke Import-Module -Times 0 -Exactly
    }

    It 'refuses an unverifiable installation (<Case>)' -ForEach @(
        @{ Case = 'none' }
        @{ Case = 'multiple' }
        @{ Case = 'different' }
        @{ Case = 'fake' }
    ) {
        Mock Import-Module {
            switch ($Case) {
                'none' { return }
                'multiple' { $Installed.First; $Installed.First }
                'different' { $Installed.MicrosoftTeams }
                'fake' { [PSCustomObject]@{ Path = $Installed.First.Path; Name = 'First'; Version = [version]'1.0' } }
            }
        }
        { Import-DPModuleProfile First } | Should -Throw -ErrorId 'DPBaseProfileModuleImportFailed,Import-DPModuleProfile'
    }

    It 'supports a caller-provided module order' {
        $Result = Import-DPModuleProfile -ModuleName 'Microsoft.Graph.Authentication', 'Az.Accounts' -SuppressLogo

        Should -Invoke -CommandName Import-Module -Times 1 -Exactly -ParameterFilter { $Name -eq 'Microsoft.Graph.Authentication' }
        Should -Invoke -CommandName Import-Module -Times 1 -Exactly -ParameterFilter { $Name -eq 'Az.Accounts' }
        @($Result) | Should -HaveCount 3
        $Result[1].Name | Should -Be 'Microsoft.Graph.Authentication'
        $Result[2].Name | Should -Be 'Az.Accounts'
    }

    It 'preserves the setup error without emitting a summary or importing modules' {
        Mock Get-DPConfig {
            Write-Error 'Invalid preferences' -ErrorId DPConfigReadFailed -TargetObject 'config.json' -ErrorAction Stop
        }
        $Rows = [Collections.Generic.List[object]]::new()
        try {
            Import-DPModuleProfile -ErrorAction SilentlyContinue | ForEach-Object { $Rows.Add($_) }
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
        Mock Invoke-DPPreload { $Preload }
        $Rows = [Collections.Generic.List[object]]::new()
        try {
            Import-DPModuleProfile -SuppressLogo -ErrorAction $Preference | ForEach-Object { $Rows.Add($_) }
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
        $Failure.FullyQualifiedErrorId | Should -Be 'DPBaseProfilePreloadFailed,Import-DPModuleProfile'
        $Failure.TargetObject.Status | Should -Be 'Failed'
        $Failure.TargetObject.Error | Should -Be $Rows[0].Error
        $Failure.TargetObject.PreloadResults | Should -HaveCount $Preload.Count
    }

    It 'requires one successful row for every selected file (<Case>)' -ForEach @(
        @{ Case = 'partial' }
        @{ Case = 'duplicate' }
        @{ Case = 'extra' }
        @{ Case = 'status only' }
        @{ Case = 'wrong leaf' }
        @{ Case = 'wrong path' }
    ) {
        $Files = @([IO.FileInfo]"$TestDrive/One.dll", [IO.FileInfo]"$TestDrive/Two.dll")
        Mock Get-DPPreloadPlan { [PSCustomObject]@{ Files = $Files; Description = 'Two files' } }
        $One = [PSCustomObject]@{ DLLName = 'One.dll'; Path = $Files[0].FullName; Status = 'Imported' }
        $Two = [PSCustomObject]@{ DLLName = 'Two.dll'; Path = $Files[1].FullName; Status = 'Already Loaded' }
        $Rows = switch ($Case) {
            'partial' { $One }
            'duplicate' { $One; $One }
            'extra' { $One; $Two; $Two }
            'status only' { $One; [PSCustomObject]@{ Status = 'Imported' } }
            'wrong leaf' { $One; $Two.DLLName = 'Other.dll'; $Two }
            'wrong path' { $One; $Two.Path = "$TestDrive/elsewhere/Two.dll"; $Two }
        }
        Mock Invoke-DPPreload { $Rows }
        { Import-DPModuleProfile } | Should -Throw -ErrorId 'DPBaseProfilePreloadFailed,Import-DPModuleProfile'
        Should -Invoke Import-Module -Times 0 -Exactly
    }

    It 'retains successful preload details and attaches the failed service row before stopping' {
        Mock Get-DPPreloadPlan {
            [PSCustomObject]@{ Files = @([IO.FileInfo]"$TestDrive/First.dll", [IO.FileInfo]"$TestDrive/Second.dll"); Description = 'Two files' }
        }
        Mock Invoke-DPPreload {
            [PSCustomObject]@{ DLLName = 'First.dll'; Path = (Join-Path $TestDrive First.dll); Status = 'Already Loaded' }
            [PSCustomObject]@{ DLLName = 'Second.dll'; Path = (Join-Path $TestDrive Second.dll); Status = 'Runtime Provided' }
        }
        Mock Import-Module { throw 'Offline import failed' } -ParameterFilter { $Name -eq 'Broken' }
        $Rows = [Collections.Generic.List[object]]::new()
        try {
            Import-DPModuleProfile -ModuleName 'First', 'Broken', 'Last' | ForEach-Object { $Rows.Add($_) }
        } catch {
            $Failure = $_
        }
        $Rows.Name | Should -Be @('DLLPickle', 'First', 'Broken')
        $Rows.Status | Should -Be @('Succeeded', 'Imported', 'Failed')
        $Rows[0].PreloadResults.Status | Should -Be @('Already Loaded', 'Runtime Provided')
        Should -Invoke Import-Module -Times 0 -Exactly -ParameterFilter { $Name -eq 'Last' }
        $Failure.FullyQualifiedErrorId | Should -Be 'DPBaseProfileModuleImportFailed,Import-DPModuleProfile'
        $Failure.TargetObject | Should -Be 'Broken'
        $Rows[2].Error = 'changed'
        $Stored = $Failure.Exception.Data['DLLPickle.FailedResult']
        $Stored.Error | Should -Be 'Offline import failed'
        $Stored.ErrorId | Should -Be 'DPBaseProfileModuleImportFailed'
        $Stored.Name | Should -Be 'Broken'
    }

    It 'stops even when the pipeline rewrites the emitted failure status' {
        Mock Invoke-DPPreload { [PSCustomObject]@{ DLLName = 'Broken.dll'; Status = 'Failed'; Error = 'load error'; LoaderExceptions = @([PSCustomObject]@{ Message = 'detail' }) } }
        try {
            Import-DPModuleProfile | ForEach-Object {
                $_.Status = 'Imported'
                $_.PreloadResults[0].Error = 'changed'
                $_.PreloadResults[0].LoaderExceptions[0].Message = 'changed'
            }
        } catch {
            $Failure = $_
        }
        Should -Invoke Import-Module -Times 0 -Exactly
        $Failure.TargetObject.Status | Should -Be 'Failed'
        $Failure.TargetObject.PreloadResults[0].Error | Should -Be 'load error'
        $Stored = $Failure.Exception.Data['DLLPickle.FailedResult']
        $Stored.PreloadResults[0].LoaderExceptions[0].Message | Should -Be 'detail'
        $Stored.ErrorId | Should -Be 'DPBaseProfilePreloadFailed'
    }

    It 'keeps detailed preload rows out of the default profile view' {
        Update-FormatData -PrependPath "$PSScriptRoot/../../src/DLLPickle/DLLPickle.Format.ps1xml"
        $Display = Import-DPModuleProfile -SuppressLogo | Out-String -Width 160
        $Display | Should -Match 'DependencyPreload'
        $Display | Should -Match 'ExchangeOnlineManagement'
        $Display | Should -Not -Match 'PreloadResults|Microsoft.Identity.Client.dll'
    }
}
