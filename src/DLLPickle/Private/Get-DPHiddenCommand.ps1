function Get-DPHiddenCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.Management.Automation.PSModuleInfo]$ModuleInfo,
        [Parameter(Mandatory)][hashtable]$Before,
        [Parameter(Mandatory)][System.Management.Automation.PSModuleInfo]$View
    )

    $Conflicts = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($Pair in $ModuleInfo.ExportedCommands.GetEnumerator()) {
        $Name = $Pair.Key
        $Export = $Pair.Value
        # PowerShell prefixes exported function keys but leaves alias keys unchanged.
        if ($ModuleInfo.Prefix -and $Export.CommandType -eq 'Alias' -and $Name -eq $Export.Name) {
            $Name = $Name.Insert($Name.IndexOf('-') + 1, $ModuleInfo.Prefix)
        }
        $Winner = & $View {
            param($CommandName)
            $PSModuleAutoLoadingPreference = 'None'
            $ExecutionContext.InvokeCommand.GetCommand($CommandName, [System.Management.Automation.CommandTypes]::All)
        } $Name
        if (-not $Winner) {
            throw "Command '$Name' is missing after import."
        }
        $Previous = $Before[$Name]
        if ($Previous) {
            $SameOwner = (
                $Previous.CommandType -eq $Winner.CommandType -and
                $Previous.Module.Path -ceq $Winner.Module.Path -and $Previous.Module.Version -eq $Winner.Module.Version -and
                $Previous.Module.Guid -eq $Winner.Module.Guid
            )
            # A forced reload may legitimately change the implementation of a
            # command exported by that same installation.
            if (-not $SameOwner -or ($Previous.Module.Path -cne $ModuleInfo.Path -and
                    $Previous.Definition -cne $Winner.Definition)) {
                throw "Import displaced the existing command '$Name'. Session changes remain. Start a fresh PowerShell process."
            }
        }
        if ($Winner.CommandType -eq $Export.CommandType -and
            $Winner.Module.Path -ceq $ModuleInfo.Path -and $Winner.Module.Guid -eq $ModuleInfo.Guid -and
            $Winner.Module.Version -eq $ModuleInfo.Version) {
            if (-not $Previous) {
                # NoClobber does not protect PATH. Query only this export, never
                # discover all external commands or autoload a PowerShell module.
                $External = & $View {
                    param($CommandName)
                    $PSModuleAutoLoadingPreference = 'None'
                    $ExecutionContext.InvokeCommand.GetCommand($CommandName, 'Application,ExternalScript')
                } $Name
                if ($External) {
                    throw "Import of '$Name' shadows $($External.CommandType) '$($External.Path)' on PATH. Session changes remain. Start a fresh PowerShell process."
                }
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
