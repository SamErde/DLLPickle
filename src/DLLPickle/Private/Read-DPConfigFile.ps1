function Read-DPConfigFile {
    param(
        [Parameter(Mandatory)]
        [string]$LiteralPath,
        [switch]$CheckLegacy,
        [System.Collections.Generic.List[string]]$UnknownProperties
    )

    $Settings = Get-DPDefaultConfig
    try {
        # Read the primary stream even if the caller set Get-Content defaults.
        $PSDefaultParameterValues = @{ Disabled = $true }
        [byte[]]$Bytes = Get-Content -LiteralPath "FileSystem::$LiteralPath" -Raw -AsByteStream -ErrorAction Stop
    } catch [System.Management.Automation.ItemNotFoundException] {
        # The provider can also report "not found" for blocked paths. Confirm actual absence.
        $Candidate = $LiteralPath
        while ($Candidate) {
            try {
                $Attributes = [IO.File]::GetAttributes($Candidate)
            } catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] {
                $Candidate = [IO.Path]::GetDirectoryName($Candidate)
                continue
            }
            if ($Candidate -ceq $LiteralPath -or -not ($Attributes -band [IO.FileAttributes]::Directory)) {
                throw
            }
            break
        }
        # Resolve Application Support only when the default macOS XDG file is genuinely absent.
        if ($CheckLegacy) {
            $LegacyPath = (Get-DPConfigPath -LegacyMacOS).File
            if ($LegacyPath -ceq $LiteralPath) { return $Settings }
            try {
                return Read-DPConfigFile -LiteralPath $LegacyPath -UnknownProperties $UnknownProperties
            } catch {
                $_.Exception.Data['DPConfigPath'] = $LegacyPath
                throw
            }
        }
        Write-Verbose "No configuration file found at '$LiteralPath'. Returning defaults."
        return $Settings
    }

    if ($null -eq $Bytes -or $Bytes.Length -eq 0) {
        throw 'Configuration file is empty.'
    }

    # Get-Content's automatic BOM detection can silently replace undecodable bytes.
    # Match longer preambles first because UTF-32LE starts with the UTF-16LE marker.
    $Prefix = [BitConverter]::ToString($Bytes, 0, [Math]::Min(4, $Bytes.Length))
    $Encoding = switch -Wildcard ($Prefix) {
        'FF-FE-00-00' { [Text.UTF32Encoding]::new($false, $true, $true); break }
        '00-00-FE-FF' { [Text.UTF32Encoding]::new($true, $true, $true); break }
        'FF-FE*'      { [Text.UnicodeEncoding]::new($false, $true, $true); break }
        'FE-FF*'      { [Text.UnicodeEncoding]::new($true, $true, $true); break }
        'EF-BB-BF*'   { [Text.UTF8Encoding]::new($true, $true); break }
        default       { [Text.UTF8Encoding]::new($false, $true) }
    }
    $Offset = $Encoding.GetPreamble().Length
    $RawContent = $Encoding.GetString($Bytes, $Offset, $Bytes.Length - $Offset)

    # Inspect JSON kinds before conversion. ConvertFrom-Json can unwrap arrays
    # and convert date-like strings to DateTime on supported PowerShell versions.
    $Options = [System.Text.Json.JsonDocumentOptions]::new()
    $Options.CommentHandling = [System.Text.Json.JsonCommentHandling]::Skip
    $Options.AllowTrailingCommas = $true
    $Document = [System.Text.Json.JsonDocument]::Parse([string]$RawContent, $Options)
    try {
        if ($Document.RootElement.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) {
            throw 'Configuration must be a JSON object.'
        }

        $Seen = @{}
        foreach ($Property in $Document.RootElement.EnumerateObject()) {
            $Name = $Property.Name
            if (-not $Settings.ContainsKey($Name)) {
                # Keep the original JSON property, including its escaped name and numeric precision.
                if ($null -ne $UnknownProperties) {
                    $UnknownProperties.Add($Property.ToString())
                }
                continue
            }
            if ($Seen.ContainsKey($Name)) {
                throw "Configuration setting '$Name' must not be repeated."
            }
            $Seen[$Name] = $true
            if ($Property.Value.ValueKind -eq [System.Text.Json.JsonValueKind]::Null) {
                continue
            }
            if ($Name -eq 'SkipLibraries') {
                if ($Property.Value.ValueKind -ne [System.Text.Json.JsonValueKind]::Array) {
                    throw 'Configuration setting SkipLibraries must be a JSON array of strings or null.'
                }
                $Settings.SkipLibraries = [string[]]@(
                    foreach ($Library in $Property.Value.EnumerateArray()) {
                        if ($Library.ValueKind -ne [System.Text.Json.JsonValueKind]::String) {
                            throw 'Configuration setting SkipLibraries must contain only strings.'
                        }
                        $Library.GetString()
                    }
                )
            } else {
                if ($Property.Value.ValueKind -notin @([System.Text.Json.JsonValueKind]::True, [System.Text.Json.JsonValueKind]::False)) {
                    throw "Configuration setting '$Name' must be a JSON boolean or null."
                }
                $Settings[$Name] = $Property.Value.GetBoolean()
            }
        }
    } finally {
        $Document.Dispose()
    }

    Write-Verbose "Configuration loaded from '$LiteralPath'."
    return $Settings
}
