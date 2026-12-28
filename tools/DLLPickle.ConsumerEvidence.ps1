# The fixture suite is independent of Gallery latest-version selection.
function Get-DLLPickleConsumerFixture {
    <# .SYNOPSIS
    Returns the fixed Gallery archives used for the #343 controls.
    #>
    [CmdletBinding()]
    [OutputType([Collections.Specialized.OrderedDictionary])]
    param()
    [ordered]@{
        'ExchangeOnlineManagement/3.10.1' = '545FB0FDF65B96ABED37F4F5B5D7DB661276DDC7DE48A742BB6E7199AB9414A3'
        'ExchangeOnlineManagement/3.11.1' = '0B412656B758D8EA57978AF3EA6CD28DB8443318C86CF52375545D4341E97591'
        'Microsoft.Graph.Authentication/2.41.2' = 'A4F41CAB6FC3CE0891A9295F191A218E0CFE692F21C6395763F339260C00D98C'
        'Microsoft.Graph.Authentication/2.42.0' = '25B730D422C9FD41E10543ED524794A16A501AD47D300DFBB8EA861C30F3B802'
    }
}

function Get-DLLPickleConsumerCase {
    <# .SYNOPSIS
    Enumerates the exact required differential, including two mixed-module controls.
    #>
    [CmdletBinding()]
    param()
    foreach ($ExchangeVersion in '3.10.1', '3.11.1') {
        foreach ($GraphVersion in 'none', '2.41.2', '2.42.0') {
            $Orders = if ($GraphVersion -ne 'none') { 'GE', 'EG' } elseif ($ExchangeVersion -eq '3.11.1') { 'E', 'TE', 'AE' } else { 'E' }
            foreach ($Order in $Orders) {
                foreach ($Preload in $false, $true) {
                    [pscustomobject]@{
                        Id = "$ExchangeVersion-$GraphVersion-$Order-$Preload"
                        Exchange = $ExchangeVersion
                        Graph = $GraphVersion
                        Order = $Order
                        Preload = $Preload
                    }
                }
            }
        }
    }
}

function Get-DLLPickleConsumerDigest {
    <# .SYNOPSIS
    Hashes stable evidence. Timings and worker paths never enter this object.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Value)
    $Bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $Value -Depth 50 -Compress))
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}

function Assert-DLLPickleConsumerCoverage {
    <# .SYNOPSIS
    Rejects silent loss of a consumer or identity family, including successful but empty probes.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Result, [Parameter(Mandatory)]$Case, [Parameter(Mandatory)]$RuntimeProfile)
    Assert-DLLPickleDirectShape -Result $Result -Case $Case -RuntimeProfile $RuntimeProfile
    if ($Result.Failures -isnot [array] -or $Result.Failures.Count -or @($Result.Rows | Where-Object Failure).Count) {
        throw "Consumer errors in $($Case.Id): $($Result.Failures[0])"
    }
}

