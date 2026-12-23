function New-DPUpdateHttpHandler {
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Only constructs an in-memory HTTP handler. No request is sent here.')]
    [CmdletBinding()]
    [OutputType([Net.Http.HttpClientHandler])]
    param()

    $Handler = [Net.Http.HttpClientHandler]::new()
    $Handler.AllowAutoRedirect = $false
    $Handler.UseCookies = $false
    $Handler
}

function Test-DPVersion {
    <#
    .SYNOPSIS
    Checks whether a newer DLLPickle module version is available.

    .DESCRIPTION
    Gets the highest DLLPickle version installed locally and compares it with the latest available remote version.
    The function checks PowerShell Gallery first and falls back to GitHub releases when needed.

    By default, prerelease versions are ignored. Use IncludePrerelease to consider prerelease versions.

    .PARAMETER IncludePrerelease
    Includes prerelease versions when evaluating source repositories.

    .OUTPUTS
    PSCustomObject
    Returns a stable result object with module/version metadata and update status.

    .EXAMPLE
    Test-DPVersion

    Checks for updates using stable versions only.

    .EXAMPLE
    Test-DPVersion -IncludePrerelease -Verbose

    Checks for updates and allows prerelease versions while emitting verbose diagnostics.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [switch]$IncludePrerelease
    )

    begin {
        $ModuleName = 'DLLPickle'
        $CheckedAtUtc = [System.DateTime]::UtcNow

        function Get-DPReleaseResponse {
            param([uri]$Uri)
            $Timeout = [TimeSpan]::FromSeconds(3)
            $Limit = 1MB
            $Client = [Net.Http.HttpClient]::new((New-DPUpdateHttpHandler))
            $Deadline = [Threading.CancellationTokenSource]::new($Timeout)
            $Response = $null
            try {
                $Client.MaxResponseContentBufferSize = $Limit
                $Client.DefaultRequestHeaders.UserAgent.ParseAdd('DLLPickle-VersionCheck')
                $Read = $Client.GetAsync($Uri, [Net.Http.HttpCompletionOption]::ResponseContentRead, $Deadline.Token)
                $Response = $Read.WaitAsync($Deadline.Token).GetAwaiter().GetResult()
                $null = $Response.EnsureSuccessStatusCode()
                $Response.Content.ReadAsStringAsync($Deadline.Token).GetAwaiter().GetResult()
            } finally {
                if ($Response) { $Response.Dispose() }
                $Client.Dispose()
                $Deadline.Dispose()
            }
        }

        function Get-DPNormalizedVersionInfo {
            [CmdletBinding()]
            param(
                [Parameter()]
                [AllowNull()]
                [AllowEmptyString()]
                [string]$VersionString,

                [Parameter()]
                [switch]$AllowPrerelease,

                [switch]$MarkedPrerelease
            )

            if ([string]::IsNullOrWhiteSpace($VersionString)) {
                return $null
            }

            $Normalized = $VersionString.Trim() -replace '^[vV]', ''
            if ($Normalized -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+(?:[-+]|$)') { return }
            $Semantic = $null
            if (-not [semver]::TryParse($Normalized, [ref]$Semantic)) { return }
            $Preview = $MarkedPrerelease -or $Semantic.PreReleaseLabel
            if ($Preview -and -not $AllowPrerelease) { return }
            [PSCustomObject]@{
                ParsedVersion     = [version]::new($Semantic.Major, $Semantic.Minor, $Semantic.Patch)
                Semantic          = $Semantic
                NormalizedVersion = $Normalized
                IsPrerelease      = $Preview
            }
        }

        function New-DPVersionCheckResult {
            [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'This helper only creates and returns an in-memory object and does not change system state.')]
            [CmdletBinding()]
            param(
                [Parameter(Mandatory)]
                [bool]$IsSuccess,

                [Parameter()]
                [AllowNull()]
                [System.Version]$CurrentVersion,

                [Parameter()]
                [AllowNull()]
                [System.Version]$LatestVersion,

                [Parameter()]
                [AllowNull()]
                [string]$LatestVersionString,

                [Parameter()]
                [AllowNull()]
                [string]$Source,

                [Parameter()]
                [bool]$IsPrerelease,

                [Parameter(Mandatory)]
                [string]$Message,

                [Parameter()]
                [AllowNull()]
                [string]$Recommendation
            )

            $IsUpdateAvailable = $false
            if ($null -ne $CurrentVersion -and $null -ne $LatestVersion) {
                $IsUpdateAvailable = $Best.Semantic -gt $Installed.Semantic
            }

            return [PSCustomObject]@{
                PSTypeName           = 'DLLPickle.VersionCheckResult'
                ModuleName           = $ModuleName
                IsSuccess            = $IsSuccess
                CheckedAtUtc         = $CheckedAtUtc
                CurrentVersion       = $CurrentVersion
                CurrentVersionString = $Installed.NormalizedVersion
                LatestVersion        = $LatestVersion
                LatestVersionString  = $LatestVersionString
                Source               = $Source
                IncludePrerelease    = [bool]$IncludePrerelease
                IsPrerelease         = $IsPrerelease
                IsUpdateAvailable    = $IsUpdateAvailable
                Message              = $Message
                Recommendation       = $Recommendation
            }
        }
    }

    process {
        $Installed = $null
        # Resolve the highest numeric core before interpreting prerelease metadata.
        # Older non-semantic installations cannot make that comparison ambiguous.
        $Discoverable = Get-Module -Name $ModuleName -ListAvailable -ErrorAction Stop |
            Sort-Object -Property Version -Descending
        $HighestCore = $null
        foreach ($Local in $Discoverable) {
            $Number = [version]$Local.Version
            $Core = [version]::new($Number.Major, $Number.Minor, [Math]::Max(0, $Number.Build))
            if ($null -eq $HighestCore) { $HighestCore = $Core }
            if ($Core -lt $HighestCore) { break }
            if ($Number.Revision -gt 0) { throw 'Cannot compare a four-part installation with a semantic release.' }
            $Label = $Local.PrivateData.PSData.Prerelease
            $Text = $Core.ToString()
            if ($Label) { $Text += "-$Label" }
            $VersionInfo = Get-DPNormalizedVersionInfo $Text -AllowPrerelease
            if (!$VersionInfo) { throw 'Invalid DLLPickle installation version.' }
            if (!$Installed -or $VersionInfo.Semantic -gt $Installed.Semantic) {
                $Installed = $VersionInfo
            }
        }
        if (-not $Installed) {
            $ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
                [System.IO.FileNotFoundException]::new("$ModuleName module not found in PSModulePath."),
                'DPModuleNotFound',
                [System.Management.Automation.ErrorCategory]::ObjectNotFound,
                $ModuleName
            )
            $PSCmdlet.WriteError($ErrorRecord)

            return New-DPVersionCheckResult -IsSuccess $false -CurrentVersion $null -LatestVersion $null -LatestVersionString $null -Source 'Local' -IsPrerelease $false -Message "$ModuleName is not installed locally." -Recommendation "Install-Module $ModuleName"
        }

        $CurrentVersion = $Installed.ParsedVersion
        $LatestVersion = $null
        $LatestVersionString = $null
        $Source = $null
        $IsPrerelease = $false
        $GalleryError = $null
        $GithubError = $null

        Write-Verbose 'Checking PowerShell Gallery for updates.'
        try {
            $Filter = if ($IncludePrerelease) { 'IsAbsoluteLatestVersion' } else { 'IsLatestVersion' }
            $GalleryUri = "https://www.powershellgallery.com/api/v2/Packages?`$filter=Id eq '$ModuleName' and $Filter"
            $Xml = [Xml.XmlDocument]::new()
            $Xml.XmlResolver = $null
            $Options = [Xml.XmlReaderSettings]::new()
            $Options.DtdProcessing = 'Prohibit'
            $Options.XmlResolver = $null
            $Options.MaxCharactersInDocument = 1MB
            $Reader = [Xml.XmlReader]::Create([IO.StringReader]::new((Get-DPReleaseResponse $GalleryUri)), $Options)
            try { $Xml.Load($Reader) } finally { $Reader.Dispose() }
            $Best = $null
            # A properties node nested in another record is never a release.
            $Records = $Xml.SelectNodes("/*[local-name()='properties' or local-name()='entry'] | /*[local-name()='feed']/*[local-name()='entry']")
            foreach ($Record in $Records) {
                $Nodes = $Record.SelectNodes("self::*[local-name()='properties'] | *[local-name()='properties'] | *[local-name()='content']/*[local-name()='properties']")
                if ($Nodes.Count -ne 1) { continue }
                $Properties = $Nodes[0]
                $Fields = @{}
                $Invalid = $false
                foreach ($Field in $Properties.ChildNodes) {
                    $Key = $Field.LocalName
                    if ($Key -notin 'Id', 'Listed', 'Version', 'IsPrerelease') { continue }
                    if ($Fields.ContainsKey($Key) -or $Field.SelectSingleNode('*')) {
                        $Invalid = $true
                        break
                    }
                    $Fields[$Key] = $Field.InnerText
                }
                if ($Invalid -or ($Fields.ContainsKey('Id') -and $Fields.Id -ne $ModuleName) -or
                    ($Fields.ContainsKey('Listed') -and $Fields.Listed -ne 'true')) { continue }
                $VersionText = $Fields.Version
                $Marked = $false
                if ($Fields.ContainsKey('IsPrerelease') -and ![bool]::TryParse($Fields.IsPrerelease, [ref]$Marked)) { continue }
                $Candidate = Get-DPNormalizedVersionInfo $VersionText -AllowPrerelease:$IncludePrerelease -MarkedPrerelease:$Marked
                if ($Candidate -and (!$Best -or $Candidate.Semantic -gt $Best.Semantic)) {
                    $Best = $Candidate
                }
            }
            if ($Best) {
                $LatestVersion = $Best.ParsedVersion
                $LatestVersionString = $Best.NormalizedVersion
                $IsPrerelease = $Best.IsPrerelease
                $Source = 'PowerShellGallery'
            }
        } catch {
            $GalleryError = $_
            Write-Verbose "PowerShell Gallery check failed: $($_.Exception.Message)"
        }

        if ($null -eq $LatestVersion) {
            Write-Verbose 'Checking GitHub releases for updates.'
            try {
                $GithubUri = 'https://api.github.com/repos/SamErde/DLLPickle/releases?per_page=100'
                $Releases = Get-DPReleaseResponse $GithubUri | ConvertFrom-Json -Depth 16 -NoEnumerate -ErrorAction Stop
                if ($Releases -isnot [array]) { throw 'Invalid releases response.' }
                $Best = $null
                foreach ($Release in $Releases) {
                    if ($Release.draft -isnot [bool] -or $Release.draft -or
                        $Release.prerelease -isnot [bool] -or $Release.tag_name -isnot [string]) {
                        continue
                    }
                    $Candidate = Get-DPNormalizedVersionInfo $Release.tag_name -AllowPrerelease:$IncludePrerelease -MarkedPrerelease:$Release.prerelease
                    if ($Candidate -and (!$Best -or $Candidate.Semantic -gt $Best.Semantic)) {
                        $Best = $Candidate
                    }
                }
                if ($Best) {
                    $LatestVersion = $Best.ParsedVersion
                    $LatestVersionString = $Best.NormalizedVersion
                    $IsPrerelease = $Best.IsPrerelease
                    $Source = 'GitHub'
                }
            } catch {
                $GithubError = $_
                Write-Verbose "GitHub check failed: $($_.Exception.Message)"
            }
        }

        if ($null -eq $LatestVersion) {
            $ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new('Unable to resolve a remote version from PowerShell Gallery or GitHub.'),
                'DPVersionLookupFailed',
                [System.Management.Automation.ErrorCategory]::ConnectionError,
                $ModuleName
            )
            $PSCmdlet.WriteError($ErrorRecord)

            if ($null -ne $GalleryError) {
                Write-Verbose "PowerShell Gallery failure details: $($GalleryError.Exception.Message)"
            }
            if ($null -ne $GithubError) {
                Write-Verbose "GitHub failure details: $($GithubError.Exception.Message)"
            }

            return New-DPVersionCheckResult -IsSuccess $false -CurrentVersion $CurrentVersion -LatestVersion $null -LatestVersionString $null -Source 'Unavailable' -IsPrerelease $false -Message 'Unable to determine latest remote version.' -Recommendation 'Verify internet connectivity and upstream API availability.'
        }

        $Message = if ($Best.Semantic -gt $Installed.Semantic) {
            "Update available. Highest discoverable installed version is $($Installed.NormalizedVersion) and latest version is $LatestVersionString."
        } else {
            "No newer release found than the highest discoverable installed version $($Installed.NormalizedVersion)."
        }

        $Recommendation = if ($Best.Semantic -gt $Installed.Semantic) {
            "Update-Module $ModuleName"
        } else {
            $null
        }

        return New-DPVersionCheckResult -IsSuccess $true -CurrentVersion $CurrentVersion -LatestVersion $LatestVersion -LatestVersionString $LatestVersionString -Source $Source -IsPrerelease $IsPrerelease -Message $Message -Recommendation $Recommendation
    }
}
