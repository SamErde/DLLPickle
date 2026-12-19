# Diagnostic-only contract. No success, acceptance or comparison reader for this version.
. "$PSScriptRoot/DLLPickle.ConsumerEvidence.ps1"

function Get-DLLPickleWorkerPlan {
    <# .SYNOPSIS
    Derives the complete launch ledger before observing any inventory or child.
    #>
    param([string]$Line)
    $Policy = Get-Content "$PSScriptRoot/../build/dependency-policy.json" -Raw | ConvertFrom-Json
    $Profiles = @($Policy.runtimeProfiles | Where-Object powerShellLine -CEQ $Line)
    $Conflict = @(Get-Content "$PSScriptRoot/../src/DLLPickle/KnownConflicts.json" -Raw | ConvertFrom-Json |
        Where-Object id -CEQ '174-odata-azstorage-exo')
    if ($Profiles.Count -ne 1 -or $Conflict.Count -ne 1 -or $Profiles[0].knownConflictIds -cnotcontains $Conflict[0].id -or
        $Profiles[0].importOrders.Count -ne 2 -or $Conflict[0].importOrders.Count -ne 2) { throw 'Unexpected original matrix.' }
    $Index = 0
    foreach ($Order in ($Profiles[0].importOrders + $Conflict[0].importOrders)) {
        $Index++
        $Scenario = if ($Index -le 2) { 'profile-target-scenario-{0:d2}' -f $Index } else { $Conflict[0].id }
        foreach ($Preload in $false, $true) {
            $Id = "$Scenario-$Index-$($Order -join '+')-$Preload"
            [pscustomobject]@{
                Id = $Id; Key = "original/$Id"; Mode = 'original'; Order = $Order; Preload = $Preload
                Scenario = $Scenario; Index = $Index
            }
        }
    }
    foreach ($Case in Get-DLLPickleConsumerCase) {
        foreach ($Mode in 'active', 'deferred') {
            [pscustomobject]@{
                Id = $Case.Id; Key = "$Mode/$($Case.Id)"; Mode = $Mode; Order = $Case.Order; Preload = $Case.Preload
                Exchange = $Case.Exchange; Graph = $Case.Graph
            }
        }
    }
}

function Assert-DLLPickleCommandError {
    <# .SYNOPSIS
    Limits the existing no-connection allowance to one Teams command.
    #>
    param([string]$Command, [string[]]$Messages)
    foreach ($Message in $Messages) {
        if ($Command -cne 'Get-Team' -or !$Message.Contains('must call the Connect-MicrosoftTeams cmdlet before calling any other cmdlets')) {
            throw 'Unexpected command error.'
        }
    }
}

function Assert-DLLPickleScan {
    <# .SYNOPSIS
    Requires an actual scan even for zero edges. Arrays retain metadata order.
    #>
    param($Expected, $Scan)
    if (!$Expected -or !$Scan -or $Scan.Scanned -isnot [bool] -or !$Scan.Scanned -or
        $Scan.SameContext -isnot [bool] -or !$Scan.SameContext) { throw 'Requester or context unavailable.' }
    foreach ($Field in 'path','sha256','typeList','memberList','special','exports','refs','parentScope','assembly','scope') {
        if ((ConvertTo-Json -InputObject $Expected[$Field] -Depth 10 -Compress) -cne
            (ConvertTo-Json -InputObject $Scan[$Field] -Depth 10 -Compress)) { throw "Wrong scan $Field." }
    }
}

function Assert-DLLPickleReceipt {
    <# .SYNOPSIS
    Checks transport and freshness independently of the observed failure.
    #>
    param($Receipt, $Worker, [string]$Nonce, [string]$Source, [string]$Digest)
    $Names = @('Key','Mode','Nonce','Source','Evidence')
    if ($Receipt -isnot [Collections.IDictionary] -or $Receipt.Count -ne $Names.Count -or
        $Receipt.Evidence -isnot [Collections.IDictionary]) { throw 'Invalid receipt shape.' }
    foreach ($Field in $Names) {
        if ($Field -cnotin $Receipt.psbase.Keys -or ($Field -ne 'Evidence' -and $Receipt[$Field] -isnot [string])) { throw 'Invalid receipt type.' }
    }
    if (!$Nonce -or !$Source -or $Receipt.Key -cne $Worker.Key -or $Receipt.Mode -cne $Worker.Mode -or
        $Receipt.Nonce -cne $Nonce -or $Receipt.Source -cne $Source -or
        (Get-DLLPickleConsumerDigest $Receipt) -cne $Digest) { throw 'Stale or substituted receipt.' }
}

