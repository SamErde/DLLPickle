function Get-DPKnownConflict {
    <#
    .SYNOPSIS
        Reads the complete catalog before emitting any rules.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$Path,

        [Parameter()]
        [switch]$Strict
    )

    # PowerShell 7.4 has no ConvertFrom-Json -DateKind String. Preserve JSON
    # strings even inside custom metadata and keep empty/singleton arrays intact.
    function ConvertFrom-RuleValue {
        param([System.Text.Json.JsonElement]$Value, [switch]$Rule)

        switch ($Value.ValueKind) {
            'Object' {
                # PSObject names ignore case and cannot be empty. Keep such metadata
                # as an ordinal map instead of overwriting a key or losing the rule.
                $Fields = [Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
                $Names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                $NeedsMap = $false
                foreach ($Field in $Value.EnumerateObject()) {
                    if (!$Field.Name.Length -or !$Names.Add($Field.Name)) { $NeedsMap = $true }
                    $Fields.Add($Field.Name, (ConvertFrom-RuleValue $Field.Value))
                }
                if ($NeedsMap) {
                    if ($Rule) { throw 'Top-level rule property names must be nonempty and distinct ignoring case.' }
                    return $Fields
                }
                $Record = [PSCustomObject]@{}
                foreach ($Key in $Fields.psbase.Keys) {
                    $Record.PSObject.Properties.Add([Management.Automation.PSNoteProperty]::new($Key, $Fields[$Key]))
                }
                return $Record
            }
            'Array' {
                $Items = [Collections.Generic.List[object]]::new()
                foreach ($Element in $Value.EnumerateArray()) {
                    $Items.Add((ConvertFrom-RuleValue $Element))
                }
                return ,$Items.ToArray()
            }
            'String' { return $Value.GetString() }
            'Number' { return ConvertFrom-Json -InputObject $Value.GetRawText() -ErrorAction Stop }
            'True' { return $true }
            'False' { return $false }
            'Null' { return $null }
        }
    }

    if (!$Path) {
        $Root = $MyInvocation.MyCommand.Module.ModuleBase
        if (!$Root) { $Root = Split-Path $PSScriptRoot -Parent }
        $Path = Join-Path $Root KnownConflicts.json
    }
    $Document = $null
    try {
        [byte[]]$Bytes = Get-Content -LiteralPath $Path -Raw -AsByteStream -ErrorAction Stop
        if (!$Bytes.Length) { throw 'Conflict catalog is empty.' }

        # Reject undecodable names instead of silently substituting replacement characters.
        # As in Read-DPConfigFile, check UTF-32LE before its shorter UTF-16LE prefix.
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
        $Json = $Encoding.GetString($Bytes, $Offset, $Bytes.Length - $Offset)
        $Document = [System.Text.Json.JsonDocument]::Parse([string]$Json)
        if ($Document.RootElement.ValueKind -ne 'Array') { throw 'Expected a JSON array of rules.' }
        $Ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($Entry in $Document.RootElement.EnumerateArray()) {
            if ($Entry.ValueKind -ne 'Object') { throw 'Each rule must be a JSON object.' }
            $Id = $null
            $Names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($Property in $Entry.EnumerateObject()) {
                if ([StringComparer]::OrdinalIgnoreCase.Equals($Property.Name, 'id')) {
                    if ($null -ne $Id) { throw 'Repeated id property.' }
                    if ($Property.Value.ValueKind -ne 'String' -or [string]::IsNullOrWhiteSpace($Property.Value.GetString())) {
                        throw 'Expected a nonblank string ID.'
                    }
                    $Id = $Property.Value.GetString()
                    if (!$Ids.Add($Id)) { throw "Duplicate rule ID '$Id'." }
                } elseif ([StringComparer]::OrdinalIgnoreCase.Equals($Property.Name, 'modules')) {
                    if ($Names.Count) { throw 'Repeated modules property.' }
                    if ($Property.Value.ValueKind -ne 'Array' -or $Property.Value.GetArrayLength() -lt 2) {
                        throw 'Expected an array of at least two module names.'
                    }
                    foreach ($Name in $Property.Value.EnumerateArray()) {
                        if ($Name.ValueKind -ne 'String' -or [string]::IsNullOrWhiteSpace($Name.GetString()) -or !$Names.Add($Name.GetString())) {
                            throw 'Expected distinct nonblank string module names.'
                        }
                    }
                }
            }
            if (!$Id -or !$Names.Count) { throw 'Each rule requires id and modules.' }
        }
        $Rules = foreach ($Entry in $Document.RootElement.EnumerateArray()) {
            ConvertFrom-RuleValue $Entry -Rule
        }
        $Rules
    } catch {
        $Message = "Cannot evaluate conflict catalog '$Path'. $($_.Exception.Message)"
        if ($Strict) { throw $Message }
        Write-Verbose $Message
    } finally {
        if ($Document) { $Document.Dispose() }
    }
}
