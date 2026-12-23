BeforeAll {
    Set-Location -Path $PSScriptRoot
    . (Resolve-Path ([System.IO.Path]::Combine('..', '..', 'src', 'DLLPickle', 'Private', 'Test-DPVersion.ps1')))
}

Describe 'Test-DPVersion' -Tag 'Unit' {
    It 'uses a bounded non-redirecting HTTP transport for both sources' {
        $Handler = New-DPUpdateHttpHandler
        try {
            (Get-Command New-DPUpdateHttpHandler).OutputType.Type | Should -Contain ([Net.Http.HttpClientHandler])
            $Handler.AllowAutoRedirect | Should -BeFalse
            $Handler.UseCookies | Should -BeFalse
            $Handler.UseProxy | Should -BeTrue
            $Handler.Proxy | Should -BeNullOrEmpty
        } finally {
            if ($Handler) { $Handler.Dispose() }
        }
    }

    BeforeAll {
        . "$PSScriptRoot/../UpdateGuard.ps1"
        $PreviousProxy = [Net.Http.HttpClient]::DefaultProxy
        Enable-BlockedUpdateProxy
        Add-Type -Path "$PSScriptRoot/../UpdateFixtureHandler.cs"
        function Initialize-OfflineHandler {
            Mock New-DPUpdateHttpHandler { [DLLPickle.Tests.UpdateFixtureHandler]::new($FixtureState) }
            $Probe = New-DPUpdateHttpHandler
            try {
                $Probe | Should -BeOfType ([DLLPickle.Tests.UpdateFixtureHandler])
            } finally {
                $Probe.Dispose()
            }
        }
    }

    BeforeEach {

        Mock Invoke-RestMethod { throw 'Unexpected legacy transport' }

        $FixtureState = [DLLPickle.Tests.UpdateFixtureState]::new()
    }

    AfterAll {
        [Net.Http.HttpClient]::DefaultProxy = $PreviousProxy
    }

    Context 'When DLLPickle is not installed locally' {
        BeforeEach {
            Mock -CommandName Get-Module -MockWith { $null }
        }

        It 'Writes an error and returns a failure object' {
            $Result = Test-DPVersion -ErrorAction SilentlyContinue -ErrorVariable VersionError

            $Result | Should -Not -BeNullOrEmpty
            $Result.IsSuccess | Should -BeFalse
            $Result.Source | Should -Be 'Local'
            $Result.CurrentVersion | Should -BeNullOrEmpty
            $VersionError | Should -Not -BeNullOrEmpty
            $VersionError[0].FullyQualifiedErrorId | Should -Be 'DPModuleNotFound,Test-DPVersion'
        }
    }

    Context 'When PowerShell Gallery returns a stable version' {
        BeforeEach {
            Mock -CommandName Get-Module -MockWith {
                [PSCustomObject]@{ Version = [Version]'1.0.0' }
            }

            Initialize-OfflineHandler
            $FixtureState.Gallery = '<feed><entry><properties><Version>1.1.0</Version></properties></entry></feed>'
        }

        It 'Returns successful result from PowerShell Gallery' {
            $Result = Test-DPVersion

            $Result.IsSuccess | Should -BeTrue
            $Result.Source | Should -Be 'PowerShellGallery'
            $Result.CurrentVersion.ToString() | Should -Be '1.0.0'
            $Result.LatestVersion.ToString() | Should -Be '1.1.0'
            $FixtureState.Requests.Count | Should -Be 1
            $FixtureState.Requests[0].AbsoluteUri | Should -BeExactly 'https://www.powershellgallery.com/api/v2/Packages?$filter=Id%20eq%20''DLLPickle''%20and%20IsLatestVersion'
            ([Collections.IList]$FixtureState.Requests).IsReadOnly | Should -BeTrue
            $Result.LatestVersionString | Should -Be '1.1.0'
            $Result.IsUpdateAvailable | Should -BeTrue
            $Result.IncludePrerelease | Should -BeFalse
        }
    }

    Context 'When gallery returns prerelease and IncludePrerelease is not set' {
        BeforeEach {
            Mock -CommandName Get-Module -MockWith {
                [PSCustomObject]@{ Version = [Version]'1.0.0' }
            }

            Initialize-OfflineHandler
            $FixtureState.Gallery = '<feed><entry><properties><Version>1.2.0-beta.1</Version></properties></entry></feed>'
            $FixtureState.GitHub = '[{"tag_name":"v1.1.0","draft":false,"prerelease":false}]'
        }

        It 'Ignores prerelease and falls back to GitHub stable version' {
            $Result = Test-DPVersion

            $Result.IsSuccess | Should -BeTrue
            $Result.Source | Should -Be 'GitHub'
            $Result.LatestVersionString | Should -Be '1.1.0'
            $Result.IsPrerelease | Should -BeFalse
            $Result.IncludePrerelease | Should -BeFalse
        }
    }

    Context 'When IncludePrerelease is set' {
        BeforeEach {
            Mock -CommandName Get-Module -MockWith {
                [PSCustomObject]@{ Version = [Version]'1.0.0' }
            }

            Initialize-OfflineHandler
            $FixtureState.Gallery = '<feed><entry><properties><Version>1.2.0-beta.1</Version></properties></entry></feed>'
        }

        It 'Returns the prerelease version when explicitly requested' {
            $Result = Test-DPVersion -IncludePrerelease

            $Result.IsSuccess | Should -BeTrue
            $Result.Source | Should -Be 'PowerShellGallery'
            $Result.LatestVersion.ToString() | Should -Be '1.2.0'
            $FixtureState.Requests.Count | Should -Be 1
            $FixtureState.Requests[0].AbsoluteUri | Should -BeExactly 'https://www.powershellgallery.com/api/v2/Packages?$filter=Id%20eq%20''DLLPickle''%20and%20IsAbsoluteLatestVersion'
            $Result.LatestVersionString | Should -Be '1.2.0-beta.1'
            $Result.IsPrerelease | Should -BeTrue
            $Result.IncludePrerelease | Should -BeTrue
        }
    }

    Context 'When both remote providers fail' {
        BeforeEach {
            Mock -CommandName Get-Module -MockWith {
                [PSCustomObject]@{ Version = [Version]'1.0.0' }
            }

            Initialize-OfflineHandler
        }

        It 'Writes an error and returns a failure result object' {
            $Result = Test-DPVersion -ErrorAction SilentlyContinue -ErrorVariable VersionError
            $CapturedErrorIds = @(
                foreach ($ErrorItem in $VersionError) {
                    if ($null -ne $ErrorItem -and $null -ne $ErrorItem.PSObject.Properties['FullyQualifiedErrorId']) {
                        [string]$ErrorItem.FullyQualifiedErrorId
                    }
                }
            )

            $Result.IsSuccess | Should -BeFalse
            $Result.Source | Should -Be 'Unavailable'
            $Result.CurrentVersion.ToString() | Should -Be '1.0.0'
            $Result.LatestVersion | Should -BeNullOrEmpty
            $VersionError | Should -Not -BeNullOrEmpty
            $CapturedErrorIds | Should -Contain 'DPVersionLookupFailed,Test-DPVersion'
        }
    }

    Context 'Offline transport' {
        It 'only accepts one Gallery record at a supported entry boundary and falls back without one' {
            Mock Get-Module { [PSCustomObject]@{ Version = [version]'1.0.0' } }
            Initialize-OfflineHandler
            $Invalid = @"
<entry><properties><Id>Other</Id><properties><Version>99.0.0</Version></properties></properties></entry>
<entry><properties><Listed>false</Listed><child><properties><Version>98.0.0</Version></properties></child></properties></entry>
<entry><properties><Version>97.0.0</Version></properties><content><properties><Version>96.0.0</Version></properties></content></entry>
"@
            $FixtureState.Gallery = "<feed>$Invalid<entry><content><properties><Version>2.0.0</Version></properties></content></entry></feed>"
            (Test-DPVersion).LatestVersionString | Should -BeExactly '2.0.0'
            $FixtureState.Gallery = "<feed>$Invalid</feed>"
            $FixtureState.GitHub = '[{"tag_name":"v3.0.0","draft":false,"prerelease":false}]'
            (Test-DPVersion).Source | Should -BeExactly 'GitHub'
        }

        It 'ignores lower four-part versions when the highest installation is unambiguous' {
            Mock Get-Module { $Versions }
            Initialize-OfflineHandler
            $FixtureState.Gallery = '<properties><Version>2.5.0</Version></properties>'
            $Versions = @(
                [PSCustomObject]@{ Version = [version]'1.0.0.1' }
                [PSCustomObject]@{ Version = [version]'2.4.0' }
            )
            foreach ($Order in 1, 2) {
                $Result = Test-DPVersion
                $Result.CurrentVersionString | Should -Be '2.4.0'
                $Result.IsUpdateAvailable | Should -BeTrue
                [array]::Reverse($Versions)
            }
        }

        It 'selects the newest stable release regardless of order or prerelease metadata' {
            Mock Get-Module {
                [PSCustomObject]@{ Version = [version]'1.0.0' }
                [PSCustomObject]@{ Version = [version]'2.0.0' }
            }
            Initialize-OfflineHandler
            $Records = @(
                '{"tag_name":"v2.1.0","draft":false,"prerelease":false}'
                '{"tag_name":"v2.10.0+build-tag","draft":false,"prerelease":false}'
                '{"tag_name":"v3.0.0","draft":false,"prerelease":true}'
                '{"tag_name":"v4.0.0-rc.1","draft":false,"prerelease":false}'
                '{"tag_name":"v5.0.0","draft":true,"prerelease":false}'
                '{"tag_name":"v6.0.0","draft":"false","prerelease":false}'
                '{"tag_name":"invalid"}'
            )
            foreach ($Order in 1, 2) {
                $FixtureState.GitHub = '[' + ($Records -join ',') + ']'
                $Result = Test-DPVersion
                $Result.CurrentVersion.ToString() | Should -Be '2.0.0'
                $Result.LatestVersionString | Should -BeExactly '2.10.0+build-tag'
                [array]::Reverse($Records)
            }
        }

        It 'compares the highest eligible Gallery entry with a same-core installed prerelease' {
            Mock Get-Module {
                foreach ($Label in 'rc.2', 'rc.10') {
                    [PSCustomObject]@{ Version = [version]'2.0.0'; PrivateData = @{ PSData = @{ Prerelease = $Label } } }
                }
            }
            Initialize-OfflineHandler
            $FixtureState.Gallery = @"
<feed xmlns:d="urn:sample">
  <entry><properties><d:Version>1.0.0</d:Version></properties></entry>
  <entry><properties><d:Version>2.0.0</d:Version><d:IsPrerelease>false</d:IsPrerelease></properties></entry>
  <entry><properties><d:Version>3.0.0</d:Version><d:IsPrerelease>true</d:IsPrerelease></properties></entry>
  <entry><properties><d:Version>4.0.0</d:Version><d:IsPrerelease>maybe</d:IsPrerelease></properties></entry>
</feed>
"@
            $Result = Test-DPVersion
            $Result.CurrentVersionString | Should -BeExactly '2.0.0-rc.10'
            $Result.LatestVersionString | Should -Be '2.0.0'
            $Result.IsUpdateAvailable | Should -BeTrue
            $FixtureState.Requests.Count | Should -Be 1
        }

        It 'ignores unlisted, unrelated and malformed Gallery records' {
            Mock Get-Module { [PSCustomObject]@{ Version = [version]'2.0.0' } }
            Initialize-OfflineHandler
            $FixtureState.Gallery = @"
<feed>
  <entry><properties><Version>3.0.0</Version><Id>AnotherModule</Id></properties></entry>
  <entry><properties><Version>4.0.0</Version><Listed>false</Listed></properties></entry>
  <entry><properties><Version>5.0.0</Version><Version>6.0.0</Version></properties></entry>
  <entry><properties><Version>7.0.0<bad/></Version></properties></entry>
  <entry><properties><Version>2.0.0+build</Version><Id>DLLPickle</Id></properties></entry>
  <entry><properties><Version>2.0.0-rc.10</Version></properties></entry>
</feed>
"@
            $Result = Test-DPVersion -IncludePrerelease
            $Result.LatestVersionString | Should -BeExactly '2.0.0+build'
            $Result.IsUpdateAvailable | Should -BeFalse
        }

        It 'rejects oversized, unsafe or slowly streaming Gallery content (<Case>)' -ForEach @(
            @{ Case = 'oversized'; Body = (' ' * 1MB) + '<properties><Version>9.0.0</Version></properties>' }
            @{ Case = 'DTD'; Body = '<!DOCTYPE properties [<!ENTITY v "9.0.0">]><properties><Version>&v;</Version></properties>' }
            @{ Case = 'drip'; Body = 'drip' }
        ) {
            Mock Get-Module { [PSCustomObject]@{ Version = [version]'1.0.0' } }
            Initialize-OfflineHandler
            $FixtureState.Gallery = $Body
            $FixtureState.GitHub = '[{"tag_name":"v2.0.0","draft":false,"prerelease":false}]'
            $Clock = [Diagnostics.Stopwatch]::StartNew()
            $Result = Test-DPVersion
            $Clock.Elapsed.TotalSeconds | Should -BeLessThan 10
            $Result.Source | Should -BeExactly 'GitHub'
            if ($Case -eq 'drip') { $FixtureState.Writes | Should -BeGreaterThan 1 }
        }

        It 'bounds a stalled Gallery request and uses the GitHub fallback' {
            Mock Get-Module { [PSCustomObject]@{ Version = [version]'1.0.0' } }
            Initialize-OfflineHandler
            $FixtureState.Writes | Should -Be 0
            $FixtureState.Cancelled | Should -BeFalse
            $FixtureState.Gallery = 'stall'
            $FixtureState.GitHub = '[{"tag_name":"v2.0.0","draft":false,"prerelease":false}]'
            $Clock = [Diagnostics.Stopwatch]::StartNew()
            $Result = Test-DPVersion -ErrorAction SilentlyContinue
            $Clock.Elapsed.TotalSeconds | Should -BeLessThan 10
            $FixtureState.Cancelled | Should -BeTrue
            $FixtureState.Requests.Host | Should -Be @('www.powershellgallery.com', 'api.github.com')
            $FixtureState.Requests[1].AbsoluteUri | Should -BeExactly 'https://api.github.com/repos/SamErde/DLLPickle/releases?per_page=100'
            $Result.LatestVersionString | Should -BeExactly '2.0.0'
        }
    }

    Context 'Help metadata' {
        It 'Includes comment-based help sections' {
            $Help = Get-Help -Name Test-DPVersion -Full

            $Help.Synopsis | Should -Not -BeNullOrEmpty
            $Help.Description.Text | Should -Not -BeNullOrEmpty
            $Help.Examples.Example | Should -Not -BeNullOrEmpty
        }
    }
}
