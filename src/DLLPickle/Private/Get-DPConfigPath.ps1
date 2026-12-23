function Get-DPApplicationData {
    [Environment]::GetFolderPath('ApplicationData', 'DoNotVerify')
}

function Get-DPConfigPath {
    param([switch]$LegacyMacOS)

    # Build literal paths without resolving them or creating any directories.
    $PSDefaultParameterValues = @{ Disabled = $true }
    $ErrorActionPreference = 'Stop'
    $HasOverride = [IO.Path]::IsPathFullyQualified([string]$env:XDG_CONFIG_HOME)
    if ($IsWindows -or $LegacyMacOS) {
        $Root = Get-DPApplicationData
        if (-not [IO.Path]::IsPathFullyQualified([string]$Root)) {
            throw 'Cannot determine an absolute ApplicationData directory for configuration.'
        }
    } elseif ($HasOverride) {
        $Root = $env:XDG_CONFIG_HOME
    } else {
        $ProfileRoot = $env:HOME
        if (-not [IO.Path]::IsPathFullyQualified([string]$ProfileRoot)) {
            $ProfileRoot = [Environment]::GetFolderPath('UserProfile', 'DoNotVerify')
        }
        if (-not [IO.Path]::IsPathFullyQualified([string]$ProfileRoot)) {
            throw 'Cannot determine an absolute home directory for configuration.'
        }
        $Root = [IO.Path]::Combine($ProfileRoot, '.config')
    }

    # Even -LiteralPath can interpret a Unix backslash as a directory separator.
    if (-not $IsWindows -and $Root.Contains('\')) {
        throw 'The Unix configuration directory cannot contain a backslash. Use an absolute XDG_CONFIG_HOME without backslashes.'
    }
    # A literal :: in a Unix name can select a provider. Keep returned paths native for .NET.
    $Directory = (Join-Path -Path "FileSystem::$Root" -ChildPath 'DLLPickle') -replace '^FileSystem::', ''
    [PSCustomObject]@{
        Directory   = $Directory
        File        = [IO.Path]::Combine($Directory, 'config.json')
        CheckLegacy = $IsMacOS -and -not $HasOverride -and -not $LegacyMacOS
    }
}