function Initialize-DLLPickleLedger {
    <# .SYNOPSIS
    Persist before any external setup so interrupted cells still report every missing worker.
    #>
    param([string]$Line, [string]$ProfileKey, [string]$Path, [datetime]$Deadline)
    $Workers = @(Get-DLLPickleWorkerPlan $Line)
    if ($Workers.Count -ne 56 -or @($Workers.Key | Sort-Object -Unique).Count -ne 56) { throw 'Invalid plan.' }
    $Ledger = [ordered]@{
        SchemaVersion = 2; ProfileKey = $ProfileKey; Ready = $false; Stage = 'setup'
        Run = $env:GITHUB_RUN_ID; Attempt = $env:GITHUB_RUN_ATTEMPT; Commit = $env:GITHUB_SHA
        Head = $env:PR_HEAD; Base = $env:PR_BASE; Deadline = $Deadline.ToUniversalTime().ToString('o')
        Blockers = @('UntrustedTransport','SignatureClosure','MethodSpecs','NativeFunction','ObjectHandoffs','OwnerReview','Activation')
        Workers = @(foreach ($Worker in $Workers) {
            [ordered]@{ Key = $Worker.Key; Status = 'unfinished'; Nonce = [guid]::NewGuid().ToString('N') }
        })
    }
    $null = [IO.Directory]::CreateDirectory((Split-Path $Path))
    $Stream = [IO.File]::Open($Path, 'CreateNew', 'Write')
    try { $Stream.Write([Text.Encoding]::UTF8.GetBytes(($Ledger | ConvertTo-Json -Depth 10))) } finally { $Stream.Dispose() }
}

function Save-DLLPickleLedger {
    <# .SYNOPSIS
    Replace atomically after each attempt. Never synthesize a passing scenario.
    #>
    param($Ledger, [string]$Path)
    $Ledger | ConvertTo-Json -Depth 16 -Compress | Set-Content -LiteralPath "$Path.tmp" -Encoding utf8NoBOM
    [IO.File]::Move("$Path.tmp", $Path, $true)
}

function Get-DLLPickleGalleryDependency {
    <# .SYNOPSIS
    Save-Module also stages both Exchange prerequisites. Keep them out of the six monitored rows.
    #>
    [ordered]@{
        'PackageManagement/1.4.8.1' = 'dd17a42b89b9e0623b05d11c7d682245d23a7bc0b2ff1d4b11ab9e25c918e5b0'
        'PowerShellGet/2.2.6' = '7ba4bb1b9f66aa76057e325e10730d212a089102932c242adcc0d35249bfbeeb'
    }
}

function Get-DLLPickleLiveInput {
    <# .SYNOPSIS
    Check the six live executable trees against independent archive extractions before any import.
    #>
    param([string]$Root)
    $Pins = [ordered]@{
        'Microsoft.Graph.Authentication/2.42.0' = 'a12544a19699838685a6f3ae9480d1842591c2ac73752b82ed476ac582bdf593'
        'ExchangeOnlineManagement/3.11.1' = '13559f7d29258bc1a11f420021829accec1b0e7035acde5b19a5658ddbb454fb'
        'Az.Storage/9.8.0' = '3c99d8d2221519224911f4479c33e1ffce36f62567cbc4609c54625f65709a00'
        'Az.Accounts/5.5.5' = 'f46c2ade5439dc95b1ad186b7185fd3ce6a0f968dae1f90c5a3d5041a45e879b'
        'MicrosoftTeams/8.1.0' = '48811e3453c09900c43d261162e421240f184cf0ef16aac8d157201a30be4807'
        'Az.Resources/10.2.3' = 'eb8dede3b1fad7a937a8d5015afbd6e8efe3aa798e3938bf944440e7d0fa9428'
    }
    $AllPins = $Pins + (Get-DLLPickleGalleryDependency)
    $Folders = @(Get-ChildItem -LiteralPath $Root -Directory -Force)
    if ($Folders.Count -ne $AllPins.Count -or (Get-Item -LiteralPath $Root).LinkType -or
        @(Get-ChildItem -LiteralPath $Root -Force -Recurse | Where-Object LinkType).Count) { throw 'Unexpected module root.' }
    foreach ($Pin in $AllPins.GetEnumerator()) {
        $Name, $Version = $Pin.Key.Split('/')
        $Directories = @(Get-ChildItem -LiteralPath (Join-Path $Root $Name) -Directory -Force)
        if ($Directories.Count -ne 1 -or $Directories[0].Name -cne $Version -or
            (Get-DLLPickleModuleDigest $Directories[0].FullName) -cne $Pin.Value) { throw "Unknown live module $Name." }
    }
    $Pins
}

