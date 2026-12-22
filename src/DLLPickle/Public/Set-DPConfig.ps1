function Set-DPConfig {
    <#
    .SYNOPSIS
    Sets DLLPickle configuration options.

    .DESCRIPTION
    Saves preferences in DLLPickle/config.json under the current user's application data folder.
    Supply at least one preference or -Reset. A partial update preserves other preferences and
    unknown JSON values. It stops if the existing file cannot be read or validated.
    A missing file starts with factory defaults. Use -Reset to replace damaged preferences.
    Saves use a temporary file in the same directory and refuse to replace a symbolic link.
    Linux replacements require GNU cp at /usr/bin/cp to preserve permissions and ownership.

    Use -WhatIf to preview the operation. Previewing or declining confirmation saves nothing
    and returns no configuration. A successful write is silent unless you request output.

    .PARAMETER CheckForUpdates
    Enable or disable automatic check for updates when importing the DLLPickle module.
    The factory default is $true. Omitting this parameter during an update retains the saved value.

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
    $PSDefaultParameterValues does not supply them.

    .PARAMETER PassThru
    Returns one configuration object after a successful write.

    .EXAMPLE
    Set-DPConfig -CheckForUpdates $false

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
    Set-DPConfig -Reset -ShowLogo $false -CheckForUpdates $false

    Starts with factory defaults and disables the logo and automatic update checks.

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

        # Define configuration paths using .NET for cross-platform compatibility
        $AppData = [System.Environment]::GetFolderPath(
            [System.Environment+SpecialFolder]::ApplicationData,
            [System.Environment+SpecialFolderOption]::DoNotVerify
        )
        $ConfigDir = Join-Path -Path $AppData -ChildPath 'DLLPickle'
        $ConfigFile = Join-Path -Path $ConfigDir -ChildPath 'config.json'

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
                $CurrentSettings = Read-DPConfigFile -LiteralPath $ConfigFile -UnknownProperties $UnknownProperties
            } catch {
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
        if (-not (Test-Path -LiteralPath $ConfigDir -PathType Container)) {
            Write-Verbose "Creating configuration directory at '$ConfigDir'."
            try {
                New-Item -ItemType Directory -Path $ConfigDir -Force -WhatIf:$false -Confirm:$false -ErrorAction Stop | Out-Null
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
            # Reserve a private sibling so a failed or partial write leaves the original intact.
            $Destination = [IO.FileInfo]::new($ConfigFile)
            if ($null -ne $Destination.LinkTarget) {
                throw 'Cannot replace a configuration file that is a symbolic link.'
            }
            $TempPath = [IO.Path]::Combine($ConfigDir, [IO.Path]::GetRandomFileName())
            $Options = [IO.FileStreamOptions]::new()
            $Options.Mode = [IO.FileMode]::CreateNew
            $Options.Access = [IO.FileAccess]::Write
            if (-not $IsWindows) {
                $Options.UnixCreateMode = [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite
            }
            $Stream = [IO.File]::Open($TempPath, $Options)
            try {
                $Stream.Dispose()
                $WriteOptions = @{
                    LiteralPath = $TempPath
                    Value       = $JsonContent
                    Encoding    = 'utf8NoBOM'
                    Confirm     = $false
                    WhatIf      = $false
                    PassThru    = $false
                    ErrorAction = 'Stop'
                }
                # Do not let an inherited stream default redirect the staged JSON.
                $PSDefaultParameterValues = @{ Disabled = $true }
                $null = Set-Content @WriteOptions
                if ($Destination.Exists) {
                    if ($IsLinux) {
                        # Preserve access ACLs as well as the mode, whose group bits can be an ACL mask.
                        $Original = (Get-Item -LiteralPath $ConfigFile -Force -ErrorAction Stop).UnixStat
                        $null = & '/usr/bin/cp' '--attributes-only' '--preserve=mode,ownership' '--' $ConfigFile $TempPath 2>&1
                        if (-not $? -or $LASTEXITCODE -ne 0) {
                            throw 'Could not preserve permissions with /usr/bin/cp. Check GNU coreutils and file ownership.'
                        }
                        $Staged = (Get-Item -LiteralPath $TempPath -Force -ErrorAction Stop).UnixStat
                        if ($null -eq $Original -or $null -eq $Staged -or $Original.UserId -ne $Staged.UserId -or
                            $Original.GroupId -ne $Staged.GroupId -or $Original.Mode -ne $Staged.Mode) {
                            throw 'Staged file owner, group or permissions differ from the original.'
                        }
                    } elseif (-not $IsWindows) {
                        [IO.File]::SetUnixFileMode($TempPath, $Destination.UnixFileMode)
                    }
                    [IO.File]::Replace($TempPath, $ConfigFile, [NullString]::Value)
                } else {
                    [IO.File]::Move($TempPath, $ConfigFile)
                }
            } catch {
                [IO.File]::Delete($TempPath)
                throw
            }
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
