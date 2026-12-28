<#
.SYNOPSIS
Resolves the requesting assembly's metadata references in one isolated, noninteractive child.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RequestPath,
    [Parameter(Mandatory)][string]$ResultPath
)

$ErrorActionPreference = 'Stop'
$Request = Get-Content -LiteralPath $RequestPath -Raw | ConvertFrom-Json
. "$PSScriptRoot/DLLPickle.Collection.ps1"
. "$PSScriptRoot/DLLPickle.ConsumerScopes.ps1"
$DefaultContext = [Runtime.Loader.AssemblyLoadContext]::Default
$Bundle = Split-Path $Request.Manifest
$TfmRoot = Join-Path $Bundle "bin/$($Request.Profile.TargetFramework)"
$Exchange = Join-Path $Request.ExchangeRoot 'netCore'
$Rows = [Collections.Generic.List[object]]::new()
$Failures = [Collections.Generic.List[string]]::new()
$Evidence = [ordered]@{
    Id = $Request.Id
    Commands = [Collections.Generic.List[object]]::new()
    Transitions = [Collections.Generic.List[object]]::new()
    Phases = [Collections.Generic.List[string]]::new()
    Scopes = [Collections.Generic.List[object]]::new()
    PowerShell = $PSVersionTable.PSVersion.ToString()
    Clr = [Environment]::Version.ToString()
    Platform = if ($IsWindows) { 'windows' } elseif ($IsLinux) { 'linux' } else { 'macos' }
    Architecture = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString().ToLowerInvariant()
    Rows = $Rows
    Failures = $Failures
}
$Roots = [ordered]@{
    runtime = $PSHOME
    bundle = $TfmRoot
    exchange = $Exchange
    graph = $Request.GraphRoot
    teams = $Request.TeamsRoot
    az = $Request.AzRoot
    modules = $Request.ModuleCache
}
$Hashes = @{}
$ScopedNames = @((Get-DLLPickleScope).Values | ForEach-Object { $_.assembly[0] } | Sort-Object -Unique)
$Evidence.Snapshots = [Collections.Generic.List[object]]::new()

function Write-BindingSnapshot {
    <# .SYNOPSIS
    Captures loaded identity owners without provoking further assembly loads.
    #>
    param([string]$Step, [switch]$Transition)
    $Observed = foreach ($Context in [Runtime.Loader.AssemblyLoadContext]::All) {
        foreach ($Assembly in $Context.Assemblies) {
            $Name = $Assembly.GetName().Name
            if ($Name -notin $ScopedNames -and $Name -notmatch '^(Microsoft\.Identity|System\.Identity|Azure\.(Core|Identity)$|System\.ClientModel$|Microsoft\.Bcl\.Cryptography$|System\.Formats\.Asn1$|System\.Security\.Cryptography\.(Pkcs|ProtectedData)$)') { continue }
            [pscustomobject]@{
                Context = $Context.Name
                Identity = $Assembly.FullName
                Asset = Get-BindingAsset $Assembly.Location
                Hash = Get-BindingHash $Assembly.Location
            }
        }
    }
    $History = if ($Transition) { ,$Evidence.Transitions } else { ,$Evidence.Snapshots }
    $History.Add([pscustomobject]@{ Step = $Step; Assets = @($Observed | Sort-Object Context, Identity, Asset) })
}