function Assert-DLLPickleDirectShape {
    <# .SYNOPSIS
    A failed observation still requires every request and intact successful owner rows.
    #>
    param($Result, $Case, $RuntimeProfile)
    if ($Result.Id -cne $Case.Id -or $Result.PowerShell -ne $RuntimeProfile.PowerShellVersion -or
        $Result.Clr -ne $RuntimeProfile.DotNetVersion -or $Result.Platform -ne $RuntimeProfile.Platform -or
        $Result.Architecture -ne $RuntimeProfile.Architecture) { throw "Wrong consumer profile or case for $($Case.Id)." }
    $Required = @{
        'AdminApiProvider/Microsoft.Identity.Client' = 25
        'AdminApiProvider/Microsoft.Identity.Client.Broker' = 1
        'AdminApiProvider/System.IdentityModel.Tokens.Jwt' = 1
        'ExoPowershellGalleryModule/Microsoft.IdentityModel.Tokens' = 1
        'ExoPowershellGalleryModule/System.IdentityModel.Tokens.Jwt' = 1
    }
    $IdentityRows = @($Result.Rows | Where-Object Stage -EQ Exchange)
    if ($IdentityRows.Count -ne 29 -or 'Microsoft.Identity.Client.MsalException' -notin $IdentityRows.TypeName) {
        throw "Incomplete Exchange type coverage for $($Case.Id)."
    }
    # Hash ordered requester paths, file hashes, full AssemblyRefs and TypeRef names.
    # Re-review the actual metadata before changing one of these fixture contracts.
    $Contracts = @{
        '3.10.1' = '0d59fe2b260edee7672e0e3d1089abc8d0d7c07607bd4cc3400a764c984d11e5'
        '3.11.1' = '48b1883a87d8c2fbf4725c3cebb4aff23179f3b48e8343ffb74f8802764a534f'
        Teams = '972e097c1357d1c8b3d526759658a6688bf1bc61da3e50a523adeb633601d865'
    }
    $Seen = @{}
    foreach ($Row in $IdentityRows) {
        $Suffix = $Row.Requester -creplace '^exchange/Microsoft\.Exchange\.Management\.(\w+)\.dll$', '$1'
        $Key = "$Suffix/$(($Row.Requested -split ',')[0])"
        if (!$Required.ContainsKey($Key) -or $Seen["$Key/$($Row.TypeName)"]) { throw "Unexpected or duplicate reference $Key." }
        $Seen["$Key/$($Row.TypeName)"] = $true
        $Required[$Key]--
    }
    if (@($Required.Values | Where-Object { $_ -ne 0 }).Count) { throw 'Missing Exchange identity family.' }
    foreach ($Stage in 'Teams', 'Exchange') {
        $Selected = @($Result.Rows | Where-Object Stage -EQ $Stage)
        if ($Stage -eq 'Teams' -and $Case.Order -ne 'TE') {
            if ($Selected.Count) { throw 'Unrequested Teams rows.' }
            continue
        }
        $Contract = if ($Stage -eq 'Teams') { 'Teams' } else { $Case.Exchange }
        $Shape = @($Selected | ForEach-Object { "$($_.Requester)|$($_.RequesterHash)|$($_.Requested)|$($_.TypeName)" })
        if ((Get-DLLPickleConsumerDigest $Shape) -cne $Contracts[$Contract]) { throw "Unexpected $Stage request set." }
    }
    $PrivateNames = @(
        if ($Case.Graph -ne 'none') { 'Microsoft.Identity.Client', 'Azure.Core', 'Microsoft.IdentityModel.Abstractions', 'System.ClientModel' }
        elseif ($Case.Order -eq 'AE') { 'Azure.Core', 'Microsoft.Identity.Client.Extensions.Msal' }
    )
    $PrivateRows = @($Result.Rows | Where-Object Stage -EQ Private)
    if (($PrivateRows.TypeName -join '|') -cne ($PrivateNames -join '|')) { throw 'Wrong private assembly coverage.' }
    if ($Result.FailedImports.Count) { throw 'Preload failures recorded.' }
    $ExpectedSteps = @('start')
    if ($Case.Preload) {
        $ExpectedSteps += 'preload'
        $Native = switch ($RuntimeProfile.Platform) {
            'windows' { 'win-x64/native/msalruntime.dll' }
            'linux' { 'linux-x64/native/libmsalruntime.so' }
            'macos' { 'osx-x64/native/msalruntime.dylib' }
        }
        $Path = "bundle/runtimes/$Native"
        if (!$Native -or $Result.NativePaths.Count -ne 1 -or $Result.NativePaths[0] -cne $Path.Substring(0, $Path.LastIndexOf('/')) -or
            $Result.NativeAsset -cne $Path -or $Result.NativeHash -notmatch '^[a-f0-9]{64}$' -or
            $Result.InteropHash -notmatch '^[a-f0-9]{64}$' -or !$Result.Preloaded.Count) { throw 'Missing or wrong native asset.' }
        $Loaded = @($Result.Snapshots[1].Assets | Where-Object Context -CEQ Default)
        foreach ($Name in 'Microsoft.Identity.Client', 'Microsoft.Identity.Client.Broker', 'Microsoft.Identity.Client.Extensions.Msal',
            'Microsoft.Identity.Client.NativeInterop', 'Microsoft.IdentityModel.Abstractions', 'Microsoft.IdentityModel.Logging',
            'Microsoft.IdentityModel.JsonWebTokens', 'Microsoft.IdentityModel.Tokens', 'System.IdentityModel.Tokens.Jwt') {
            $Asset = @($Loaded | Where-Object Asset -CEQ "bundle/$Name.dll")
            if ($Asset.Count -ne 1 -or "$Name.dll" -cnotin $Result.Preloaded) { throw "Missing preload $Name." }
        }
    } elseif ($Result.Preloaded -or $Result.InteropHash) { throw 'Unexpected preload.' }
    $ExpectedSteps += $Case.Order.ToCharArray()
    if (($Result.Snapshots.Step -join '|') -cne ($ExpectedSteps -join '|') -or
        $Result.Pkcs -cne 'runtime/System.Security.Cryptography.Pkcs.dll' -or $Result.PkcsHash -notmatch '^[a-f0-9]{64}$') {
        throw 'Incomplete load history or unreviewed PKCS owner.'
    }
    $FinalAssets = $Result.Snapshots[-1].Assets
    if ($Case.Mode -eq 'deferred') {
        # The import snapshots are deliberately passive. PKCS and private probes may load later.
        if (!$Result.Transitions.Count -or $Result.Transitions[-1].Step -cne 'final') { throw 'Missing final transition.' }
        $FinalAssets = $Result.Transitions[-1].Assets
    }
    $Pkcs = @($FinalAssets | Where-Object Asset -CEQ $Result.Pkcs)
    if ($Pkcs.Count -ne 1 -or $Pkcs[0].Context -cne 'Default' -or $Pkcs[0].Hash -cne $Result.PkcsHash) { throw 'PKCS snapshot mismatch.' }
    $ExpectedCrypto = if ($Case.Preload -and $RuntimeProfile.TargetFramework -eq 'net10.0') { 0 } else { 3 }
    if (@($Result.Rows | Where-Object Stage -EQ Crypto).Count -ne $ExpectedCrypto) { throw 'Unexpected Bcl.Cryptography coverage.' }
    foreach ($Row in $Result.Rows) {
        if ($Row.Failure) { continue }
        if (!$Row.Resolved -or !$Row.Asset -or !$Row.Context -or
            $Row.Hash -notmatch '^[a-f0-9]{64}$' -or $Row.RequesterHash -notmatch '^[a-f0-9]{64}$') { throw 'Invalid binding row.' }
        $Provider = switch ($Row.Stage) {
            'Exchange' { if ($Case.Preload) { 'bundle' } else { 'exchange' } }
            'Teams' { if ($Case.Preload) { 'bundle' } else { 'teams/netcoreapp3.1' } }
            'Private' {
                if ($Case.Order -eq 'AE') { 'az/lib/netstandard2.0' }
                elseif (($Row.Requested -split ',')[0] -in 'Microsoft.Identity.Client', 'Azure.Core') { 'graph/Dependencies/Core' }
                else { 'graph/Dependencies' }
            }
            'Crypto' {
                if ($Row.Forwarded) {
                    if ($Row.Asset -cnotlike 'runtime/*' -or $Row.FacadeHash -notmatch '^[a-f0-9]{64}$') { throw 'Unexpected type forwarding.' }
                    ''
                } elseif ($Case.Preload) { 'bundle' } else { 'exchange' }
            }
            default { throw 'Unknown consumer stage.' }
        }
        $Owner = if ($Row.Stage -ne 'Private') { 'Default' } elseif ($Case.Order -eq 'AE') { 'AzSharedAssemblyLoadContext' } else { 'Microsoft.Graph.Authentication' }
        $Observed = @($FinalAssets | Where-Object { $_.Asset -ceq $Row.Asset -and $_.Context -ceq $Owner })
        if (!$Row.Forwarded -and
            ($Observed.Count -ne 1 -or $Observed[0].Identity -cne $Row.Resolved -or $Observed[0].Hash -cne $Row.Hash)) {
            throw 'Binding does not match the final load snapshot.'
        }
        $Wanted = [Reflection.AssemblyName]::new($Row.Requested)
        $Identity = if ($Row.Forwarded) { $Row.FacadeIdentity } else { $Row.Resolved }
        $Actual = [Reflection.AssemblyName]::new($Identity)
        if ($Actual.Name -cne $Wanted.Name -or $Actual.Version -lt $Wanted.Version -or
            $Actual.CultureName -cne $Wanted.CultureName -or
            ($Actual.GetPublicKeyToken() -join '.') -ne ($Wanted.GetPublicKeyToken() -join '.')) { throw 'Wrong provider identity.' }
        if ($Row.ActualContext -cne $Owner -or $Row.Context -cne $Owner -or ($Provider -and $Row.Asset -cne "$Provider/$(($Row.Requested -split ',')[0]).dll")) {
            throw 'Wrong consumer asset or context.'
        }
    }
}