function Assert-DLLPickleLedger {
    <# .SYNOPSIS
    Verify launch identity before touching a predeclared worker slot.
    #>
    param($Ledger, $Plan, [string]$ProfileKey)
    if ($Ledger.SchemaVersion -ne 2 -or $Ledger.Ready -isnot [bool] -or $Ledger.Ready -or
        $Ledger.ProfileKey -cne $ProfileKey -or $Ledger.Run -cne $env:GITHUB_RUN_ID -or
        $Ledger.Attempt -cne $env:GITHUB_RUN_ATTEMPT -or $Ledger.Commit -cne $env:GITHUB_SHA -or
        [string]$Ledger.Head -cne [string]$env:PR_HEAD -or [string]$Ledger.Base -cne [string]$env:PR_BASE -or
        $Ledger.Workers.Count -ne 56 -or @($Ledger.Workers.Nonce | Sort-Object -Unique).Count -ne 56 -or
        ($Ledger.Workers.Key -join '|') -cne ($Plan.Key -join '|')) { throw 'Untrusted or stale cell.' }
    if ($Ledger.Inputs -or $Ledger.Source -or $Ledger.Stage -in 'workers','blocked') {
        if (!$Ledger.Inputs -or $Ledger.Source -isnot [string] -or (Get-DLLPickleConsumerDigest $Ledger.Inputs) -cne $Ledger.Source -or
            $Ledger.Inputs.Profile -cne $ProfileKey -or $Ledger.Inputs.Commit -cne $Ledger.Commit) { throw 'Wrong input binding.' }
        $Runtime = $Ledger.Inputs.Runtime
        $Matrix = Get-Content "$PSScriptRoot/../build/powershell-test-matrix.json" -Raw | ConvertFrom-Json
        $Profiles = @($Matrix.profiles | Where-Object powerShellVersion -CEQ $Runtime.PowerShellVersion)
        $Assets = @($Matrix.archiveAssets | Where-Object {
            $_.powerShellVersion -ceq $Runtime.PowerShellVersion -and $_.platform -ceq $Runtime.Platform -and
            $_.architecture -ceq $Runtime.Architecture
        })
        if ($Profiles.Count -ne 1 -or $Assets.Count -ne 1 -or $Runtime.Architecture -cne 'x64' -or
            $Profiles[0].dotnetRuntimeVersion -cne $Runtime.DotNetVersion -or $Profiles[0].targetFramework -cne $Runtime.TargetFramework -or
            $ProfileKey -cne "ps$($Profiles[0].powerShellMajor).$($Profiles[0].powerShellMinor)-$($Runtime.TargetFramework)-$($Runtime.Platform)-x64") {
            throw 'Wrong runtime for expected profile.'
        }
    }
    foreach ($Worker in $Ledger.Workers) {
        if ($Worker.Key -isnot [string] -or $Worker.Nonce -isnot [string] -or $Worker.Nonce -cnotmatch '^[a-f0-9]{32}$') { throw 'Malformed launch key.' }
    }
}

function Get-DLLPickleObservationDigest {
    <# .SYNOPSIS
    Failure identity excludes transport nonces, absolute paths, timings and run numbers.
    #>
    param($Evidence)
    $Stable = [ordered]@{}
    foreach ($Name in 'Id','PowerShell','Clr','Platform','Architecture','Phases','Commands','Failures','Rows','Scopes','NativeMappings','NativeHash','Tracked','Transitions','Snapshots') {
        $Stable[$Name] = $Evidence[$Name]
    }
    Get-DLLPickleConsumerDigest $Stable
}

