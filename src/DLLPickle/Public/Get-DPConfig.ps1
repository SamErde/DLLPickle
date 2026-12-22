function Get-DPConfig {
    <#
    .SYNOPSIS
    Gets the current DLLPickle configuration.

    .DESCRIPTION
    Reads the DLLPickle configuration from the current user's Application Data folder. If the configuration file does
    not exist, cannot be read, or contains invalid JSON or invalid setting types, default configuration values are returned.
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
        $AppData = [System.Environment]::GetFolderPath(
            [System.Environment+SpecialFolder]::ApplicationData,
            [System.Environment+SpecialFolderOption]::DoNotVerify
        )
        $ConfigDir = Join-Path -Path $AppData -ChildPath 'DLLPickle'
        $ConfigFile = Join-Path -Path $ConfigDir -ChildPath 'config.json'

        try {
            return [PSCustomObject](Read-DPConfigFile -LiteralPath $ConfigFile)
        } catch {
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
