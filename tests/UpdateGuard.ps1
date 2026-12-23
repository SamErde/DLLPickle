function Enable-BlockedUpdateProxy {
    $Proxy = [Net.WebProxy]::new([uri]'dpblocked://127.0.0.1:1')
    [Net.Http.HttpClient]::DefaultProxy = $Proxy
    Assert-BlockedUpdateProxy
}

function Assert-BlockedUpdateProxy {
    $Proxy = [Net.Http.HttpClient]::DefaultProxy
    foreach ($Target in [uri[]]@('https://www.powershellgallery.com/', 'https://api.github.com/')) {
        if ($Proxy -isnot [Net.WebProxy] -or $Proxy.IsBypassed($Target) -or
            $Proxy.GetProxy($Target).AbsoluteUri -cne 'dpblocked://127.0.0.1:1/') {
            throw "Offline proxy does not block $Target"
        }
    }
}

# Dot-source only in the disposable test child. No production override or endpoint.
function Initialize-UpdateFixture {
    param([string]$Directory, [switch]$Simulate)

    Enable-BlockedUpdateProxy
    if (![IO.Path]::IsPathFullyQualified($Directory)) { throw 'Expected an absolute fixture directory' }
    # Match native ApplicationData separators for provider-qualified Join-Path on Windows.
    if ($IsWindows) { $Directory = [IO.Path]::GetFullPath($Directory) }
    $env:XDG_CONFIG_HOME = $Directory
    $script:FixtureDirectory = $Directory
    $script:FixtureAttempts = 0
    $script:FixtureSimulate = $Simulate.IsPresent
    if ($Simulate) { $script:FixtureState = [DLLPickle.Tests.UpdateFixtureState]::new() }
    Set-Alias -Scope Script Get-DPApplicationData Get-FixtureApplicationData
    Set-Alias -Scope Script New-DPUpdateHttpHandler Get-FixtureUpdateHandler
}

function Get-FixtureApplicationData {
    $script:FixtureDirectory
}

function Get-FixtureUpdateHandler {
    $script:FixtureAttempts++
    if (!$script:FixtureSimulate) { throw 'Update transport forbidden' }
    [DLLPickle.Tests.UpdateFixtureHandler]::new($script:FixtureState)
}

function Assert-UpdateFixture {
    param([string]$Manifest, [bool]$Enabled = $false)

    Assert-BlockedUpdateProxy
    $Module = Get-Module DLLPickle
    if (!$Module -or $Module.ModuleBase -ne (Split-Path $Manifest) -or $script:FixtureAttempts) {
        throw 'Unexpected module or premature update attempt'
    }
    $File = Join-Path $script:FixtureDirectory 'DLLPickle/config.json'
    if (![IO.File]::Exists($File)) { throw 'Missing fixture preferences' }
    & $Module {
        param($Directory)
        if ((Get-Command Get-DPApplicationData).ResolvedCommand.Name -ne 'Get-FixtureApplicationData' -or
            (Get-DPApplicationData) -ne $Directory -or
            (Get-Command New-DPUpdateHttpHandler).ResolvedCommand.Name -ne 'Get-FixtureUpdateHandler') {
            throw 'Fixture aliases are not visible to DLLPickle'
        }
    } $script:FixtureDirectory
    if ($script:FixtureSimulate) {
        $Handler = & $Module { New-DPUpdateHttpHandler }
        if ($Handler -isnot [DLLPickle.Tests.UpdateFixtureHandler]) { throw 'Unexpected update handler' }
        $Handler.Dispose()
    } else {
        try { & $Module { New-DPUpdateHttpHandler } } catch {
            if ($_.Exception.Message -ne 'Update transport forbidden') { throw }
        }
    }
    if ($script:FixtureAttempts -ne 1) { throw 'Update guard was not exercised exactly once' }
    $script:FixtureAttempts = 0
    $Preferences = DLLPickle\Get-DPConfig -ErrorAction Stop
    if ($Preferences.CheckForUpdates -ne $Enabled -or $Preferences.ShowLogo -or $Preferences.SkipLibraries.Count) {
        throw 'Unexpected fixture preferences'
    }
    Assert-BlockedUpdateProxy
}