function Get-DLLPickleBlockedFinding {
    <# .SYNOPSIS
    Derive a stable failure surface only. Transport from the runner is never trusted to clear a gate.
    #>
    param([string]$Root, [string]$Key, [string]$Line, [string]$JobStatus)
    $Rows = [Collections.Generic.List[string]]::new()
    $Rows.Add("diagnostic-v2|$Key|$JobStatus")
    $Status = 'MissingCell'
    $Path = Join-Path $Root 'scenario-evidence.json'
    try {
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            $Status = 'InvalidCell'
            if ((Get-Item -LiteralPath $Path).Length -gt 1MB) { throw 'Oversized ledger.' }
            $Plan = @(Get-DLLPickleWorkerPlan $Line)
            $Ledger = Read-DLLPickleReceipt $Path
            Assert-DLLPickleLedger -Ledger $Ledger -Plan $Plan -ProfileKey $Key
            $Files = @(Get-ChildItem -LiteralPath $Root -Force)
            if ($Files.Count -gt 59 -or @($Files | Where-Object {
                        $_.PSIsContainer -or $_.LinkType -or $_.Name -cnotmatch '^(scenario-evidence|upstream-inventory|conflict-matrix|worker-([0-9]|[1-4][0-9]|5[0-5]))\.json$'
                    }).Count) { throw 'Unexpected cell content.' }
            if ($Ledger.Stage -cnotin 'setup','fixtures','workers','deadline','blocked','containment') { throw 'Unknown stage.' }
            $Rows.Add("stage=$($Ledger.Stage)|$($Ledger.SetupFailure)")
            $Status = 'BlockedCollection'
            for ($Index = 0; $Index -lt $Plan.Count; $Index++) {
                $Slot = $Ledger.Workers[$Index]
                $File = Join-Path $Root "worker-$Index.json"
                try {
                    if ($Slot.Status -isnot [string] -or $Slot.Status -cnotin 'unfinished','transport','timeout','incomplete','binding-failure','scope-error','observed','blocked-proof') {
                        throw 'Unknown worker result.'
                    }
                    $Rows.Add("$($Slot.Key)|$($Slot.Status)|$($Slot.Exit)|$($Slot.Failure)")
                    if ($Slot.Digest) {
                        Assert-DLLPickleTransportTime $Slot.TransportMilliseconds
                        if ($Slot.Exit -ne 0 -or
                            (Get-Item -LiteralPath $File -ErrorAction Stop).Length -gt 4MB) { throw 'Invalid transport.' }
                        $Receipt = Read-DLLPickleReceipt $File
                        Assert-DLLPickleReceipt -Receipt $Receipt -Worker $Plan[$Index] -Nonce $Slot.Nonce -Source $Ledger.Source -Digest $Slot.Digest
                        $Digest = Get-DLLPickleObservationDigest $Receipt.Evidence
                        if ($Digest -cne $Slot.Observation) { throw 'Tampered observation.' }
                        # Retain distinct validated failures even if a later scope or verdict check rejects the worker.
                        $Rows.Add("$($Slot.Key)|$Digest")
                        $StatusFromReceipt = Get-DLLPickleDiagnosticStatus -Result $Receipt.Evidence -Case $Plan[$Index] -Inputs $Ledger.Inputs
                        if ($Slot.DirectFailures -ne @($Receipt.Evidence.Rows | Where-Object Failure).Count) { throw 'Wrong direct failures.' }
                        if ($StatusFromReceipt -cne $Slot.Status) { throw 'Unverified worker verdict.' }
                    } elseif ($Slot.Status -cnotin 'unfinished','transport','timeout' -or (Test-Path -LiteralPath $File)) {
                        throw 'Missing or unbound worker.'
                    }
                } catch {
                    $Rows.Add("$Index|invalid")
                    $Status = 'InvalidWorker'
                }
            }
        }
    } catch { $Status = 'InvalidCell' }
    $Rows.Add($Status)
    [pscustomobject]@{
        ProfileKey = $Key; Status = $Status; FindingFingerprint = Get-DLLPickleConsumerDigest $Rows
        BaselineFingerprint = ''; CurrentFingerprint = ''; BaselineScenarioFingerprint = ''; CurrentScenarioFingerprint = ''
        BaselineEvidenceFingerprint = ''; CurrentEvidenceFingerprint = ''
    }
}