function Get-BindingAsset {
    <# .SYNOPSIS
    Identifies the actual file relative to a known package or host.
    #>
    param([string]$Path)
    if (!$Path) { throw 'Assembly has no file.' }
    foreach ($Entry in $Roots.GetEnumerator()) {
        if (!$Entry.Value) { continue }
        $Relative = [IO.Path]::GetRelativePath($Entry.Value, $Path).Replace('\', '/')
        if (!$Relative.StartsWith('../') -and ![IO.Path]::IsPathRooted($Relative)) {
            return "$($Entry.Key)/$Relative"
        }
    }
    throw "Unknown origin for $(Split-Path $Path -Leaf)"
}

function Get-BindingHash {
    <# .SYNOPSIS
    Hashes each selected file once per child.
    #>
    param([string]$Path)
    if (!$Hashes.ContainsKey($Path)) { $Hashes[$Path] = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
    $Hashes[$Path]
}

function Add-BindingRow {
    <# .SYNOPSIS
    Records a request, including failed attempts and type forwarding.
    #>
    param($Requester, $Requested, $TypeName, $Context, $Provider, $Stage, $Token)
    $Row = [ordered]@{
        Stage = $Stage
        Requester = Get-BindingAsset $Requester.Location
        RequesterHash = Get-BindingHash $Requester.Location
        Requested = $Requested.FullName
        TypeName = $TypeName
        Owner = $Provider
        Context = $Context.Name
    }
    try {
        $Bound = if ($Token) {
            $Type = $Requester.ManifestModule.ResolveType($Token)
            if ($Type.FullName -cne $TypeName) { throw 'Resolved a different type.' }
            $Type.Assembly
        } else {
            $Context.LoadFromAssemblyName($Requested)
        }
        $Row.ActualContext = [Runtime.Loader.AssemblyLoadContext]::GetLoadContext($Bound).Name
        $Row.SameContext = [object]::ReferenceEquals([Runtime.Loader.AssemblyLoadContext]::GetLoadContext($Bound), $Context)
        $Instances = @($Context.Assemblies | Where-Object FullName -CEQ $Bound.FullName)
        $Row.SameInstance = $Instances.Count -eq 1 -and [object]::ReferenceEquals($Bound, $Instances[0])
        $Row.Resolved = $Bound.FullName
        $Row.Asset = Get-BindingAsset $Bound.Location
        $Row.Hash = Get-BindingHash $Bound.Location
        $Actual = $Bound.GetName()
        if ($Provider) {
            $RootKey, $Relative = $Provider.Split('/', 2)
            $ExpectedFile = Join-Path $Roots[$RootKey] ("$Relative/$($Requested.Name).dll".TrimStart('/'))
            if ($Row.Hash -cne (Get-BindingHash $ExpectedFile)) { throw 'Unexpected provider content.' }
        }
        $Row.Forwarded = $Actual.Name -ne $Requested.Name
        if ($Row.Forwarded) {
            if ($Stage -ne 'Crypto' -or !$Row.Asset.StartsWith('runtime/')) { throw 'Unexpected forwarded identity.' }
            # A framework type can be forwarded through a facade. Verify that facade as well.
            $Facade = $Context.LoadFromAssemblyName($Requested)
            if ($Facade.GetType($TypeName, $true) -ne $Type) { throw 'Forwarder target mismatch.' }
            $Row.Facade = Get-BindingAsset $Facade.Location
            $Row.FacadeHash = Get-BindingHash $Facade.Location
            $Row.FacadeIdentity = $Facade.FullName
            $Actual = $Facade.GetName()
            if ([Runtime.Loader.AssemblyLoadContext]::GetLoadContext($Facade) -ne $Context) { throw 'Wrong facade context.' }
        }
        if (!$Row.SameContext -or !$Row.SameInstance) { throw 'Unexpected load context or instance.' }
        if ($Actual.Name -ne $Requested.Name -or $Actual.Version -lt $Requested.Version -or
            $Actual.CultureName -ne $Requested.CultureName -or
            ($Actual.GetPublicKeyToken() -join '.') -ne ($Requested.GetPublicKeyToken() -join '.')) {
            throw 'Incompatible assembly identity.'
        }
        if ($Provider -and $Row.Asset -cne "$Provider/$($Requested.Name).dll") { throw 'Wrong provider file.' }
    } catch {
        $Exception = $_.Exception.GetBaseException()
        $Row.Failure = '{0} 0x{1:X8}' -f $Exception.GetType().Name, $Exception.HResult
        $Failures.Add("$Stage $TypeName $($Row.Failure)")
    }
    $Rows.Add([pscustomobject]$Row)
}

function Read-ConsumerReference {
    <# .SYNOPSIS
    Selects TypeRefs by AssemblyRef scope and resolves via the real requesting module.
    #>
    param($Requester, [string[]]$Names, [string]$Stage, [string]$Provider)
    $Stream = [IO.File]::OpenRead($Requester.Location)
    try {
        $Reader = [Reflection.PortableExecutable.PEReader]::new($Stream)
        $Metadata = [Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($Reader)
        $Index = 0
        foreach ($Handle in $Metadata.TypeReferences) {
            $Index++
            $Ref = $Metadata.GetTypeReference($Handle)
            if ($Ref.ResolutionScope.Kind -ne 'AssemblyReference') { continue }
            $Scope = $Metadata.GetAssemblyReference([Reflection.Metadata.AssemblyReferenceHandle]$Ref.ResolutionScope)
            $Name = $Metadata.GetString($Scope.Name)
            if ($Name -notin $Names) { continue }
            $Requested = @($Requester.GetReferencedAssemblies() | Where-Object Name -EQ $Name)
            if ($Requested.Count -ne 1) { throw "Ambiguous reference to $Name." }
            $TypeName = $Metadata.GetString($Ref.Namespace) + '.' + $Metadata.GetString($Ref.Name)
            Add-BindingRow -Requester $Requester -Requested $Requested[0] -TypeName $TypeName -Context $DefaultContext -Provider $Provider -Stage $Stage -Token (0x01000000 + $Index)
        }
    } finally {
        if ($Reader) { $Reader.Dispose() }
        $Stream.Dispose()
    }
}

function Get-DefaultConsumer {
    <# .SYNOPSIS
    Rejects missing, ambiguous or substituted consumers.
    #>
    param([string]$Name, [string]$Provider)
    $Found = @($DefaultContext.Assemblies | Where-Object { $_.GetName().Name -eq $Name })
    if ($Found.Count -ne 1 -or (Get-BindingAsset $Found[0].Location) -cne "$Provider/$Name.dll") {
        throw "Missing or substituted requester $Name."
    }
    $Found[0]
}

function Test-PrivateDependency {
    <# .SYNOPSIS
    Requires the private context itself to return its own pinned dependency.
    #>
    param([string]$ContextName, [string]$Root, [string]$Provider, [string[]]$Names)
    $Contexts = @([Runtime.Loader.AssemblyLoadContext]::All | Where-Object Name -EQ $ContextName)
    if ($Contexts.Count -ne 1 -or $Contexts[0] -eq $DefaultContext) { throw "Missing or ambiguous $ContextName." }
    $AnchorName = if ($ContextName -eq 'AzSharedAssemblyLoadContext') { 'Azure.Core' } else { 'Microsoft.Graph.Authentication.Core' }
    $Anchor = @($Contexts[0].Assemblies | Where-Object { $_.GetName().Name -ceq $AnchorName })
    if ($Anchor.Count -ne 1) { throw 'Missing or ambiguous private context anchor.' }
    foreach ($Name in $Names) {
        $Path = Join-Path $Root "$Name.dll"
        $Identity = [Reflection.AssemblyName]::GetAssemblyName($Path)
        Add-BindingRow -Requester $Anchor[0] -Requested $Identity -TypeName $Name -Context $Contexts[0] -Provider $Provider -Stage 'Private' -Token 0
    }
}

function Invoke-ObservedCommand {
    <# .SYNOPSIS
    Use fixed commands only. Record lookup, actual origin, completion and all errors separately.
    #>
    param([string]$Module, [string]$Root, [switch]$Activation)
    $Target, $Text = switch ($Module) {
        'Microsoft.Graph.Authentication' { 'Connect-MgGraph', 'Get-Command Connect-MgGraph | Out-Null' }
        'Az.Storage' { 'Get-AzStorageAccount', 'Get-Command Get-AzStorageAccount | Out-Null' }
        'Az.Accounts' { 'Get-AzContext', 'Get-AzContext -ErrorAction SilentlyContinue | Out-Null' }
        'MicrosoftTeams' { 'Get-Team', 'Get-Team -ErrorAction SilentlyContinue | Select-Object -First 1 | Out-Null' }
        'ExchangeOnlineManagement' { 'Get-ConnectionInformation', 'Get-ConnectionInformation -ErrorAction SilentlyContinue | Out-Null' }
        default { throw 'Unreviewed command.' }
    }
    $Item = [ordered]@{ Module = $Module; Target = $Target; Activated = $Activation.IsPresent; State = 'lookup' }
    $Evidence.Commands.Add($Item)
    if (!$Activation -and $PolicyCommands[$Module] -cne $Text) { throw 'Unreviewed command text.' }
    $Error.Clear()
    $Command = Microsoft.PowerShell.Core\Get-Command $Target -ErrorAction Stop
    $Item.Source = $Command.ModuleName
    $Item.Version = $Command.Module.Version.ToString()
    $Path = [IO.Path]::GetRelativePath($Root, $Command.Module.ModuleBase).Replace('\','/')
    $Item.InRoot = ($Path -ne '..' -and !$Path.StartsWith('../') -and ![IO.Path]::IsPathRooted($Path))
    if (!$Item.InRoot -or $Command.ModuleName -cne $Module -or $Command.CommandType -notin 'Cmdlet','Function') {
        throw 'Shadowed command.'
    }
    $Item.State = 'execute'
    $ObservedErrors = @()
    try {
        switch ($Target) {
            'Get-ConnectionInformation' {
                if ($Activation) { & $Command -ErrorAction Stop -ErrorVariable +ObservedErrors | Out-Null }
                else { & $Command -ErrorAction SilentlyContinue -ErrorVariable +ObservedErrors | Out-Null }
            }
            'Get-Team' { & $Command -ErrorAction SilentlyContinue -ErrorVariable +ObservedErrors | Select-Object -First 1 | Out-Null }
            'Get-AzContext' { & $Command -ErrorAction SilentlyContinue -ErrorVariable +ObservedErrors | Out-Null }
        }
    } catch {
        $ObservedErrors += $_
        if ($Target -cne 'Get-Team') { throw }
    } finally {
        $AllErrors = @($ObservedErrors) + @($Error)
        $Exceptions = @(foreach ($Record in $AllErrors) {
            if ($Record -is [Exception]) { $Record }
            elseif ($Record.Exception) { $Record.Exception }
            else { throw 'Unverifiable error record.' }
        })
        $Item.Errors = @($Exceptions | ForEach-Object { '{0}:0x{1:X8}' -f $_.GetType().Name, $_.HResult })
        Assert-DLLPickleCommandError $Target @($Exceptions | ForEach-Object { $_.Message })
        $Item.ErrorDisposition = if ($Exceptions.Count) { 'teams-not-connected' } else { 'none' }
    }
    $Item.State = 'complete'
    Write-BindingSnapshot "command/$Target" -Transition
}

function Invoke-OriginalOrder {
    <# .SYNOPSIS
    Retain forced imports, exact scenario order and tracked assemblies. No catch-all for #174.
    #>
    $env:PSModulePath = $Request.ModuleCache, (Join-Path $PSHOME 'Modules') -join [IO.Path]::PathSeparator
    $PolicyCommands = @{}
    foreach ($Rule in (Get-Content "$PSScriptRoot/../build/dependency-policy.json" -Raw | ConvertFrom-Json).monitoredModules) {
        $PolicyCommands[$Rule.name] = $Rule.deterministicProbeCommand
    }
    foreach ($Module in $Request.Order) {
        $Path = $Request.Manifests.$Module
        $Evidence.Phases.Add("import/$Module")
        Import-Module -Name $Path -Force -ErrorAction Stop
        $Seen = @(Get-Module -Name $Module)
        if ($Seen.Count -ne 1 -or $Seen[0].ModuleBase -ne (Split-Path $Path)) { throw 'Wrong original import.' }
        Write-BindingSnapshot "import/$Module" -Transition
    }
    foreach ($Module in $Request.Order) {
        Invoke-ObservedCommand $Module (Split-Path $Request.Manifests.$Module)
    }
    $Tracked = @(& "$PSScriptRoot/Get-DLLPickleLoadedTrackedAssembly.ps1" -PolicyPath "$PSScriptRoot/../build/dependency-policy.json")
    if (!$Tracked.Count) { throw 'Missing tracked snapshot.' }
    $Evidence.Tracked = @($Tracked | Select-Object Name, Version, FullName, Alc, IsCollectible, Sha256, Platform, Architecture)
    Write-BindingSnapshot 'final' -Transition
}

function Invoke-BindingStep {
    <# .SYNOPSIS
    Preserve active step-local probes and reuse them after passive import snapshots.
    #>
    param([string]$Step)
    $Evidence.Phases.Add("probe/$Step")
    switch ($Step) {
        'G' {
            Invoke-ObservedCommand 'Microsoft.Graph.Authentication' $Request.GraphRoot -Activation
            $Deps = Join-Path $Request.GraphRoot 'Dependencies'
            Test-PrivateDependency -ContextName 'Microsoft.Graph.Authentication' -Root "$Deps/Core" -Provider 'graph/Dependencies/Core' -Names @('Microsoft.Identity.Client', 'Azure.Core')
            Test-PrivateDependency -ContextName 'Microsoft.Graph.Authentication' -Root $Deps -Provider 'graph/Dependencies' -Names @('Microsoft.IdentityModel.Abstractions', 'System.ClientModel')
        }
        'A' {
            Test-PrivateDependency -ContextName 'AzSharedAssemblyLoadContext' -Root "$($Request.AzRoot)/lib/netstandard2.0" -Provider 'az/lib/netstandard2.0' -Names @('Azure.Core', 'Microsoft.Identity.Client.Extensions.Msal')
        }
        'T' {
            $Teams = Get-DefaultConsumer 'Microsoft.TeamsCmdlets.PowerShell.Connect' 'teams/netcoreapp3.1'
            $Owner = if ($Request.Preload) { 'bundle' } else { 'teams/netcoreapp3.1' }
            Read-ConsumerReference -Requester $Teams -Names @('Microsoft.Identity.Client') -Stage 'Teams' -Provider $Owner
        }
        'E' {
            Invoke-ObservedCommand 'ExchangeOnlineManagement' $Request.ExchangeRoot -Activation
            $Owner = if ($Request.Preload) { 'bundle' } else { 'exchange' }
            foreach ($Suffix in 'AdminApiProvider', 'ExoPowershellGalleryModule') {
                $Consumer = Get-DefaultConsumer "Microsoft.Exchange.Management.$Suffix" 'exchange'
                Read-ConsumerReference -Requester $Consumer -Names $IdentityNames -Stage 'Exchange' -Provider $Owner
            }
            $Tokens = $DefaultContext.Assemblies | Where-Object { $_.GetName().Name -eq 'Microsoft.IdentityModel.Tokens' }
            if ($Tokens) { Read-ConsumerReference -Requester $Tokens -Names @('Microsoft.Bcl.Cryptography') -Stage 'Crypto' -Provider '' }
            $Pkcs = $DefaultContext.LoadFromAssemblyName([Reflection.AssemblyName]::new('System.Security.Cryptography.Pkcs'))
            $Evidence.Pkcs = Get-BindingAsset $Pkcs.Location
            $Evidence.PkcsHash = Get-BindingHash $Pkcs.Location
            Read-ConsumerReference -Requester $Pkcs -Names @('Microsoft.Bcl.Cryptography') -Stage 'Crypto' -Provider ''
        }
    }
    Write-BindingSnapshot "probe/$Step" -Transition
}

try {
    if ([Environment]::ProcessPath -ne $Request.Executable) { throw 'Wrong executable.' }
    $Evidence.Phases.Add('host')
    $RuntimeProfile = $Request.Profile
    if ($Evidence.PowerShell -ne $RuntimeProfile.PowerShellVersion -or $Evidence.Clr -ne $RuntimeProfile.DotNetVersion -or
        $Evidence.Architecture -ne $RuntimeProfile.Architecture -or $Evidence.Platform -ne $RuntimeProfile.Platform -or
        "net$([Environment]::Version.Major).0" -ne $RuntimeProfile.TargetFramework) { throw 'Unexpected stock host.' }
    $env:PSModulePath = Join-Path $PSHOME 'Modules'
    $ConfigHome = [Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)
    if (!$ConfigHome -or ![IO.Path]::GetFullPath($ConfigHome).StartsWith((Split-Path $RequestPath -Parent) + [IO.Path]::DirectorySeparatorChar)) {
        throw 'The host did not isolate its application data.'
    }
    $IdentityNames = 'Microsoft.Identity.Client', 'Microsoft.Identity.Client.Broker', 'Microsoft.IdentityModel.Tokens', 'System.IdentityModel.Tokens.Jwt'
    if (@($DefaultContext.Assemblies | Where-Object { $_.GetName().Name -in $IdentityNames }).Count) {
        throw 'Child started with identity assemblies loaded.'
    }
    Write-BindingSnapshot 'start'
    if ($Request.Preload) {
        $Evidence.Phases.Add('preload')
        Import-Module -Name $Request.Manifest -ErrorAction Stop
        $Imports = @(Import-DPLibrary -SuppressLogo -ErrorAction Stop)
        $Evidence.FailedImports = @($Imports | Where-Object Status -EQ Failed | ForEach-Object DLLName)
        if (!$Imports.Count -or $Evidence.FailedImports.Count) {
            Write-BindingSnapshot 'failed-preload'
            throw 'Preload failed.'
        }
        $Evidence.Preloaded = @($Imports.DLLName | Sort-Object)
        $Native = Get-DefaultConsumer 'Microsoft.Identity.Client.NativeInterop' 'bundle'
        $Evidence.Interop = $Native.FullName
        $Evidence.InteropHash = Get-BindingHash $Native.Location
        $Evidence.NativePaths = @($env:PATH.Split([IO.Path]::PathSeparator) | Where-Object {
            $_.StartsWith($TfmRoot)
        } | ForEach-Object { Get-BindingAsset $_ })
        $Rid, $File = if ($IsWindows) { 'win-x64', 'msalruntime.dll' } elseif ($IsLinux) { 'linux-x64', 'libmsalruntime.so' } else { 'osx-x64', 'msalruntime.dylib' }
        $NativeFile = Join-Path $TfmRoot "runtimes/$Rid/native/$File"
        $Evidence.NativeAsset = Get-BindingAsset $NativeFile
        $Evidence.NativeHash = Get-BindingHash $NativeFile
        Write-BindingSnapshot 'preload'
    }
    if ($Request.Mode -eq 'original') {
        Invoke-OriginalOrder
    } else {
        $Deferred = $Request.Mode -eq 'deferred'
        $ImportsByStep = @{
            E = (Join-Path $Request.ExchangeRoot 'ExchangeOnlineManagement.psd1')
            G = (Join-Path $Request.GraphRoot 'Microsoft.Graph.Authentication.psd1')
            A = (Join-Path $Request.AzRoot 'Az.Accounts.psd1')
            T = (Join-Path $Request.TeamsRoot 'MicrosoftTeams.psd1')
        }
        foreach ($Step in $Request.Order.ToCharArray()) {
            $Evidence.Phases.Add("import/$Step")
            Import-Module $ImportsByStep[[string]$Step] -ErrorAction Stop
            Write-BindingSnapshot "import/$Step" -Transition
            if (!$Deferred) { Invoke-BindingStep ([string]$Step) }
            Write-BindingSnapshot ([string]$Step)
        }
        if ($Deferred) {
            foreach ($Step in 'E','T','G','A') {
                if ($Request.Order.Contains($Step)) { Invoke-BindingStep $Step }
            }
        }
        Write-BindingSnapshot 'pre-walk' -Transition
        Read-DLLPickleEdge 'walk'
        Write-BindingSnapshot 'post-walk' -Transition
        Read-DLLPickleEdge 'recheck'
        Write-BindingSnapshot 'final' -Transition
        $Evidence.NativeMappings = @((Get-Process -Id $PID).Modules | Where-Object ModuleName -Match 'msalruntime' |
            ForEach-Object { [ordered]@{ Asset = Get-BindingAsset $_.FileName; Hash = Get-BindingHash $_.FileName } } | Sort-Object Asset, Hash)
    }
    $Evidence.Phases.Add('complete')
} catch {
    $Cause = $_.Exception.GetBaseException()
    $Failures.Add(('Line {0} {1} 0x{2:X8}' -f $_.InvocationInfo.ScriptLineNumber, $Cause.GetType().Name, $Cause.HResult))
}
[ordered]@{
    Key = $Request.Key; Mode = $Request.Mode; Nonce = $Request.Nonce; Source = $Request.Source; Evidence = $Evidence
} | ConvertTo-Json -Depth 16 -Compress | Set-Content -LiteralPath $ResultPath -Encoding utf8NoBOM
