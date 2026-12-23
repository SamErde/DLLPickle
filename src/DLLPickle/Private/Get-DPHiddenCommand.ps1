function Get-DPHiddenCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.Management.Automation.PSModuleInfo]$ModuleInfo,
        [Parameter(Mandatory)][hashtable]$Before,
        [Parameter(Mandatory)][System.Management.Automation.PSModuleInfo]$View,
        [switch]$Reload
    )

    $Conflicts = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $Exports = @{}
    foreach ($Pair in $ModuleInfo.ExportedCommands.GetEnumerator()) {
        $Name = $Pair.Key
        $Export = $Pair.Value
        # PowerShell prefixes exported function keys but leaves alias keys unchanged.
        if ($ModuleInfo.Prefix -and $Export.CommandType -eq 'Alias' -and $Name -eq $Export.Name) {
            $Name = $Name.Insert($Name.IndexOf('-') + 1, $ModuleInfo.Prefix)
        }
        $Exports[$Name] = $Export
    }

    # Inspect loaded PowerShell names in one global scope. An initializer
    # can add a global function without exporting it, even with NoClobber.
    $After = & $View {
        param($Prior, $Incoming, $Installation, $Reloading)
        $PSModuleAutoLoadingPreference = 'None'
        $PSDefaultParameterValues = @{ Disabled = $true }
        $Types = [Management.Automation.CommandTypes]'Alias, Function, Filter, Cmdlet'
        $Current = @{}
        foreach ($Command in Microsoft.PowerShell.Core\Get-Command -ListImported -CommandType $Types) {
            $Name = $Command.Name
            if ($Current.ContainsKey($Name)) { continue }
            $Current[$Name] = $ExecutionContext.InvokeCommand.GetCommand($Name, $Types)
            if ($Prior.ContainsKey($Name) -or -not $Current[$Name]) { continue }
            # Look up only newly visible names, never enumerate PATH.
            $External = $ExecutionContext.InvokeCommand.GetCommand($Name, 'Application,ExternalScript')
            if ($External) {
                throw "Import of '$Name' shadows $($External.CommandType) '$($External.Path)' on PATH. Session changes remain. Start a fresh PowerShell process."
            }
        }
        foreach ($Name in $Prior.Keys) {
            $Previous = $Prior[$Name]
            $Winner = $Current[$Name]
            $SameOwner = (
                $Winner -and $Previous.CommandType -eq $Winner.CommandType -and
                $Previous.Path -ceq $Winner.Module.Path -and $Previous.Version -eq $Winner.Module.Version -and
                $Previous.Guid -eq $Winner.Module.Guid
            )
            if ($SameOwner -and $Previous.Definition -ceq $Winner.Definition) { continue }
            # Only a genuine forced reimport of this installation's export
            # can legitimately replace its previous implementation.
            if ($Reloading -and $SameOwner -and $Previous.Path -ceq $Installation.Path -and
                $Previous.Version -eq $Installation.Version -and $Previous.Guid -eq $Installation.Guid -and
                $Incoming[$Name].CommandType -eq $Winner.CommandType) {
                continue
            }
            throw "Import displaced the existing command '$Name'. Session changes remain. Start a fresh PowerShell process."
        }
        $Current
    } $Before $Exports $ModuleInfo $Reload

    foreach ($Name in $Exports.Keys) {
        $Export = $Exports[$Name]
        $Winner = $After[$Name]
        if (-not $Winner) {
            throw "Command '$Name' is missing after import."
        }
        $Previous = $Before[$Name]
        if ($Winner.CommandType -eq $Export.CommandType -and
            $Winner.Module.Path -ceq $ModuleInfo.Path -and $Winner.Module.Guid -eq $ModuleInfo.Guid -and
            $Winner.Module.Version -eq $ModuleInfo.Version) {
            if ($Winner -is [Management.Automation.FunctionInfo] -and $Winner.Definition -cne $Export.Definition) {
                throw "The visible function '$Name' differs from its export. Session changes remain. Start a fresh PowerShell process."
            }
            continue
        }
        if (-not $Previous) {
            throw "Cannot verify the effective binding of '$Name' after import."
        }
        [void]$Conflicts.Add($Name)
    }
    Get-DPOrdinalSortedName -Values @($Conflicts)
}
