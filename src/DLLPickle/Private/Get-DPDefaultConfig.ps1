function Get-DPDefaultConfig {
    return @{
        CheckForUpdates = $true
        ShowLogo        = $true
        SkipLibraries   = [string[]]@()
    }
}
