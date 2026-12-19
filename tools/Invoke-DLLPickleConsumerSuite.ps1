<#
.SYNOPSIS
Runs pinned Exchange/Graph controls and the current live module differential.
.DESCRIPTION
Each child gets a private working directory and a minimal environment. Fixture
downloads happen only in the parent, before any module code is imported.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]$Inventory,
    [Parameter(Mandatory)][string]$PowerShellExecutable,
    [Parameter(Mandatory)][string]$Manifest,
    [Parameter(Mandatory)][string]$OutputPath,
    [string]$ArchiveRoot
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/DLLPickle.Collection.ps1"
$Pins = Get-DLLPickleConsumerFixture
$Ledger = $null
$null = New-Item -ItemType Directory -Path (Split-Path $OutputPath -Parent) -Force
$Live = @{}
foreach ($Module in $Inventory.Modules) {
    $Live[$Module.Name] = $Module
}
$Workspace = [IO.Directory]::CreateTempSubdirectory('dp-binding-').FullName
try {
    if (Test-Path -LiteralPath $OutputPath) {
        $Ledger = Read-DLLPickleReceipt $OutputPath
        $Plan = @(Get-DLLPickleWorkerPlan $Inventory.Profile.PowerShellLine)
        Assert-DLLPickleLedger $Ledger $Plan $Inventory.ProfileKey
        if ($Ledger.Stage -cne 'setup' -or @($Ledger.Workers | Where-Object Status -CNE 'unfinished').Count) { throw 'Reused cell.' }
        $End = [datetime]$Ledger.Deadline
        $Ledger.Stage = 'fixtures'
        Save-DLLPickleLedger $Ledger $OutputPath
    }
    foreach ($Pin in $Pins.GetEnumerator()) {
        if ($Ledger -and ($End.ToUniversalTime() - [datetime]::UtcNow).TotalSeconds -lt 65) { throw 'Setup deadline.' }
        $Name, $Version = $Pin.Key.Split('/')
        $File = "$Name.$Version.nupkg"
        $Zip = Join-Path $Workspace $File
        if ($ArchiveRoot) {
            Copy-Item -LiteralPath (Join-Path $ArchiveRoot $File) -Destination $Zip
        } else {
            Invoke-WebRequest -Uri "https://cdn.powershellgallery.com/packages/$($File.ToLowerInvariant())" -OutFile $Zip -TimeoutSec 60 -MaximumRetryCount 0
        }
        if ((Get-FileHash -LiteralPath $Zip).Hash -ne $Pin.Value) { throw "Unverified archive $File." }
        $Destination = Join-Path $Workspace $Pin.Key
        [IO.Compression.ZipFile]::ExtractToDirectory($Zip, $Destination)
        if ($Live[$Name].Version -eq $Version) {
            # Only reuse a control as live evidence when the executable trees agree.
            $Fixed = Get-DLLPickleModuleDigest $Destination
            if ($Fixed -ne (Get-DLLPickleModuleDigest $Live[$Name].ModulePath)) { throw "Live payload differs from $File." }
        }
    }
    foreach ($Name in 'ExchangeOnlineManagement', 'Microsoft.Graph.Authentication') {
        if (!$Pins.Contains("$Name/$($Live[$Name].Version)")) { throw "Unreviewed live consumer $Name $($Live[$Name].Version)." }
    }
    if (!$Ledger) { throw 'Missing setup ledger.' }
    $LiveInputs = Get-DLLPickleLiveInput $Inventory.ModuleCachePath
    $Manifests = @{}
    if ($Inventory.Modules.Count -ne $LiveInputs.Count) { throw 'Incomplete module inventory.' }
    foreach ($Pin in $LiveInputs.Keys) {
        $Name, $Version = $Pin.Split('/')
        $Path = (Resolve-Path -LiteralPath (Join-Path $Inventory.ModuleCachePath "$Pin/$Name.psd1")).Path
        if ($Live[$Name].Version -cne $Version -or $Live[$Name].ModuleManifestPath -cne $Path -or
            $Live[$Name].ModulePath -cne (Split-Path $Path)) { throw 'Substituted module origin.' }
        $Manifests[$Name] = $Path
    }
    $Manifest = (Resolve-Path -LiteralPath $Manifest).Path
    $PowerShellExecutable = (Resolve-Path -LiteralPath $PowerShellExecutable).Path
    if ($PowerShellExecutable -cne $Inventory.Profile.ExecutablePath) { throw 'Host path changed.' }
    $Inputs = [ordered]@{
        Runtime = $Inventory.Profile | Select-Object PowerShellVersion, DotNetVersion, TargetFramework, Architecture, Platform
        Profile = $Inventory.ProfileKey; PS = $Inventory.Profile.PowerShellVersion; CLR = $Inventory.Profile.DotNetVersion
        Commit = $Ledger.Commit; Tree = $env:COLLECTION_TREE; Sdk = $env:COLLECTION_SDK
        Tooling = Get-DLLPickleModuleDigest $PSScriptRoot
        Project = (Get-FileHash "$PSScriptRoot/../src/DLLPickle.Build/DLLPickle.csproj").Hash
        Lock = (Get-FileHash "$PSScriptRoot/../src/DLLPickle.Build/packages.lock.json").Hash
        Bundle = Get-DLLPickleModuleDigest (Split-Path $Manifest)
        HostTree = Get-DLLPickleModuleDigest (Split-Path $PowerShellExecutable)
        Executable = (Get-FileHash $PowerShellExecutable).Hash
        Inventory = Get-DLLPickleConsumerDigest $Inventory
        Live = $LiveInputs; Fixtures = $Pins; GalleryDependencies = Get-DLLPickleGalleryDependency
    }
    $Ledger.Inputs = $Inputs
    $Ledger.Source = Get-DLLPickleConsumerDigest $Inputs
    $Ledger.Stage = 'workers'
    Assert-DLLPickleLedger $Ledger $Plan $Inventory.ProfileKey
    Save-DLLPickleLedger $Ledger $OutputPath
    $Root = Split-Path $OutputPath
    for ($Index = 0; $Index -lt $Plan.Count; $Index++) {
        $Case = $Plan[$Index]
        $Slot = $Ledger.Workers[$Index]
        if (($End.ToUniversalTime() - [datetime]::UtcNow).TotalSeconds -lt 65) {
            $Ledger.Stage = 'deadline'
            break
        }
        $Timer = [Diagnostics.Stopwatch]::StartNew()
        $Work = Join-Path $Workspace $Slot.Nonce
        $null = New-Item -ItemType Directory -Path $Work
        $Request = [ordered]@{
            Id = $Case.Id; Mode = $Case.Mode; Key = $Case.Key; Nonce = $Slot.Nonce; Source = $Ledger.Source
            Profile = $Inventory.Profile; Manifest = $Manifest; Executable = $PowerShellExecutable
            Order = $Case.Order; Preload = $Case.Preload; Exchange = $Case.Exchange; Graph = $Case.Graph
            ExchangeRoot = if ($Case.Exchange) { Join-Path $Workspace "ExchangeOnlineManagement/$($Case.Exchange)" } else { $Live.ExchangeOnlineManagement.ModulePath }
            GraphRoot = if ($Case.Graph -and $Case.Graph -ne 'none') { Join-Path $Workspace "Microsoft.Graph.Authentication/$($Case.Graph)" } else { $Live['Microsoft.Graph.Authentication'].ModulePath }
            TeamsRoot = $Live.MicrosoftTeams.ModulePath; TeamsVersion = $Live.MicrosoftTeams.Version
            AzRoot = $Live['Az.Accounts'].ModulePath; AzVersion = $Live['Az.Accounts'].Version
            Manifests = $Manifests; ModuleCache = $Inventory.ModuleCachePath
        }
        try {
            $Slot.Status = 'transport'
            $Receipt = Invoke-DLLPickleConsumerChild -Request $Request -Work $Work -Executable $PowerShellExecutable
            $File = Join-Path $Work 'result.json'
            $Slot.TransportMilliseconds = $Request.TransportMilliseconds
            $Slot.Digest = Get-DLLPickleConsumerDigest $Receipt
            Assert-DLLPickleReceipt $Receipt $Case $Slot.Nonce $Ledger.Source $Slot.Digest
            $Result = $Receipt.Evidence
            $Slot.Observation = Get-DLLPickleObservationDigest $Result
            $Slot.Status = 'incomplete'
            $Slot.Exit = 0
            [IO.File]::Copy($File, (Join-Path $Root "worker-$Index.json"))
            $Slot.DirectFailures = @($Result.Rows | Where-Object Failure).Count
            $Slot.Status = Get-DLLPickleDiagnosticStatus $Result $Case $Inputs
        } catch {
            if ($_.Exception.Message -like 'Timed out*') { $Slot.Status = 'timeout' }
            if ($_.Exception.Message -like '*uncertain descendant*') { $Ledger.Stage = 'containment' }
            $Partial = Join-Path $Work 'result.json'
            if (!$Slot.Digest -and (Test-Path -LiteralPath $Partial -PathType Leaf)) {
                $Slot.Partial = 'untrusted-file'
                $PartialFile = Get-Item -LiteralPath $Partial
                if (!$PartialFile.LinkType -and $PartialFile.Length -le 4MB) {
                    $Slot.PartialHash = (Get-FileHash -LiteralPath $Partial).Hash
                }
            }
            if ($_.Exception.Message -match 'exit (-?\d+)') { $Slot.Exit = [int]$Matches[1] }
            $Slot.Failure = '{0}:0x{1:X8}' -f $_.Exception.GetType().Name, $_.Exception.HResult
        } finally {
            $Slot.Milliseconds = $Timer.ElapsedMilliseconds
            Save-DLLPickleLedger $Ledger $OutputPath
        }
        if ($Ledger.Stage -eq 'containment') { break }
    }
    if ($Ledger.Stage -eq 'workers') { $Ledger.Stage = 'blocked' }
    Save-DLLPickleLedger $Ledger $OutputPath
    throw 'Diagnostic collection is incomplete. Review the ledger and per-worker failures. No qualifying evidence.'
} finally {
    [IO.Directory]::Delete($Workspace, $true)
}