function Get-DLLPickleModuleDigest {
    <# .SYNOPSIS
    Compares executable and PowerShell import data files, ignoring installer-specific metadata.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root)
    [string[]]$Files = foreach ($File in Get-ChildItem -LiteralPath $Root -Recurse -File) {
        if ($File.Extension -in '.dll', '.psd1', '.ps1', '.psm1', '.ps1xml', '.json', '.so', '.dylib') {
            $Relative = [IO.Path]::GetRelativePath($Root, $File.FullName).Replace('\', '/')
            "$Relative|$((Get-FileHash -LiteralPath $File.FullName).Hash)"
        }
    }
    [Array]::Sort($Files, [StringComparer]::Ordinal)
    Get-DLLPickleConsumerDigest $Files
}

function Assert-DLLPickleTransportTime {
    <# .SYNOPSIS
    Check integer milliseconds at collection and readback without PowerShell coercion.
    #>
    param($Milliseconds)
    if (($Milliseconds -isnot [int] -and $Milliseconds -isnot [long]) -or $Milliseconds -lt 1 -or $Milliseconds -ge 60000) {
        throw 'Invalid transport duration.'
    }
}

function Read-DLLPickleSnapshotText {
    <# .SYNOPSIS
    Read once from the original regular file, never from a path the child may have replaced.
    #>
    param([IO.Stream]$Stream, [int]$Limit)
    $Length = $Stream.Length
    if ($Length -lt 1 -or $Length -gt $Limit) { throw 'Missing or oversized inventory file.' }
    $Bytes = [byte[]]::new($Length)
    $Stream.Position = 0
    $Stream.ReadExactly($Bytes, 0, $Bytes.Length)
    if ($Stream.Length -ne $Length) { throw 'Inventory file changed during read.' }
    [Text.UTF8Encoding]::new($false, $true).GetString($Bytes)
}