function Get-DLLPickleDiagnosticStatus {
    <# .SYNOPSIS
    Recompute the diagnostic category on ingestion and readback. None qualifies a cell.
    #>
    param($Result, $Case, $Inputs)
    $Runtime = $Inputs.Runtime
    if ($Result.Id -cne $Case.Id -or $Result.PowerShell -cne $Runtime.PowerShellVersion -or
        $Result.Clr -cne $Runtime.DotNetVersion -or $Result.Platform -cne $Runtime.Platform -or
        $Result.Architecture -cne $Runtime.Architecture -or $Result.Failures -isnot [array] -or
        $Result.Commands -isnot [array] -or $Result.Phases -isnot [array] -or $Result.Phases[-1] -cne 'complete') {
        return 'incomplete'
    }
    $Original = $Case.Mode -ceq 'original'
    $Commands = [Collections.Generic.List[string]]::new()
    $Phases = [Collections.Generic.List[string]]::new()
    $Steps = [Collections.Generic.List[string]]::new()
    $Targets = @{
        'ExchangeOnlineManagement' = 'Get-ConnectionInformation'; 'Microsoft.Graph.Authentication' = 'Connect-MgGraph'
        'Az.Storage' = 'Get-AzStorageAccount'; 'Az.Accounts' = 'Get-AzContext'; 'MicrosoftTeams' = 'Get-Team'
    }
    $Phases.Add('host')
    if ($Case.Preload) { $Phases.Add('preload') }
    $Order = if ($Original) { $Case.Order } else { $Case.Order.ToCharArray() }
    $Sequence = @($Order)
    if ($Case.Mode -ceq 'deferred') {
        $Sequence += @('E','T','G','A' | Where-Object { $Case.Order.Contains($_) })
    }
    for ($Index = 0; $Index -lt $Sequence.Count; $Index++) {
        $Step = [string]$Sequence[$Index]
        if ($Index -lt @($Order).Count) {
            $Phases.Add("import/$Step")
            $Steps.Add("import/$Step")
            if ($Case.Mode -ceq 'deferred' -or $Original) { continue }
        }
        $Phases.Add("probe/$Step")
        $Module = switch ($Step) { 'G' { 'Microsoft.Graph.Authentication' } 'E' { 'ExchangeOnlineManagement' } }
        if ($Module) {
            $Commands.Add($Module)
            $Steps.Add("command/$($Targets[$Module])")
        }
        $Steps.Add("probe/$Step")
    }
    if ($Original) {
        foreach ($Module in $Order) {
            $Commands.Add($Module)
            $Steps.Add("command/$($Targets[$Module])")
        }
    } else {
        $Steps.Add('pre-walk')
        $Steps.Add('post-walk')
    }
    $Steps.Add('final')
    $Phases.Add('complete')
    if ($Phases.Count -ne $Result.Phases.Count -or $Steps.Count -ne $Result.Transitions.Count -or
        $Commands.Count -ne $Result.Commands.Count -or ($Case.Preload -and (!$Result.Preloaded.Count -or $Result.FailedImports.Count))) {
        throw 'Incomplete phase coverage.'
    }
    for ($Index = 0; $Index -lt $Phases.Count; $Index++) {
        if ($Result.Phases[$Index] -isnot [string] -or $Result.Phases[$Index] -cne $Phases[$Index]) { throw 'Unexpected phase.' }
    }
    for ($Index = 0; $Index -lt $Steps.Count; $Index++) {
        $Actual = $Result.Transitions[$Index].Step
        if ($Actual -isnot [string] -or $Actual -cne $Steps[$Index]) { throw 'Unexpected transition.' }
    }
    for ($Index = 0; $Index -lt $Commands.Count; $Index++) {
        $Module = $Commands[$Index]
        $Item = $Result.Commands[$Index]
        $Version = if (!$Original) {
            if ($Module -eq 'ExchangeOnlineManagement') { $Case.Exchange } else { $Case.Graph }
        } else {
            ($Inputs.Live.psbase.Keys | Where-Object { $_.StartsWith("$Module/") }).Split('/')[1]
        }
        if ($Item.State -cne 'complete' -or $Item.Target -cne $Targets[$Module] -or $Item.Module -cne $Module -or
            $Item.Source -cne $Module -or $Item.Version -cne $Version -or $Item.InRoot -isnot [bool] -or !$Item.InRoot -or
            $Item.Activated -isnot [bool] -or $Item.Activated -eq $Original -or $Item.Errors -isnot [array] -or
            ($Item.Errors.Count -and ($Module -cne 'MicrosoftTeams' -or $Item.ErrorDisposition -cne 'teams-not-connected'))) { throw 'Unverified probe.' }
    }
    if ($Original) {
        if ($Result.Failures.Count -or !$Result.Tracked.Count) { return 'incomplete' }
        foreach ($Asset in $Result.Tracked) {
            if (!$Asset.Name -or !$Asset.FullName -or !$Asset.Alc -or $Asset.Sha256 -notmatch '^[a-f0-9]{64}$' -or
                $Asset.Platform -cne $Runtime.Platform -or $Asset.Architecture -cne $Runtime.Architecture) { throw 'Bad original snapshot.' }
        }
        return 'observed'
    }
    Assert-DLLPickleWalk -Result $Result -Case $Case -Runtime $Runtime
    Assert-DLLPickleDirectShape $Result $Case $Runtime
    foreach ($Row in $Result.Rows) {
        if ($Row.Failure) { continue }
        if ($Row.SameContext -isnot [bool] -or !$Row.SameContext -or $Row.SameInstance -isnot [bool] -or !$Row.SameInstance) {
            throw 'Unverified direct owner.'
        }
    }
    if (@($Result.Rows | Where-Object Failure).Count) { return 'binding-failure' }
    if ($Result.Failures.Count -or @($Result.Scopes.Edges | Where-Object Error).Count) { return 'scope-error' }
    try { Assert-DLLPickleConsumerCoverage $Result $Case $Runtime } catch { return 'incomplete' }
    'blocked-proof'
}

