function Get-DPModulePathScope {
    <#
    .SYNOPSIS
    Classifies a module search root by its platform installation location.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [switch]$IncludeDescendants,

        [switch]$ResolveCaseAlias
    )

    $CurrentUser = @(
        if ($IsWindows) {
            $Documents = [Environment]::GetFolderPath('MyDocuments')
            if ($Documents) {
                Join-Path $Documents PowerShell/Modules
                Join-Path $Documents WindowsPowerShell/Modules
            }
        } else {
            $Data = $env:XDG_DATA_HOME
            if (![IO.Path]::IsPathFullyQualified([string]$Data)) {
                $Data = Join-Path $HOME .local/share
            }
            Join-Path $Data powershell/Modules
        }
    )
    $AllUsers = @(
        Join-Path $PSHOME Modules
        if ($IsWindows) {
            foreach ($Folder in $env:ProgramFiles, ${env:ProgramFiles(x86)}) {
                if ($Folder) {
                    Join-Path $Folder PowerShell/Modules
                    Join-Path $Folder WindowsPowerShell/Modules
                }
            }
            Join-Path $env:SystemRoot System32/WindowsPowerShell/v1.0/Modules
        } else {
            '/usr/local/share/powershell/Modules'
        }
    )
    # GetRelativePath folds case even on case-sensitive macOS and Windows volumes.
    $Normalize = {
        param([string]$Directory)
        $Full = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Directory))
        if ($IsWindows -and $Full[1] -eq ':') {
            $Full = $Full.Substring(0, 1).ToUpperInvariant() + $Full.Substring(1)
        }
        $Full
    }
    $Location = & $Normalize $Path
    foreach ($Group in 'CurrentUser', 'AllUsers') {
        $Roots = if ($Group -eq 'CurrentUser') { $CurrentUser } else { $AllUsers }
        foreach ($Root in $Roots) {
            $Base = & $Normalize $Root
            if ($Location.Length -ne $Base.Length) {
                if (!$IncludeDescendants -or !$Location.StartsWith($Base + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
                    continue
                }
            }
            $Prefix = $Location.Substring(0, $Base.Length)
            if ($Prefix.Equals($Base, [StringComparison]::Ordinal)) { return $Group }
            if ($ResolveCaseAlias -and $Prefix.Equals($Base, [StringComparison]::OrdinalIgnoreCase) -and [IO.Directory]::Exists($Prefix)) {
                try {
                    if (Test-DPDllPathAlias -Left $Prefix -Right $Base -Directory) { return $Group }
                } catch [IO.IOException], [UnauthorizedAccessException] {
                    Write-Warning "Cannot verify scope for '$Prefix': $_"
                }
            }
        }
    }
    return 'Unknown'
}
