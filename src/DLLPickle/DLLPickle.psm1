# This PSM1 is for local testing and development use only.

# Dot-source the parent import for local development variables.
# . $PSScriptRoot\Imports.ps1

# Discover all PS1 file(s) in Public and Private paths.
$ItemSplat = @{
    Filter      = '*.ps1'
    Recurse     = $true
    ErrorAction = 'Stop'
}
try {
    $Public = @(Get-ChildItem -Path "$PSScriptRoot\Public" @ItemSplat)
    $Private = @(Get-ChildItem -Path "$PSScriptRoot\Private" @ItemSplat)
    #$Classes = @(Get-ChildItem -Path "$PSScriptRoot\Classes" @itemSplat)
} catch {
    Write-Error $_
    throw 'Unable to get get file information from Public/Private/Classes src.'
}

# Dot-source all .ps1 file(s) found.
foreach ($File in @($Public + $Private)) {
    try {
        . $File.FullName
    } catch {
        throw ('Unable to dot source {0}' -f $File.FullName)
    }
}

# Export all public functions.
Export-ModuleMember -Function $Public.Basename

try {
    $Settings = Get-DPConfig -ErrorAction Stop
} catch {
    $Settings = $null
    Write-Warning "$($_.Exception.Message) Skipping the update check. Repair the file or use Set-DPConfig -Reset."
}

# Check for updates unless the user has disabled update checks in their configuration.
if ($Settings -and $Settings.CheckForUpdates) {
    $DPVersionInfo = Test-DPVersion -ErrorAction SilentlyContinue
    if ($DPVersionInfo -and $DPVersionInfo.IsSuccess -and $DPVersionInfo.IsUpdateAvailable) {
        Write-Warning ('A new version of DLLPickle is available: {0}' -f $DPVersionInfo.LatestVersion)
    }
}
