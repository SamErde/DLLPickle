function Get-DPPackageInventory {
    # Only a no-match before the first resource means the inventory is empty.
    $Packages = [Collections.Generic.List[object]]::new()
    try {
        Get-InstalledPSResource -ErrorAction Stop | ForEach-Object { $Packages.Add($_) }
    } catch {
        if (!$Packages.Count -and
            $_.FullyQualifiedErrorId -ceq 'InstalledPackageNotFound,Microsoft.PowerShell.PSResourceGet.Cmdlets.GetInstalledPSResourceCommand') {
            return
        }
        throw
    }
    $Packages
}