function Read-DLLPickleSnapshotProgress {
    <# .SYNOPSIS
    Decode only a fresh, ordered prefix. This is a diagnostic hint, never trusted evidence.
    #>
    param([IO.Stream]$Stream, [string]$Token, [string]$Sequence)
    $Text = Read-DLLPickleSnapshotText -Stream $Stream -Limit 96
    if ($Text -cnotmatch '\A([0-9a-f]{32})\|(7\.[0-9]{1,2}\.[0-9]{1,3})\|(net[0-9]{1,2}\.0)\|([A-Z]+)\z' -or
        $Matches[1] -cne $Token -or !$Sequence.StartsWith($Matches[4], [StringComparison]::Ordinal)) {
        throw 'Invalid inventory progress.'
    }
    $Phases = @{
        S = 'startup'; T = 'setup'; P = 'preload'; I = 'import'; V = 'invoke'; H = 'helper'
        M = 'sw-vers'; E = 'enumerate'; J = 'serialize'; W = 'write'; F = 'written'
    }
    [pscustomobject]@{
        Phase = $Phases[[string]$Matches[4][-1]]
        PowerShell = $Matches[2]
        Framework = $Matches[3]
        Complete = $Matches[4] -ceq $Sequence
    }
}

function Read-DLLPickleSnapshotResult {
    <# .SYNOPSIS
    Buffer the complete parse under the original launch deadline before releasing any rows.
    #>
    param([IO.Stream]$Stream, [Diagnostics.Stopwatch]$Timer, [int]$Budget)
    $Document = $null
    try {
        if ($Timer.ElapsedMilliseconds -ge $Budget) { throw 'Expired.' }
        $Text = Read-DLLPickleSnapshotText -Stream $Stream -Limit 4MB
        $Document = [Text.Json.JsonDocument]::Parse($Text, [Text.Json.JsonDocumentOptions]@{ MaxDepth = 3 })
        # Inventory rows are flat except for single-module lists. Bound expansion before conversion.
        if ($Document.RootElement.ValueKind -ne 'Array' -or $Document.RootElement.GetArrayLength() -gt 1024) { throw 'Invalid array.' }
        foreach ($Row in $Document.RootElement.EnumerateArray()) {
            if ($Timer.ElapsedMilliseconds -ge $Budget) { throw 'Expired.' }
            if ($Row.ValueKind -ne 'Object') { throw 'Invalid row.' }
            $Seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($Field in $Row.EnumerateObject()) {
                if (!$Seen.Add($Field.Name) -or $Seen.Count -gt 32 -or $Field.Value.ValueKind -eq 'Object') { throw 'Invalid field.' }
                if ($Field.Value.ValueKind -eq 'Array' -and ($Field.Name -cnotin 'ModuleSet','ImportOrder','ImportedModulePaths' -or
                    $Field.Value.GetArrayLength() -ne 1 -or $Field.Value[0].ValueKind -ne 'String')) { throw 'Invalid list.' }
            }
            if (!$Seen.Contains('Name')) { throw 'Missing name.' }
        }
        if ($Timer.ElapsedMilliseconds -ge $Budget) { throw 'Expired.' }
        $Rows = @($Text | Microsoft.PowerShell.Utility\ConvertFrom-Json -Depth 3 -ErrorAction Stop)
    } catch { throw 'Invalid inventory result.' }
    finally {
        if ($Document) { $Document.Dispose() }
        if ($Timer.ElapsedMilliseconds -ge $Budget) { throw 'Timed out reading inventory result.' }
    }
    $Rows
}

