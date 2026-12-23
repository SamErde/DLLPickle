function Get-DPDefaultConfig {
    return @{
        CheckForUpdates = $false
        ShowLogo        = $true
        SkipLibraries   = [string[]]@()
    }
}
