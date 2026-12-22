function Get-DPConfigPath {
    # Build literal paths without resolving them or creating any directories.
    $PSDefaultParameterValues = @{ Disabled = $true }
    $ErrorActionPreference = 'Stop'
    $LegacyFile = $null
    $HasOverride = [IO.Path]::IsPathFullyQualified([string]$env:XDG_CONFIG_HOME)
    if ($IsWindows) {
        $Root = [Environment]::GetFolderPath('ApplicationData', 'DoNotVerify')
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
    if ($IsMacOS -and -not $HasOverride) {
        $AppData = [Environment]::GetFolderPath('ApplicationData', 'DoNotVerify')
        if ($AppData.Contains('\')) {
            throw 'The legacy Application Support path contains a backslash. Specify an absolute XDG_CONFIG_HOME.'
        }
        $LegacyDir = (Join-Path -Path "FileSystem::$AppData" -ChildPath 'DLLPickle') -replace '^FileSystem::', ''
        $LegacyFile = [IO.Path]::Combine($LegacyDir, 'config.json')
    }
    # A literal :: in a Unix name can select a provider. Keep returned paths native for .NET.
    $Directory = (Join-Path -Path "FileSystem::$Root" -ChildPath 'DLLPickle') -replace '^FileSystem::', ''
    [PSCustomObject]@{
        Directory  = $Directory
        File       = [IO.Path]::Combine($Directory, 'config.json')
        LegacyFile = $LegacyFile
    }
}