function Invoke-DLLPickleConsumerChild {
    <# .SYNOPSIS
    Runs a time-limited worker without inheriting credentials or module search paths.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Request,
        [Parameter(Mandatory)][string]$Work,
        [Parameter(Mandatory)][string]$Executable,
        [ValidateRange(1, 60)][int]$TimeoutSeconds = 60
    )
    $Timer = [Diagnostics.Stopwatch]::StartNew()
    $InputFile = Join-Path $Work 'request.json'
    $OutputFile = Join-Path $Work 'result.json'
    if ([IO.File]::Exists($OutputFile)) { throw 'Stale output.' }
    if (!$Request.SnapshotArguments) { $Request | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $InputFile }
    $Start = [Diagnostics.ProcessStartInfo]::new($Executable)
    $Start.WorkingDirectory = $Work
    $Start.UseShellExecute = $false
    $Start.CreateNoWindow = $true
    $Start.RedirectStandardOutput = $true
    $Start.RedirectStandardError = $true
    $Start.Environment.Clear()
    foreach ($Name in 'SystemRoot', 'WINDIR', 'PATH', 'COMSPEC', 'PATHEXT', 'ProgramFiles', 'ProgramData', 'PROCESSOR_ARCHITECTURE', 'NUMBER_OF_PROCESSORS', 'LANG') {
        $Value = [Environment]::GetEnvironmentVariable($Name)
        if ($Value) { $Start.Environment[$Name] = $Value }
    }
    foreach ($Name in 'HOME', 'USERPROFILE', 'TEMP', 'TMP', 'TMPDIR') { $Start.Environment[$Name] = $Work }
    $Start.Environment['APPDATA'] = Join-Path $Work 'AppData/Roaming'
    $Start.Environment['LOCALAPPDATA'] = Join-Path $Work 'AppData/Local'
    $Start.Environment['XDG_CONFIG_HOME'] = Join-Path $Work '.config'
    $Start.Environment['POWERSHELL_TELEMETRY_OPTOUT'] = '1'
    $Start.Environment['POWERSHELL_UPDATECHECK'] = 'Off'
    $Start.Environment['AZUREPS_DISABLE_TELEMETRY'] = '1'
    foreach ($Path in 'AppData/Local', 'AppData/Roaming', '.config', 'Library/Application Support') {
        $Directory = Join-Path $Work "$Path/DLLPickle"
        $null = [IO.Directory]::CreateDirectory($Directory)
        '{"CheckForUpdates":false,"ShowLogo":false,"SkipLibraries":[]}' | Set-Content -LiteralPath "$Directory/config.json"
    }
    $Arguments = if ($Request.SnapshotArguments) {
        $Request.SnapshotArguments
    } else {
        @('-NoProfile', '-NonInteractive', '-File', "$PSScriptRoot/Invoke-DLLPickleConsumerProbe.ps1", $InputFile, $OutputFile)
    }
    foreach ($Argument in $Arguments) {
        $Start.ArgumentList.Add($Argument)
    }
    $Snapshot = [bool]$Request.SnapshotArguments
    $Budget = $TimeoutSeconds * 1000
    $Child = $Progress = $ResultStream = $Marker = $null
    $ParentPhase = 'launch'
    $Failure = 'launch'
    if ($Snapshot) {
        $Modules = 'ExchangeOnlineManagement','Microsoft.Graph.Authentication','MicrosoftTeams','Az.Accounts','Az.Storage','Az.Resources'
        $Name = if ([Array]::IndexOf($Modules, $Request.SnapshotModule) -ge 0) { $Request.SnapshotModule } else { 'unknown' }
        $ExpectedPS = if ($Request.ExpectedPS -is [string] -and $Request.ExpectedPS -cmatch '\A7\.[0-9]{1,2}\.[0-9]{1,3}\z') { $Request.ExpectedPS } else { 'unknown' }
        $ExpectedTFM = if ($Request.ExpectedTFM -is [string] -and $Request.ExpectedTFM -cmatch '\Anet[0-9]{1,2}\.0\z') { $Request.ExpectedTFM } else { 'unknown' }
        $Sequence = 'ST'
        if ($Request.HasPreload) { $Sequence += 'P' }
        $Sequence += 'I'
        if ($Request.HasProbe) { $Sequence += 'V' }
        $Sequence += if ($IsMacOS) { 'HMEJWF' } else { 'HEJWF' }
        $Token = [guid]::NewGuid().ToString('N')
        $Start.ArgumentList.Add('-InventoryToken')
        $Start.ArgumentList.Add($Token)
        Microsoft.PowerShell.Utility\Write-Host "Inventory module=$Name parent=launch"
    }
    try {
        if ($Snapshot) {
            $Progress = [IO.File]::Open("$OutputFile.phase", 'CreateNew', 'ReadWrite', 'ReadWrite')
            $ResultStream = [IO.File]::Open($OutputFile, 'CreateNew', 'ReadWrite', 'ReadWrite')
        }
        $Child = [Diagnostics.Process]::Start($Start)
        $ParentPhase = 'wait-exit'
        $Failure = 'transport'
        $Stdout = $Child.StandardOutput.BaseStream.CopyToAsync([IO.Stream]::Null)
        $Stderr = $Child.StandardError.BaseStream.CopyToAsync([IO.Stream]::Null)
        $Exited = $Child.WaitForExit([Math]::Max(0, [int]($Budget - $Timer.ElapsedMilliseconds)))
        if ($Exited) { $ParentPhase = 'drain' }
        if (!$Exited -or
            ![Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($Stdout, $Stderr), [Math]::Max(0, [int]($Budget - $Timer.ElapsedMilliseconds))) -or
            $Timer.ElapsedMilliseconds -ge $Budget) {
            $Failure = 'timeout-containment'
            if ($Child.HasExited) { throw 'Timed out with uncertain descendant or stream containment.' }
            try {
                $Child.Kill($true)
                if (!$Child.WaitForExit(1000)) { throw 'Still running.' }
            } catch { throw 'Timed out with uncertain descendant or stream containment.' }
            $Failure = 'timeout'
            throw "Timed out after $TimeoutSeconds seconds."
        }
        if ($Snapshot) {
            $ParentPhase = 'exit'
            $Failure = 'exit'
            if ($Child.ExitCode -eq 81) { $Failure = 'host-mismatch'; throw 'PowerShell version mismatch.' }
            if ($Child.ExitCode -eq 82) { $Failure = 'tfm-mismatch'; throw 'Target framework mismatch.' }
            if ($Child.ExitCode -ne 0) { throw "Worker failed (exit $($Child.ExitCode))." }
            $ParentPhase = 'parse'
            $Failure = 'invalid-progress'
            $Marker = Read-DLLPickleSnapshotProgress -Stream $Progress -Token $Token -Sequence $Sequence
            if (!$Marker.Complete -or ($ExpectedPS -ne 'unknown' -and $Marker.PowerShell -cne $ExpectedPS) -or
                ($ExpectedTFM -ne 'unknown' -and $Marker.Framework -cne $ExpectedTFM)) { throw 'Invalid inventory progress.' }
            $Failure = 'invalid-result'
            $Rows = @(Read-DLLPickleSnapshotResult -Stream $ResultStream -Timer $Timer -Budget $Budget)
            if ($Timer.ElapsedMilliseconds -ge $Budget) { throw 'Timed out reading inventory result.' }
            $ParentPhase = 'complete'
            $Failure = 'none'
        } else {
            if ($Child.ExitCode -ne 0) { throw "Worker failed (exit $($Child.ExitCode))." }
            $File = Get-Item -LiteralPath $OutputFile -ErrorAction Stop
            if ($File.Length -gt 4MB -or $File.LinkType) { throw 'Oversized or unsafe consumer evidence.' }
            $Receipt = Read-DLLPickleReceipt $OutputFile
            $Elapsed = $Timer.ElapsedMilliseconds
            if ($Elapsed -ge $Budget) { throw 'Timed out reading worker receipt.' }
            Assert-DLLPickleTransportTime $Elapsed
            if ($Request.Nonce) { $Request.TransportMilliseconds = $Elapsed }
            $Receipt
        }
    } catch {
        if (!$Snapshot) { throw }
        if ($ParentPhase -eq 'parse' -and $Timer.ElapsedMilliseconds -ge $Budget) {
            $Failure = 'timeout'
            throw 'Timed out reading inventory result.'
        }
        if ($Failure -in 'launch','transport','invalid-progress','invalid-result') {
            throw "Inventory snapshot failed ($Failure)."
        }
        throw
    } finally {
        if ($Snapshot) {
            $ExitStatus = 'unknown'
            try { if ($Child -and $Child.HasExited) { $ExitStatus = $Child.ExitCode } } catch { $ExitStatus = 'unknown' }
            $ChildPhase = $ObservedPS = $ObservedTFM = 'unknown'
            try {
                if (!$Marker -and $Progress) {
                    $Marker = Read-DLLPickleSnapshotProgress -Stream $Progress -Token $Token -Sequence $Sequence
                }
                if ($Marker) {
                    $ChildPhase = $Marker.Phase
                    $ObservedPS = $Marker.PowerShell
                    $ObservedTFM = $Marker.Framework
                }
            } catch { $ChildPhase = 'unavailable' }
            foreach ($Resource in $Progress, $ResultStream, $Child) {
                try { if ($Resource) { $Resource.Dispose() } }
                catch { if ($Failure -eq 'none') { $Failure = 'cleanup' } }
            }
            if ($Failure -eq 'none' -and $Timer.ElapsedMilliseconds -ge $Budget) { $Failure = 'timeout' }
            $Line = "Inventory module=$Name parent=$ParentPhase child=$ChildPhase failure=$Failure " +
                "expectedPS=$ExpectedPS observedPS=$ObservedPS expectedTFM=$ExpectedTFM observedTFM=$ObservedTFM " +
                "elapsedMs=$($Timer.ElapsedMilliseconds) exit=$ExitStatus"
            try { Microsoft.PowerShell.Utility\Write-Host $Line }
            catch { if ($Failure -eq 'none') { throw 'Inventory reporting failed.' } }
            if ($Failure -eq 'cleanup') { throw 'Inventory cleanup failed.' }
            if ($Failure -eq 'timeout' -and $ParentPhase -eq 'complete') { throw 'Timed out completing inventory.' }
        } elseif ($Child) { $Child.Dispose() }
    }
    if ($Snapshot) {
        if ($Timer.ElapsedMilliseconds -ge $Budget) { throw 'Timed out completing inventory.' }
        $Rows
    }
}

