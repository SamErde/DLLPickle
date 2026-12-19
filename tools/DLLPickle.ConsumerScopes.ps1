# Only the fixed requester bytes and corresponding finite scopes are covered.
# No inference of signature closure, owner approval or activation from a successful read.
function Get-DLLPickleScope {
    <# .SYNOPSIS
    Verify independent test data, including the enclosing chains and signature blobs.
    #>
    $Text = [IO.File]::ReadAllText("$PSScriptRoot/consumer-scopes.v1.json").Replace([string][char]13, '')
    $Digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Text)))
    if ($Digest -cne '814D33BBE687B91BCF8E6DEA9121DE65D86A752E7323E5B0AECC9034015CDE2B') { throw 'Changed scope data.' }
    $Text | ConvertFrom-Json -AsHashtable
}

function Get-DLLPickleRuntimeScope {
    <# .SYNOPSIS
    Select one reviewed host file, even when two platforms share an assembly identity and MVID.
    #>
    param($Scopes, $Runtime)
    $Id = "$($Runtime.PowerShellVersion)-$($Runtime.Platform)-$($Runtime.Architecture)"
    $Path = "runtime/$Id/System.Security.Cryptography.Pkcs.dll"
    $Selected = @($Scopes.Values | Where-Object path -CEQ $Path)
    if ($Selected.Count -ne 1 -or "$Id-host" -cnotin $Scopes.psbase.Keys -or
        $Scopes["$Id-host"].path -cne $Path) { throw 'Missing or ambiguous runtime scope.' }
    $Selected[0]
}

function Get-DLLPickleAssetKey {
    <# .SYNOPSIS
    Retain package and version even for identical files in multiple roots.
    #>
    param([string]$Asset)
    $Prefix, $Path = $Asset.Split('/', 2)
    $Base = switch ($Prefix) {
        'bundle' { "bundle/$($Request.Profile.TargetFramework)" }
        'runtime' { "runtime/$($Request.Profile.PowerShellVersion)-$($Request.Profile.Platform)-$($Request.Profile.Architecture)" }
        'exchange' { "ExchangeOnlineManagement/$($Request.Exchange)/netCore" }
        'graph' { "Microsoft.Graph.Authentication/$($Request.Graph)" }
        'az' { "Az.Accounts/$($Request.AzVersion)" }
        'teams' { "MicrosoftTeams/$($Request.TeamsVersion)" }
        default { throw 'Unknown package.' }
    }
    "$Base/$Path"
}

