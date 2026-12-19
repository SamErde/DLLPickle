[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RequestPath,
    [Parameter(Mandatory)][string]$ResultPath
)

$ErrorActionPreference = 'Stop'
$PSModuleAutoLoadingPreference = 'None'
try {
    $null = [Reflection.Assembly]::LoadFrom("$PSScriptRoot/Reader.dll")
    $env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')
    $Management = "$PSHOME/Modules/Microsoft.PowerShell.Management"
    Import-Module "$Management/Microsoft.PowerShell.Management.psd1" -ErrorAction Stop
    $Command = @(Get-Command Split-Path -All)
    if ($Command.Count -ne 1 -or $Command[0].CommandType -ne 'Cmdlet' -or
        $Command[0].ModuleName -cne 'Microsoft.PowerShell.Management' -or
        $Command[0].Module.ModuleBase -cnotin $Management, $PSHOME -or
        $Command[0].ImplementingType.Assembly.Location -cne "$PSHOME/Microsoft.PowerShell.Commands.Management.dll") {
        exit 71
    }
    $Parent = Split-Path $RequestPath -Parent
    if ([Reader]::Begin($RequestPath, $ResultPath, $PSVersionTable.PSVersion.ToString(), $Parent)) {
        $Accepted = $true
        $ConfigHome = $null
        try {
    $ConfigHome = [Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)
    if (!$ConfigHome -or ![IO.Path]::GetFullPath($ConfigHome).StartsWith((Split-Path $RequestPath -Parent) + [IO.Path]::DirectorySeparatorChar)) {
        throw 'The host did not isolate its application data.'
    }
        } catch {
            if (!$ConfigHome -or $_.Exception.Message -cne 'The host did not isolate its application data.' -or
                $_.InvocationInfo.Line.Trim() -cne "throw 'The host did not isolate its application data.'") { exit 72 }
            $Accepted = $false
        }
        [Reader]::Guard($ConfigHome, $Accepted)
    }
    [Reader]::Close()
} catch { exit 73 }
