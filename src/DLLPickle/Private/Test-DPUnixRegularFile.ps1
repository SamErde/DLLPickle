function Test-DPUnixRegularFile {
    <#
    .SYNOPSIS
    Checks a literal Unix filename that the PowerShell provider would normalize.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [string]$LiteralPath
    )

    # Get-Item treats backslashes as separators. POSIX test can check this exact
    # path without opening a pipe. Use the system utility without a shell or PATH.
    $Utility = if ([IO.File]::Exists('/usr/bin/test')) { '/usr/bin/test' } else { '/bin/test' }
    $Start = [Diagnostics.ProcessStartInfo]::new($Utility)
    $Start.UseShellExecute = $false
    $Start.ArgumentList.Add('-f')
    $Start.ArgumentList.Add($LiteralPath)
    $Check = [Diagnostics.Process]::Start($Start)
    try {
        $Check.WaitForExit()
        if ($Check.ExitCode -eq 0) { return $true }
        if ($Check.ExitCode -eq 1) {
            # A missing or inaccessible path also makes test return false.
            $null = [IO.File]::GetAttributes($LiteralPath)
            return $false
        }
        throw "Cannot determine file type for '$LiteralPath' (test exited $($Check.ExitCode))."
    } finally {
        $Check.Dispose()
    }
}
