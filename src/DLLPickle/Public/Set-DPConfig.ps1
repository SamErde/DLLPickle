function Set-DPConfig {
    <#
    .SYNOPSIS
    Sets DLLPickle configuration options.

    .DESCRIPTION
    Saves DLLPickle/config.json under roaming ApplicationData on Windows. On Linux and macOS
    the base is an absolute XDG_CONFIG_HOME or, if unset, empty or relative, $HOME/.config.
    Missing Unix directories are created with mode 0700. Existing permissions are unchanged.
    On macOS without a valid override, a partial update uses ~/Library/Application Support/DLLPickle/config.json
    if the primary file is missing. It writes only the new path. An absolute override isolates the profile.
    Supply at least one preference or -Reset. A partial update preserves other preferences and
    unknown JSON values. It stops if the existing file cannot be read or validated.
    A missing file starts with factory defaults. Use -Reset to replace damaged preferences.
    Saves use a temporary file in the same directory and refuse to replace a symbolic link.
    Use a trusted per-user location. Other users must not be able to change the directory or its paths.
    On Windows the setter checks discretionary access rules only. Do not use it to replace a file
    with managed audit rules. Explicit audit rules can be lost.
    Windows creates the temporary file with access restricted to the current user.
    Windows replacement requires matching owner, group and access rules, no named streams and
    only Normal or Archive attributes. Back up the file with its metadata before moving it aside.
    Linux replacements require GNU cp at /usr/bin/cp or /bin/cp to preserve permissions and ownership.
    Preserving extended Linux access rules requires ACL-enabled GNU cp and filesystem support.
    The setter does not independently verify individual Linux ACL entries.
    On macOS the setter stops if it detects extended access rules on either file or cannot
    retain the owner, group and mode during replacement.

    Use -WhatIf to preview the operation. Previewing or declining confirmation saves nothing
    and returns no configuration. A successful write is silent unless you request output.

    .PARAMETER CheckForUpdates
    Check at the first approved preload with checks enabled per module instance.
    Import and configuration commands never check. A failed lookup counts as the attempt.
    The factory default is $false. Omitting this parameter during an update retains the saved value.

    .PARAMETER ShowLogo
    Show or hide the DLLPickle logo during execution.
    The factory default is $true. Omitting this parameter during an update retains the saved value.

    .PARAMETER SkipLibraries
    Literal DLL filenames to exclude from preload. Paths, wildcards and blank entries are invalid.
    The first spelling of each name wins, ignoring case. Supply @() to clear all exclusions.
    Existing blank, path or wildcard entries remain readable but cannot exclude matching DLLs.

    .PARAMETER Reset
    Start with factory defaults, then apply any bound preferences. This replaces the entire file,
    including unknown settings. For a full reset, omit preference arguments and check that
    $PSDefaultParameterValues does not supply them. On Linux, replacing an unreadable file may fail.
    First restore read access or move the old file to a secure backup location before retrying.

    .PARAMETER PassThru
    Returns one configuration object after a successful write.

    .EXAMPLE
    Set-DPConfig -CheckForUpdates $false -ErrorAction Stop

    Disables automatic update checks while preserving other configuration settings.

    .EXAMPLE
    Set-DPConfig -SkipLibraries @('DLLPickle1.dll', 'DLLPickle2.dll')

    Sets the list of libraries to skip during import operations.

    .EXAMPLE
    Set-DPConfig -Reset

    Resets all configuration to defaults.

    .EXAMPLE
    Set-DPConfig -ShowLogo $false -PassThru

    Disables the DLLPickle logo and returns the updated configuration object.

    .EXAMPLE
    Set-DPConfig -Reset -ShowLogo $false -CheckForUpdates $true

    Resets preferences, disables the logo and enables automatic update checks.

    .EXAMPLE
    Set-DPConfig -SkipLibraries @() -WhatIf

    Previews clearing exclusions without writing the file.

    .OUTPUTS
    PSCustomObject
    When the -PassThru parameter is specified, returns a configuration object with properties:
    - CheckForUpdates [bool]
    - ShowLogo [bool]
    - SkipLibraries [string[]]

    .NOTES
    The function follows XDG standard conventions or standard Windows locations for application data files.
    #>
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = 'Low'
    )]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(
            HelpMessage = 'Enable or disable automatic check for updates.'
        )]
        [bool]$CheckForUpdates,

        [Parameter(
            HelpMessage = 'Show or hide the DLLPickle logo during execution.'
        )]
        [bool]$ShowLogo,

        [Parameter(
            HelpMessage = 'List of library (DLL) filenames to skip during Import-DPLibrary.'
        )]
        [ValidateNotNull()]
        [string[]]$SkipLibraries,

        [Parameter(
            HelpMessage = 'Reset configuration to module defaults.'
        )]
        [switch]$Reset,

        [Parameter(
            HelpMessage = 'Return the updated configuration object.'
        )]
        [switch]$PassThru
    )

    process {
        if (-not $Reset -and
            -not $PSBoundParameters.ContainsKey('CheckForUpdates') -and
            -not $PSBoundParameters.ContainsKey('ShowLogo') -and
            -not $PSBoundParameters.ContainsKey('SkipLibraries')) {
            throw 'Supply at least one preference or use -Reset to restore defaults.'
        }

        $Paths = Get-DPConfigPath
        $ConfigDir = $Paths.Directory
        $ConfigFile = $Paths.File

        if ($PSBoundParameters.ContainsKey('SkipLibraries')) {
            $Seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $SkipLibraries = [string[]]@(
                foreach ($Library in $SkipLibraries) {
                    if ($Library -notmatch '\A(?![.\s]*\.dll\z)[^\\/:*?"<>|\[\]\x00-\x1f]+\.dll\z') {
                        throw "SkipLibraries requires literal DLL filenames without paths or wildcards. Invalid entry '$Library'."
                    }
                    if ($Seen.Add($Library)) {
                        $Library
                    }
                }
            )
        }

        $Action = if ($Reset) { 'Reset configuration and apply supplied preferences' } else { 'Update configuration' }
        if (-not $PSCmdlet.ShouldProcess($ConfigFile, $Action)) {
            return
        }

        # Read after approval so edits made while waiting for confirmation are included.
        $UnknownProperties = [System.Collections.Generic.List[string]]::new()
        if ($Reset) {
            $CurrentSettings = Get-DPDefaultConfig
        } else {
            try {
                $CurrentSettings = Read-DPConfigFile -LiteralPath $ConfigFile -CheckLegacy:$Paths.CheckLegacy -UnknownProperties $UnknownProperties
            } catch {
                $ConfigFile = $_.Exception.Data['DPConfigPath'] ?? $ConfigFile
                $ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new(
                        "Failed to load configuration from '$ConfigFile'.",
                        $_.Exception
                    ),
                    'DPConfigReadFailed',
                    [System.Management.Automation.ErrorCategory]::InvalidData,
                    $ConfigFile
                )
                $PSCmdlet.ThrowTerminatingError($ErrorRecord)
            }
        }

        # Update only the values provided by the user
        if ($PSBoundParameters.ContainsKey('CheckForUpdates')) {
            $CurrentSettings.CheckForUpdates = $CheckForUpdates
        }
        if ($PSBoundParameters.ContainsKey('ShowLogo')) {
            $CurrentSettings.ShowLogo = $ShowLogo
        }
        if ($PSBoundParameters.ContainsKey('SkipLibraries')) {
            $CurrentSettings.SkipLibraries = $SkipLibraries
        }

        # Create the configuration directory if it doesn't exist
        if (-not (Test-Path -LiteralPath "FileSystem::$ConfigDir" -PathType Container)) {
            Write-Verbose "Creating configuration directory at '$ConfigDir'."
            try {
                if ($IsWindows) {
                    $null = [IO.Directory]::CreateDirectory($ConfigDir)
                } else {
                    # The Unix creation mode applies only to the leaf. Create each missing level privately.
                    $Mode = [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::UserExecute
                    $Missing = [Collections.Generic.Stack[string]]::new()
                    $Directory = [IO.DirectoryInfo]::new($ConfigDir)
                    while ($null -ne $Directory -and -not $Directory.Exists) {
                        $Missing.Push($Directory.FullName)
                        $Directory = $Directory.Parent
                    }
                    foreach ($Path in $Missing) {
                        $null = [IO.Directory]::CreateDirectory($Path, $Mode)
                    }
                }
            } catch {
                $ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new(
                        "Failed to create configuration directory at '$ConfigDir'.",
                        $_.Exception
                    ),
                    'DPConfigDirectoryCreateFailed',
                    [System.Management.Automation.ErrorCategory]::WriteError,
                    $ConfigDir
                )
                $PSCmdlet.ThrowTerminatingError($ErrorRecord)
            }
        }

        # Write configuration to disk with error handling
        try {
            $JsonContent = ConvertTo-Json -InputObject $CurrentSettings -AsArray:$false -Depth 2 -Compress -ErrorAction Stop
            if ($UnknownProperties.Count) {
                $JsonContent = $JsonContent.Insert($JsonContent.Length - 1, ',' + ($UnknownProperties -join ','))
            }
            Write-DPConfigFile -ConfigFile $ConfigFile -JsonContent $JsonContent
            Write-Verbose "Configuration saved to '$ConfigFile'."
        } catch {
            $ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new(
                    "Failed to save configuration to '$ConfigFile'.",
                    $_.Exception
                ),
                'DPConfigWriteFailed',
                [System.Management.Automation.ErrorCategory]::WriteError,
                $ConfigFile
            )
            $PSCmdlet.ThrowTerminatingError($ErrorRecord)
        }

        # Return the configuration if PassThru is specified
        if ($PassThru) {
            [PSCustomObject]$CurrentSettings
        }
    }
}