function Assert-DLLPickleAbsentRequester {
    <# .SYNOPSIS
    Absence cannot contradict an observed provider or the snapshot at walk entry.
    #>
    param($Record, $Result)
    $Boundary = if ($Record.Phase -ceq 'walk') { 'pre-walk' } else { 'post-walk' }
    $Observed = @($Result.Transitions | Where-Object Step -CEQ $Boundary)
    if ($Observed.Count -ne 1) { throw 'Missing walk boundary.' }
    $Root, $Version, $Relative = $Record.Path.Split('/', 3)
    $Package = switch ($Root) {
        'ExchangeOnlineManagement' { 'exchange' }
        'Microsoft.Graph.Authentication' { 'graph' }
        'MicrosoftTeams' { 'teams' }
        'Az.Accounts' { 'az' }
        'runtime' { 'runtime' }
        'bundle' { 'bundle' }
        default { throw 'Unknown scope root.' }
    }
    if ($Package -eq 'exchange') { $Relative = $Relative.Substring('netCore/'.Length) }
    $Asset = "$Package/$Relative"
    if ($Asset -cin $Observed[0].Assets.Asset -or $Asset -cin $Result.Rows.Asset -or
        $Asset -cin $Result.Rows.Requester -or $Asset -cin $Result.Rows.Facade) { throw 'Contradictory requester absence.' }
}

function Assert-DLLPickleRuntimeOwner {
    <# .SYNOPSIS
    Cross-check each PKCS walk with the direct observation and final Default asset.
    #>
    param($Result, $Record, $Spec)
    $Identity = "$($Spec.assembly[0]), Version=$($Spec.assembly[1]), Culture=neutral, PublicKeyToken=$($Spec.assembly[3])"
    $Final = @($Result.Transitions | Where-Object Step -CEQ 'final')
    $Assets = @($Final.Assets | Where-Object Asset -CEQ 'runtime/System.Security.Cryptography.Pkcs.dll')
    if ($Final.Count -ne 1 -or $Assets.Count -ne 1 -or $Result.Pkcs -cne $Assets[0].Asset -or
        $Result.PkcsHash -cne $Spec.sha256 -or $Record.Hash -cne $Spec.sha256 -or $Assets[0].Hash -cne $Spec.sha256 -or
        $Record.Context -cne 'Default' -or $Assets[0].Context -cne 'Default' -or
        $Record.Identity -cne $Identity -or $Assets[0].Identity -cne $Identity) { throw 'Unverified runtime PKCS owner.' }
}

