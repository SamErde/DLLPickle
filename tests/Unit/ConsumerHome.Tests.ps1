# Temporary checkpoint A experiment. Keep the unchanged control separate from the real probe.
if ($IsMacOS) {
    Describe 'Inert macOS consumer home' -Tag Unit {
        BeforeAll {
            $ErrorActionPreference = 'Stop'
            $Roots = @{}
            $Tokens = @{}
            $Parent = @{}
            foreach ($Key in 'CFFIXED_USER_HOME', 'HOME', 'USERPROFILE', 'TEMP', 'TMP', 'TMPDIR', 'APPDATA', 'LOCALAPPDATA', 'XDG_CONFIG_HOME', 'PSModulePath') {
                $Parent[$Key] = [Environment]::GetEnvironmentVariable($Key)
            }

            $Worker = {
                param($Nonce, $Case, $Peer, $Executable, $Version, $Clr, $Arch)
                $ErrorActionPreference = 'Stop'
                $PSModuleAutoLoadingPreference = 'None'
                $env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')
                $Work = $PSScriptRoot

                function Get-HomeCategory {
                    <# .SYNOPSIS
                    Classify without normalizing or inspecting an outside location.
                    #>
                    param([string]$Actual)
                    if (!$Actual) { return 'empty' }
                    if ($Actual.Equals("$Work/Library/Application Support", [StringComparison]::Ordinal)) { return 'exact' }
                    if ($Actual.StartsWith("$Work/", [StringComparison]::Ordinal)) { return 'unexpected-inside' }
                    return 'outside'
                }

                try {
                    if (!$IsMacOS -or [Environment]::ProcessPath -cne $Executable -or
                        $PSVersionTable.PSVersion.ToString() -cne $Version -or [Environment]::Version.ToString() -cne $Clr -or
                        [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString() -cne $Arch -or
                        ![Environment]::CurrentDirectory.Equals($Work, [StringComparison]::Ordinal)) { exit 1 }
                    foreach ($Key in 'HOME', 'USERPROFILE', 'TEMP', 'TMP', 'TMPDIR') {
                        if (![string]::Equals([Environment]::GetEnvironmentVariable($Key), $Work, [StringComparison]::Ordinal)) { exit 1 }
                    }
                    if ($Case -ceq 'control') {
                        if ($null -ne $env:CFFIXED_USER_HOME) { exit 1 }
                    } elseif (![string]::Equals($env:CFFIXED_USER_HOME, $Work, [StringComparison]::Ordinal)) { exit 1 }

                    if ($Case -ceq 'negative' -and (Get-HomeCategory "$Peer/Library/Application Support") -cne 'outside') { exit 1 }
                    $Path = ''
                    foreach ($Part in "$Work/Library/Application Support".TrimStart('/').Split('/')) {
                        $Path += "/$Part"
                        $Item = [IO.DirectoryInfo]::new($Path)
                        if ($Item.LinkTarget -or !$Item.Exists) { exit 1 }
                    }
                    $Actual = [Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)
                    $Category = Get-HomeCategory $Actual
                    # Compare spellings only. A match grants no access to the returned path.
                    if ($Category -ceq 'outside') {
                        if (!$Work.StartsWith('/private/var/', [StringComparison]::Ordinal) -or $Work.Length -le '/private/var/'.Length) {
                            $Category = 'no-pair'
                        } elseif ($Actual.Equals($Work.Substring('/private'.Length) + '/Library/Application Support', [StringComparison]::Ordinal)) {
                            $Category = 'var-spelling'
                        }
                    }
                    $Value = '-'
                    if ($Category -ceq 'exact') {
                        $File = [IO.FileInfo]::new("$Actual/sentinel")
                        if ($File.LinkTarget -or !$File.Exists -or $File.Length -ne 32) { exit 1 }
                        $Value = [IO.File]::ReadAllText($File.FullName)
                        if ($Value -cnotmatch '\A[0-9a-f]{32}\z') { exit 1 }
                    }
                    $Bytes = [Text.Encoding]::ASCII.GetBytes("$Nonce|$Category|$Value")
                    $Stream = [IO.File]::Open("$Work/proof", 'Open', 'Write', 'ReadWrite')
                    try { $Stream.Write($Bytes, 0, $Bytes.Length) } finally { $Stream.Dispose() }
                } catch { exit 1 }
            }

            function Get-HomeProof {
                <# .SYNOPSIS
                Bind exactly one receipt to its launch and its independent sentinel.
                #>
                param([string]$Frame, $Nonce, $Token, [string]$Work)
                if ($Frame -cnotmatch '\A([0-9a-f]{32})\|(exact|empty|outside|unexpected-inside|var-spelling|no-pair)\|(-|[0-9a-f]{32})\z') { return 'unknown' }
                if ($Matches[1] -cne $Nonce) { return 'stale' }
                $HasPair = $Work.StartsWith('/private/var/', [StringComparison]::Ordinal) -and $Work.Length -gt '/private/var/'.Length
                if (($HasPair -and $Matches[2] -ceq 'no-pair') -or
                    (!$HasPair -and $Matches[2] -cin 'outside', 'var-spelling')) { return 'unknown' }
                if ($Matches[2] -ceq 'exact') {
                    if ($Matches[3] -ceq '-') { return 'unknown' }
                    if ($Matches[3] -cne $Token) { return 'foreign' }
                } elseif ($Matches[3] -cne '-') { return 'unknown' }
                return $Matches[2]
            }

            function Initialize-HomeFixture {
                <# .SYNOPSIS
                Prepare a fresh private root, resolving only the verified macOS var alias.
                #>
                param($Case)
                $Original = [IO.Directory]::CreateTempSubdirectory().FullName
                $Work = $Original
                if ($Work.StartsWith('/var/', [StringComparison]::Ordinal)) {
                    if ([IO.Directory]::ResolveLinkTarget('/var', $true).FullName -cne '/private/var') { throw }
                    $Work = "/private$Original"
                }
                $Path = ''
                foreach ($Part in $Work.TrimStart('/').Split('/')) {
                    $Path += "/$Part"
                    $Item = [IO.DirectoryInfo]::new($Path)
                    if ($Item.LinkTarget -or !$Item.Exists) { throw }
                }
                if ([int][IO.File]::GetUnixFileMode($Work) -ne 448 -or $Roots.ContainsValue($Work)) { throw }
                $RootProof = [guid]::NewGuid().ToString('N')
                [IO.File]::WriteAllText("$Original/$RootProof", $RootProof)
                if ([IO.File]::ReadAllText("$Work/$RootProof") -cne $RootProof) { throw }
                $Roots[$Case] = $Work
                $Token = [guid]::NewGuid().ToString('N')
                if ($Tokens.ContainsValue($Token)) { throw }
                $Tokens[$Case] = $Token
                foreach ($Path in 'AppData/Local', 'AppData/Roaming', '.config', 'Library/Application Support') {
                    $Directory = Join-Path $Work "$Path/DLLPickle"
                    $null = [IO.Directory]::CreateDirectory($Directory)
                    '{"CheckForUpdates":false,"ShowLogo":false,"SkipLibraries":[]}' | Set-Content -LiteralPath "$Directory/config.json"
                }
                [IO.File]::WriteAllText("$Work/Library/Application Support/sentinel", $Token)
                [IO.File]::WriteAllText("$Work/inert.ps1", $Worker.ToString())
            }

            function Invoke-HomeCheck {
                <# .SYNOPSIS
                Mirror the consumer child environment, varying only the child home override.
                #>
                param($Case)
                $Timer = [Diagnostics.Stopwatch]::StartNew()
                $Child = $Proof = $null
                $Result = 'unknown'
                try {
                    $Work = $Roots[$Case]
                    $Nonce = [guid]::NewGuid().ToString('N')
                    $Executable = [Environment]::ProcessPath
                    if ([IO.Path]::GetFileName($Executable) -cne 'pwsh') { throw }
                    $Start = [Diagnostics.ProcessStartInfo]::new($Executable)
                    $Start.WorkingDirectory = $Work
                    $Start.UseShellExecute = $false
                    $Start.CreateNoWindow = $true
                    $Start.RedirectStandardOutput = $true
                    $Start.RedirectStandardError = $true
                    $Start.Environment.Clear()
                    foreach ($Name in 'SystemRoot', 'WINDIR', 'PATH', 'COMSPEC', 'PATHEXT', 'ProgramFiles', 'ProgramData', 'PROCESSOR_ARCHITECTURE', 'NUMBER_OF_PROCESSORS', 'LANG') {
                        $Value = [Environment]::GetEnvironmentVariable($Name)
                        if ($Value) { $Start.Environment[$Name] = $Value }
                    }
                    foreach ($Name in 'HOME', 'USERPROFILE', 'TEMP', 'TMP', 'TMPDIR') { $Start.Environment[$Name] = $Work }
                    $Start.Environment['APPDATA'] = Join-Path $Work 'AppData/Roaming'
                    $Start.Environment['LOCALAPPDATA'] = Join-Path $Work 'AppData/Local'
                    $Start.Environment['XDG_CONFIG_HOME'] = Join-Path $Work '.config'
                    $Start.Environment['POWERSHELL_TELEMETRY_OPTOUT'] = '1'
                    $Start.Environment['POWERSHELL_UPDATECHECK'] = 'Off'
                    $Start.Environment['AZUREPS_DISABLE_TELEMETRY'] = '1'
                    if ($Case -cne 'control') { $Start.Environment['CFFIXED_USER_HOME'] = $Work }

                    $Arch = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()
                    $Arguments = @('-NoProfile', '-NonInteractive', '-File', "$Work/inert.ps1", $Nonce, $Case, $Roots.first,
                        $Executable, $PSVersionTable.PSVersion.ToString(), [Environment]::Version.ToString(), $Arch)
                    foreach ($Argument in $Arguments) { $Start.ArgumentList.Add($Argument) }
                    $Proof = [IO.File]::Open("$Work/proof", 'CreateNew', 'ReadWrite', 'ReadWrite')
                    $Child = [Diagnostics.Process]::Start($Start)
                    $OutTask = $Child.StandardOutput.BaseStream.CopyToAsync([IO.Stream]::Null)
                    $ErrTask = $Child.StandardError.BaseStream.CopyToAsync([IO.Stream]::Null)
                    if (!$Child.WaitForExit([Math]::Max(0, [int](60000 - $Timer.ElapsedMilliseconds))) -or
                        ![Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($OutTask, $ErrTask), [Math]::Max(0, [int](60000 - $Timer.ElapsedMilliseconds))) -or
                        $Child.ExitCode -ne 0 -or $Timer.ElapsedMilliseconds -ge 60000) { throw }
                    if ($Proof.Length -lt 40 -or $Proof.Length -gt 96) { throw }
                    $Bytes = [byte[]]::new($Proof.Length)
                    $Proof.ReadExactly($Bytes, 0, $Bytes.Length)
                    $Frame = [Text.Encoding]::ASCII.GetString($Bytes)
                    $Result = Get-HomeProof -Frame $Frame -Nonce $Nonce -Token $Tokens[$Case] -Work $Work
                    if ($Case -ceq 'negative' -and $Result -ceq 'exact') {
                        if ((Get-HomeProof -Frame $Frame -Nonce $Nonce -Token $Tokens.first -Work $Work) -cne 'foreign' -or
                            (Get-HomeProof -Frame $Frame -Nonce ([guid]::NewGuid().ToString('N')) -Token $Tokens[$Case] -Work $Work) -cne 'stale') { throw }
                    }
                } catch { $Result = 'unknown' }
                finally {
                    if ($Proof) { $Proof.Dispose() }
                    if ($Child) {
                        try {
                            if (!$Child.HasExited) {
                                $Child.Kill($true)
                                $null = $Child.WaitForExit(1000)
                            }
                            $Child.Dispose()
                        } catch { $Result = 'unknown' }
                    }
                }
                foreach ($Key in $Parent.Keys) {
                    if (![string]::Equals($Parent[$Key], [Environment]::GetEnvironmentVariable($Key), [StringComparison]::Ordinal)) { throw 'Parent changed.' }
                }
                if ($Timer.ElapsedMilliseconds -ge 60000 -or
                    $Result -cnotin 'exact', 'empty', 'outside', 'unexpected-inside', 'var-spelling', 'no-pair') { throw 'Home category unknown.' }
                if ($Result -cne 'exact') { throw "Home category $Result." }
            }

            try {
                foreach ($Case in 'control', 'first', 'second', 'negative') { Initialize-HomeFixture $Case }
            } catch { throw 'Home fixture unknown.' }
        }

        AfterAll {
            foreach ($Work in $Roots.Values) {
                try { [IO.Directory]::Delete($Work, $true) } catch { throw 'Home cleanup failed.' }
            }
        }

        It 'measures the unchanged environment' {
            Invoke-HomeCheck 'control'
        }

        It 'resolves the first private candidate' {
            Invoke-HomeCheck 'first'
        }

        It 'resolves the second private candidate' {
            Invoke-HomeCheck 'second'
        }

        It 'rejects a sibling path and stale or foreign proof' {
            Invoke-HomeCheck 'negative'
        }
    }
}
