function Get-DPModulePathScope {
    <#
    .SYNOPSIS
    Classifies a module search root by its platform installation location.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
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
    foreach ($Root in $CurrentUser) {
        if ([IO.Path]::GetRelativePath($Root, $Path) -eq '.') { return 'CurrentUser' }
    }
    foreach ($Root in $AllUsers) {
        if ([IO.Path]::GetRelativePath($Root, $Path) -eq '.') { return 'AllUsers' }
    }
    return 'Unknown'
}