function Read-DLLPickleReceipt {
    <# .SYNOPSIS
    Reject duplicate or case-colliding JSON properties before PowerShell can collapse them.
    #>
    param([string]$Path)
    $Text = [IO.File]::ReadAllText($Path, [Text.UTF8Encoding]::new($false, $true))
    $Document = [Text.Json.JsonDocument]::Parse([string]$Text, [Text.Json.JsonDocumentOptions]::new())
    try {
        $Pending = [Collections.Generic.Stack[Text.Json.JsonElement]]::new()
        $Pending.Push($Document.RootElement)
        while ($Pending.Count) {
            $Node = $Pending.Pop()
            if ($Node.ValueKind -eq 'Object') {
                $Seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($Property in $Node.EnumerateObject()) {
                    if (!$Seen.Add($Property.Name)) { throw 'Duplicate receipt key.' }
                    if ($Property.Value.ValueKind -in 'Object','Array') { $Pending.Push($Property.Value) }
                }
            } elseif ($Node.ValueKind -eq 'Array') {
                foreach ($Value in $Node.EnumerateArray()) {
                    if ($Value.ValueKind -in 'Object','Array') { $Pending.Push($Value) }
                }
            }
        }
    } finally { $Document.Dispose() }
    $Text | ConvertFrom-Json -AsHashtable -Depth 32
}

