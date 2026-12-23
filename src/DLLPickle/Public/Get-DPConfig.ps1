function Get-DPConfig {
    <#
    .SYNOPSIS
    Gets the current DLLPickle configuration.

    .DESCRIPTION
    Reads DLLPickle/config.json under roaming ApplicationData on Windows. On Linux and macOS
    the base is an absolute XDG_CONFIG_HOME or, if unset, empty or relative, $HOME/.config.
    Only on macOS without a valid override, a missing primary file falls back to
    ~/Library/Application Support/DLLPickle/config.json. Reading never migrates preferences.
    Missing, unreadable or invalid configuration returns default values.
    CheckForUpdates defaults to false, ShowLogo to true and SkipLibraries to an empty list.
    Reading preferences never checks for updates. A valid saved true remains enabled.
    The JSON root must be an object. Non-null CheckForUpdates and ShowLogo values must be booleans;
    non-null SkipLibraries must be an array of strings. Missing or null settings use defaults. Unknown settings are ignored.
    Setting names are case-insensitive; repeated recognized settings are rejected. Comments and trailing commas
    are accepted, with JSON nesting limited to 64 levels.

    Read and validation failures report DPConfigReadFailed before returning defaults.
    Use -ErrorAction Stop to terminate instead. A missing file returns defaults without an error.

    .OUTPUTS
    PSCustomObject
    Returns a configuration object with boolean CheckForUpdates and ShowLogo properties and a string array SkipLibraries.

    .EXAMPLE
    Get-DPConfig

    Returns the current configuration values.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    process {
        $ConfigFile = 'DLLPickle/config.json'
        try {
            $Paths = Get-DPConfigPath
            $ConfigFile = $Paths.File
            return [PSCustomObject](Read-DPConfigFile -LiteralPath $ConfigFile -CheckLegacy:$Paths.CheckLegacy)
        } catch {
            $ConfigFile = $_.Exception.Data['DPConfigPath'] ?? $ConfigFile
            $ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new("Failed to load configuration from '$ConfigFile'.", $_.Exception),
                'DPConfigReadFailed',
                [System.Management.Automation.ErrorCategory]::InvalidData,
                $ConfigFile
            )
            $PSCmdlet.WriteError($ErrorRecord)
            return [PSCustomObject](Get-DPDefaultConfig)
        }
    }
}