function Assert-DLLPickleWalk {
    <# .SYNOPSIS
    Validate the finite manifest independently of which rows the worker supplied.
    #>
    param($Result, $Case, $Runtime)
    . "$PSScriptRoot/DLLPickle.ConsumerScopes.ps1"
    $All = Get-DLLPickleScope
    $HostFile = Get-DLLPickleRuntimeScope $All $Runtime
    $Prefixes = @(
        "ExchangeOnlineManagement/$($Case.Exchange)/"; "bundle/$($Runtime.TargetFramework)/"; $HostFile.path
        if ($Case.Graph -ne 'none') { "Microsoft.Graph.Authentication/$($Case.Graph)/" }
        if ($Case.Order -eq 'TE') { 'MicrosoftTeams/8.1.0/' }
        if ($Case.Order -eq 'AE') { 'Az.Accounts/5.5.5/' }
    )
    $Expected = @($All.GetEnumerator() | Where-Object {
        $Path = $_.Value.path
        @($Prefixes | Where-Object { $Path.StartsWith($_, [StringComparison]::Ordinal) }).Count
    })
    if ($Result.Scopes -isnot [array] -or $Result.Scopes.Count -ne (2 * $Expected.Count)) { throw 'Missing walk.' }
    $Index = 0
    foreach ($Phase in 'walk','recheck') {
        foreach ($Entry in $Expected) {
            $Record = $Result.Scopes[$Index++]
            $Spec = $Entry.Value
            if ($Record.Scope -cne $Entry.Key -or $Record.Path -cne $Spec.path -or $Record.Phase -cne $Phase -or
                $Record.Edges -isnot [array]) { throw 'Substituted scope.' }
            if ($Record.State -ceq 'not-loaded') {
                Assert-DLLPickleAbsentRequester $Record $Result
                if ($Record.Edges.Count -or $Record.Hash -or $Record.Identity -or
                    $Entry.Key -like '*-Microsoft.Exchange.Management.*' -or
                    $Spec.assembly[0] -ceq 'System.Security.Cryptography.Pkcs' -and $Record.Path.StartsWith('runtime/') -or
                    ($Spec.assembly[0] -ceq 'Microsoft.IdentityModel.Tokens' -and $Case.Preload -eq $Record.Path.StartsWith('bundle/'))) {
                    throw 'Missing selected provider.'
                }
                continue
            }
            if ($Spec.path -ceq $HostFile.path) { Assert-DLLPickleRuntimeOwner $Result $Record $HostFile }
            $Tokens = @(
                foreach ($Text in ($Spec.typeList + $Spec.memberList)) { [int]$Text.Split(' ')[0] }
                foreach ($Item in $Spec.special) { [int]$Item[0] }
            )
            if ($Record.State -cne 'scanned' -or $Record.Hash -cne $Spec.sha256 -or !$Record.Context -or
                !$Record.Identity.StartsWith("$($Spec.assembly[0]), Version=$($Spec.assembly[1]),") -or
                $Tokens.Count -ne $Record.Edges.Count -or ($Tokens -join '|') -cne ($Record.Edges.Token -join '|')) { throw 'Unverified metadata set.' }
            foreach ($Edge in $Record.Edges) {
                if ($Edge.Error) { continue }
                if (!$Edge.Owner -or !$Edge.Identity -or !$Edge.Context -or $Edge.Hash -notmatch '^[a-f0-9]{64}$' -or
                    $Edge.SameInstance -isnot [bool] -or !$Edge.SameInstance -or $Edge.SameContext -isnot [bool] -or
                    ($Edge.Token -ge 0x0a000000 -and (!$Edge.Signature -or !$Edge.Definition))) { throw 'Unverified provider.' }
            }
        }
    }
}