function Get-DLLPickleScopeScan {
    <# .SYNOPSIS
    Read metadata from the selected requester. The pinned PE digest also binds the complete table and all zero sets.
    #>
    param($Assembly, $Expected)
    $ActualPath = Get-DLLPickleAssetKey (Get-BindingAsset $Assembly.Location)
    $Digest = Get-BindingHash $Assembly.Location
    if ($Digest -cne $Expected.sha256 -or $ActualPath -cne $Expected.path) { throw 'Unknown requester.' }
    $Context = [Runtime.Loader.AssemblyLoadContext]::GetLoadContext($Assembly)
    $Owner = if ($ActualPath -cmatch '^Microsoft.Graph.Authentication/[^/]+/Dependencies/') {
        'Microsoft.Graph.Authentication'
    } elseif ($ActualPath -cmatch '^Az.Accounts/[^/]+/lib/') { 'AzSharedAssemblyLoadContext' } else { 'Default' }
    $Contexts = @([Runtime.Loader.AssemblyLoadContext]::All | Where-Object Name -CEQ $Owner)
    $Stream = [IO.File]::OpenRead($Assembly.Location)
    try {
        $Reader = [Reflection.PortableExecutable.PEReader]::new($Stream)
        $Meta = [Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($Reader)
        $Definition = $Meta.GetAssemblyDefinition()
        if ($Meta.GetGuid($Meta.GetModuleDefinition().Mvid) -ne $Assembly.ManifestModule.ModuleVersionId -or
            $Meta.GetString($Definition.Name) -cne $Expected.assembly[0] -or $Definition.Version.ToString() -cne $Expected.assembly[1]) {
            throw 'Different loaded requester.'
        }
        $Types = @{}
        $Parents = [ordered]@{}
        $Index = 0
        $TypeList = @(foreach ($Handle in $Meta.TypeReferences) {
            $Index++
            $Ref = $Meta.GetTypeReference($Handle)
            $Scope = $Ref.ResolutionScope
            $Parent = [Reflection.Metadata.Ecma335.MetadataTokens]::GetToken($Scope)
            $Row = $Parent -band 0x00ffffff
            if ($Scope.Kind -eq 'AssemblyReference') {
                $Reference = $Meta.GetAssemblyReference([Reflection.Metadata.AssemblyReferenceHandle]$Scope)
                $Family = $Meta.GetString($Reference.Name)
                if ($Family -cnotin $Expected.scope) { continue }
                $Name = "$Family/$($Reference.Version)/$($Meta.GetString($Ref.Namespace)).$($Meta.GetString($Ref.Name))"
                $Coded = 4 * $Row + 2
            } elseif ($Scope.Kind -eq 'TypeReference' -and $Types.ContainsKey($Parent)) {
                $Name = "$($Types[$Parent])+$($Meta.GetString($Ref.Name))"
                $Coded = 4 * $Row + 3
            } else { continue }
            $Token = 0x01000000 + $Index
            $Types[$Token] = $Name
            $Parents[[string]$Token] = $Coded
            "$Token $Name"
        })
        $Index = 0
        $SpecialRoots = @{}
        foreach ($Item in $Expected.special) { $SpecialRoots[[int]$Item[0]] = $Item }
        $Special = [Collections.Generic.List[object]]::new()
        $Members = @(foreach ($Handle in $Meta.MemberReferences) {
            $Index++
            $Member = $Meta.GetMemberReference($Handle)
            $Parent = [Reflection.Metadata.Ecma335.MetadataTokens]::GetToken($Member.Parent)
            $Token = 0x0a000000 + $Index
            if ($Types.ContainsKey($Parent)) {
                "$Token $Parent $($Meta.GetString($Member.Name)) $([Convert]::ToHexString($Meta.GetBlobBytes($Member.Signature)))"
            } elseif ($Member.Parent.Kind -eq 'TypeSpecification') {
                $Match = $SpecialRoots[$Token]
                if (!$Match) { continue }
                $Spec = $Meta.GetTypeSpecification([Reflection.Metadata.TypeSpecificationHandle]$Member.Parent)
                $SpecHex = [Convert]::ToHexString($Meta.GetBlobBytes($Spec.Signature)).ToLowerInvariant()
                $Signature = [Convert]::ToHexString($Meta.GetBlobBytes($Member.Signature)).ToLowerInvariant()
                $Special.Add(@($Token, $Parent, $Match[2], $SpecHex, $Meta.GetString($Member.Name), $Signature))
            }
        })
        $Exports = [Collections.Generic.List[object]]::new()
        foreach ($Handle in $Meta.ExportedTypes) {
            $Export = $Meta.GetExportedType($Handle)
            $Destination = $Meta.GetAssemblyReference([Reflection.Metadata.AssemblyReferenceHandle]$Export.Implementation)
            $Exports.Add(@("$($Meta.GetString($Export.Namespace)).$($Meta.GetString($Export.Name))", [int]$Export.Attributes,
                "$($Meta.GetString($Destination.Name))/$($Destination.Version)"))
        }
        $Scan = @{
            path = $ActualPath; sha256 = $Digest; Scanned = $true
            SameContext = ($Contexts.Count -eq 1 -and [object]::ReferenceEquals($Contexts[0], $Context))
            typeList = $TypeList; parentScope = $Parents; memberList = $Members; special = $Special.ToArray()
            exports = $Exports.ToArray(); assembly = $Expected.assembly; scope = $Expected.scope; refs = $Expected.refs
        }
        Assert-DLLPickleScan $Expected $Scan
    } finally {
        if ($Reader) { $Reader.Dispose() }
        $Stream.Dispose()
    }
}

function Read-DLLPickleEdge {
    <# .SYNOPSIS
    Resolve exact tokens on actual requesters. Record failures independently, including downstream absences.
    #>
    param([string]$Phase)
    $Scopes = Get-DLLPickleScope
    $HostFile = Get-DLLPickleRuntimeScope $Scopes $Request.Profile
    $Loaded = @{}
    foreach ($Assembly in [AppDomain]::CurrentDomain.GetAssemblies()) {
        if ($Assembly.IsDynamic -or !$Assembly.Location) { continue }
        try { $Key = Get-DLLPickleAssetKey (Get-BindingAsset $Assembly.Location) } catch { continue }
        if (!$Loaded.ContainsKey($Key)) { $Loaded[$Key] = @() }
        $Loaded[$Key] += $Assembly
    }
    foreach ($Entry in $Scopes.GetEnumerator()) {
        $Expected = $Entry.Value
        $Key = $Expected.path
        if ($Key -like 'ExchangeOnlineManagement/*' -and !$Key.StartsWith("ExchangeOnlineManagement/$($Request.Exchange)/")) { continue }
        if ($Key -like 'Microsoft.Graph.Authentication/*' -and !$Key.StartsWith("Microsoft.Graph.Authentication/$($Request.Graph)/")) { continue }
        if ($Key -like 'bundle/*' -and !$Key.StartsWith("bundle/$($Request.Profile.TargetFramework)/")) { continue }
        if ($Key -like 'runtime/*' -and $Key -cne $HostFile.path) { continue }
        if ($Key -like 'Az.Accounts/*' -and !$Request.Order.Contains('A')) { continue }
        if ($Key -like 'MicrosoftTeams/*' -and !$Request.Order.Contains('T')) { continue }
        $Edges = [Collections.Generic.List[object]]::new()
        $Record = [ordered]@{ Phase = $Phase; Scope = $Entry.Key; Path = $Key; State = 'not-loaded'; Edges = $Edges }
        $Evidence.Scopes.Add($Record)
        if (!$Loaded.ContainsKey($Key)) { continue }
        try {
            $Candidates = @($Loaded[$Key] | Where-Object { $_ })
            if ($Candidates.Count -ne 1) { throw 'Ambiguous requester.' }
            $Assembly = $Candidates[0]
            $Record.Identity = $Assembly.FullName
            $Record.Hash = Get-BindingHash $Assembly.Location
            $Record.Context = [Runtime.Loader.AssemblyLoadContext]::GetLoadContext($Assembly).Name
            Get-DLLPickleScopeScan $Assembly $Expected
            $Record.State = 'scanned'
        } catch {
            $Record.State = 'unverified'
            $Record.Line = $_.InvocationInfo.ScriptLineNumber
            $Failures.Add("Requester $Key unverified")
            continue
        }
        $Targets = @{}
        $Tokens = @($Expected.typeList + $Expected.memberList) + @($Expected.special | ForEach-Object { "$($_[0]) $($_[1]) $($_[4])" })
        foreach ($Item in $Tokens) {
            $Parts = $Item.Split(' ')
            $Value, $Parent, $Name = $Parts[0], $Parts[1], $Parts[2]
            $Token = [int]$Value
            $Edge = [ordered]@{ Token = $Token }
            $Edges.Add($Edge)
            try {
                $Operation = 'resolve-type'
                if ($Token -lt 0x02000000) {
                    $Type = $Assembly.ManifestModule.ResolveType($Token)
                    $Targets[$Value] = $Type
                    if ($Type.FullName -cne $Parent.Split('/')[2]) { throw 'Type name mismatch.' }
                } else {
                    $Operation = if ([int]$Parent -ge 0x1b000000) { 'resolve-typespec-member-without-context' } else { 'resolve-member' }
                    $Member = $Assembly.ManifestModule.ResolveMember($Token)
                    $Type = $Member.DeclaringType
                    $Edge.Signature = $Member.ToString()
                    $Edge.Definition = $Member.MetadataToken
                    $Declared = if ($Targets[$Parent]) { $Targets[$Parent] } else { $Assembly.ManifestModule.ResolveType([int]$Parent) }
                    if ($Member.Name -cne $Name -or !$Type.IsAssignableFrom($Declared)) { throw 'Member mismatch.' }
                }
                $Operation = 'check-provider'
                $Provider = $Type.Assembly
                $Context = [Runtime.Loader.AssemblyLoadContext]::GetLoadContext($Provider)
                $Edge.Owner = Get-BindingAsset $Provider.Location
                $Edge.Hash = Get-BindingHash $Provider.Location
                $Edge.Identity = $Provider.FullName
                $Edge.Context = $Context.Name
                $Edge.SameContext = [object]::ReferenceEquals($Context, [Runtime.Loader.AssemblyLoadContext]::GetLoadContext($Assembly))
                $Edge.SameInstance = [object]::ReferenceEquals($Provider, $Context.LoadFromAssemblyName($Provider.GetName()))
                if (!$Edge.SameInstance) { throw 'Changed provider.' }
            } catch {
                $Cause = $_.Exception.GetBaseException()
                $Edge.Operation = $Operation
                $Edge.Error = '{0}:0x{1:X8}' -f $Cause.GetType().Name, $Cause.HResult
                $Failures.Add("Edge $Key $Token $($Edge.Error)")
            }
        }
    }
}