function Assert-DLLPickleConsumerSuite {
    <# .SYNOPSIS
    Revalidates all case results in order before accepting a digest.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Suite, [Parameter(Mandatory)]$Source)
    $Expected = @(Get-DLLPickleConsumerCase)
    if ($Suite.ProfileKey -cne $Source.ProfileKey -or $Suite.Cases.Count -ne $Expected.Count -or
        (Get-DLLPickleConsumerDigest $Suite.Fixtures) -cne (Get-DLLPickleConsumerDigest (Get-DLLPickleConsumerFixture))) {
        throw 'Incomplete, substituted or stale consumer suite.'
    }
    for ($Index = 0; $Index -lt $Expected.Count; $Index++) {
        Assert-DLLPickleConsumerCoverage -Result $Suite.Cases[$Index] -Case $Expected[$Index] -RuntimeProfile $Source.Profile
    }
}

function Test-DLLPickleConsumerReport {
    <# .SYNOPSIS
    Recomputes the consumer and full scenario fingerprints from the raw reports.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Report, [Parameter(Mandatory)]$Source)
    if (!$Report.Passed -or $Report.ConsumerError -or !$Report.ConsumerSuite) { throw 'Missing or failed consumer evidence.' }
    Assert-DLLPickleConsumerSuite $Report.ConsumerSuite $Source
    $Digest = Get-DLLPickleConsumerDigest $Report.ConsumerSuite
    $Fingerprint = Get-DLLPickleScenarioFingerprint -ProfileKey $Source.ProfileKey -Scenario $Report.Scenarios -ConsumerDigest $Digest
    if ($Fingerprint -cne $Report.ScenarioFingerprint) { throw 'Stale consumer scenario fingerprint.' }
    $Digest
}
