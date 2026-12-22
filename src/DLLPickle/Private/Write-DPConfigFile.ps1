function Write-DPConfigFile {
    param(
        [Parameter(Mandatory)]
        [string]$ConfigFile,

        [Parameter(Mandatory)]
        [string]$JsonContent
    )

    # The public setter has already obtained approval.
    $PSDefaultParameterValues = @{ Disabled = $true }
    # Reserve a private sibling so a failed or partial write leaves the original intact.
    $Destination = [IO.FileInfo]::new($ConfigFile)
    if ($null -ne $Destination.LinkTarget) {
        throw 'Cannot replace a configuration file that is a symbolic link.'
    }
    $TempPath = [IO.Path]::Combine($Destination.DirectoryName, [IO.Path]::GetRandomFileName())
    if ($IsWindows) {
        # Apply a protected current-user DACL when the stage is created, before writing any bytes.
        $Identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        try {
            $Security = [Security.AccessControl.FileSecurity]::new()
            $Security.SetAccessRuleProtection($true, $false)
            $Security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($Identity.User, 'FullControl', 'Allow'))
            $Stream = [IO.FileSystemAclExtensions]::Create(
                [IO.FileInfo]::new($TempPath), [IO.FileMode]::CreateNew, [Security.AccessControl.FileSystemRights]::Write,
                [IO.FileShare]::None, 4096, [IO.FileOptions]::None, $Security
            )
        } finally {
            $Identity.Dispose()
        }
    } else {
        $Options = [IO.FileStreamOptions]::new()
        $Options.Mode = [IO.FileMode]::CreateNew
        $Options.Access = [IO.FileAccess]::Write
        $Options.UnixCreateMode = [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite
        $Stream = [IO.File]::Open($TempPath, $Options)
    }
    try {
        $Stream.Dispose()
        if ($IsMacOS) {
            # Refuse access rules on either file, including ones inherited on creation.
            $Paths = @($TempPath)
            if ($Destination.Exists) { $Paths += $ConfigFile }
            foreach ($Path in $Paths) {
                $Listing = @(& '/bin/ls' '-ldeb' $Path 2>&1)
                if (-not $? -or $LASTEXITCODE -ne 0 -or $Listing.Count -ne 1 -or $Listing[0] -cnotmatch '^-[rwxstST-]{9}[ @]') {
                    throw 'Cannot safely replace preferences with macOS access rules or unknown permissions.'
                }
            }
        }
        $WriteOptions = @{
            LiteralPath = $TempPath
            Value       = $JsonContent
            Encoding    = 'utf8NoBOM'
            Confirm     = $false
            WhatIf      = $false
            PassThru    = $false
            ErrorAction = 'Stop'
        }
        $null = Set-Content @WriteOptions
        if ($Destination.Exists) {
            if ($IsWindows) {
                # ReplaceFile can turn inherited entries into explicit grants. Rename only an equivalent stage.
                $Streams = @(Get-Item -LiteralPath $ConfigFile -Stream '*' -Force -ErrorAction Stop)
                if ($Streams.Count -ne 1 -or $Streams[0].Stream -ne ':$DATA' -or
                    $Destination.Attributes -notin @([IO.FileAttributes]::Archive, [IO.FileAttributes]::Normal)) {
                    throw 'Cannot safely replace Windows preferences with extra streams or special attributes.'
                }
                $Original = [IO.FileSystemAclExtensions]::GetAccessControl($Destination)
                $Access = [Security.AccessControl.FileSecurity]::new()
                $Access.SetAccessRuleProtection($Original.AreAccessRulesProtected, $false)
                # Let the parent supply inherited rules instead of granting them explicitly.
                foreach ($Rule in $Original.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier])) {
                    $Access.AddAccessRule($Rule)
                }

                # Keep the stage exclusively open while applying and checking the destination access rules.
                $Locked = [IO.FileSystemAclExtensions]::Create(
                    [IO.FileInfo]::new($TempPath), [IO.FileMode]::Open, [Security.AccessControl.FileSystemRights]::FullControl,
                    [IO.FileShare]::None, 4096, [IO.FileOptions]::None, $null
                )
                try {
                    [IO.FileSystemAclExtensions]::SetAccessControl($Locked, $Access)
                    $Staged = [IO.FileSystemAclExtensions]::GetAccessControl($Locked)
                    # Ignore only the automatic inheritance marker, retaining protection and per-entry inheritance.
                    $Expected = $Original.GetSecurityDescriptorSddlForm('Access') -creplace '^D:(P?)AI', 'D:$1'
                    $Actual = $Staged.GetSecurityDescriptorSddlForm('Access') -creplace '^D:(P?)AI', 'D:$1'
                    if ($Expected -cne $Actual -or
                        $Original.GetSecurityDescriptorSddlForm('Owner, Group') -cne $Staged.GetSecurityDescriptorSddlForm('Owner, Group')) {
                        throw 'Staged file owner, group or access rules differ from the original.'
                    }
                } catch {
                    [IO.FileSystemAclExtensions]::SetAccessControl($Locked, $Security)
                    throw
                } finally {
                    $Locked.Dispose()
                }
                [IO.File]::Move($TempPath, $ConfigFile, $true)
            } else {
                $Original = (Get-Item -LiteralPath $ConfigFile -Force -ErrorAction Stop).UnixStat
                if ($IsLinux) {
                    # The group mode bits can be an ACL mask. Use GNU cp without searching PATH.
                    $CopyTool = $null
                    foreach ($Candidate in '/usr/bin/cp', '/bin/cp') {
                        if (-not [IO.File]::Exists($Candidate)) { continue }
                        $Version = @(& $Candidate '--version' 2>&1)
                        if ($? -and $LASTEXITCODE -eq 0 -and $Version.Count -and $Version[0] -cmatch '^cp \(GNU coreutils\) ') {
                            $CopyTool = $Candidate
                            break
                        }
                    }
                    if (-not $CopyTool) {
                        throw 'Replacing preferences on Linux requires GNU cp at /usr/bin/cp or /bin/cp.'
                    }
                    $null = & $CopyTool '--attributes-only' '--preserve=mode,ownership' '--' $ConfigFile $TempPath 2>&1
                    if (-not $? -or $LASTEXITCODE -ne 0) {
                        throw 'GNU cp could not preserve permissions. Check read access and file ownership.'
                    }
                } else {
                    $Staged = (Get-Item -LiteralPath $TempPath -Force -ErrorAction Stop).UnixStat
                    if ($null -eq $Original -or $null -eq $Staged -or $Original.UserId -ne $Staged.UserId -or
                        $Original.GroupId -ne $Staged.GroupId) {
                        throw 'Staged file owner or group differs from the original.'
                    }
                    [IO.File]::SetUnixFileMode($TempPath, $Destination.UnixFileMode)
                }
                $Staged = (Get-Item -LiteralPath $TempPath -Force -ErrorAction Stop).UnixStat
                if ($null -eq $Original -or $null -eq $Staged -or $Original.UserId -ne $Staged.UserId -or
                    $Original.GroupId -ne $Staged.GroupId -or $Original.Mode -ne $Staged.Mode) {
                    throw 'Staged file owner, group or permissions differ from the original.'
                }
                [IO.File]::Replace($TempPath, $ConfigFile, [NullString]::Value)
            }
        } else {
            [IO.File]::Move($TempPath, $ConfigFile)
        }
    } catch {
        [IO.File]::Delete($TempPath)
        throw
    }
}
