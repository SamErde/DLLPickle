# Temporary #273 synthetic record. No live or user data.
if ($IsMacOS -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:RUNNER_OS -ceq 'macOS' -and
    $env:GITHUB_EVENT_NAME -ceq 'pull_request' -and $env:GITHUB_REPOSITORY_ID -ceq '1015353623' -and
    $env:GITHUB_ACTOR -ceq 'SamErde' -and $env:GITHUB_RUN_ATTEMPT -ceq '1' -and
    $env:GITHUB_BASE_REF -ceq 'main' -and $env:GITHUB_HEAD_REF -ceq 'codex/273-mac-transport' -and
    $env:GITHUB_REF -cmatch '\Arefs/pull/[1-9][0-9]*/merge\z' -and
    $env:GITHUB_WORKFLOW_REF -ceq "SamErde/DLLPickle/.github/workflows/Build Module.yml@$env:GITHUB_REF" -and
    $env:GITHUB_WORKFLOW_SHA -ceq $env:GITHUB_SHA -and
    $env:MT_BINDING -cmatch '\A[1-9][0-9]{0,12}(:[0-9]{1,20}){6}\z' -and
    $env:MT_INVOCATION -cmatch '\A[1-9][0-9]{0,19}\|1\|(default|7\.4\.21|7\.5\.12|7\.6\.7)\|[a-f0-9]{40}\|[a-f0-9]{32}\z' -and
    $env:MT_INVOCATION.Split('|')[0] -ceq $env:GITHUB_RUN_ID -and
    $env:MT_INVOCATION.Split('|')[3] -ceq $env:GITHUB_SHA -and
    (($env:GITHUB_JOB -ceq 'build' -and $env:MT_INVOCATION.Split('|')[2] -ceq 'default' -and $env:RUNNER_ARCH -ceq 'ARM64') -or
        ($env:GITHUB_JOB -ceq 'runtime-tests' -and $env:MT_INVOCATION.Split('|')[2] -cne 'default' -and $env:RUNNER_ARCH -ceq 'X64'))) {
    Describe 'Mac transport preflight' -Tag Unit {
        It 'records one synthetic challenge before checking the result' {
            $Timer = [Diagnostics.Stopwatch]::StartNew()
            $Anchor = $env:RUNNER_TEMP
            if ($Anchor -cnotmatch '\A(/[a-zA-Z0-9_-][a-zA-Z0-9_.-]*)+\z') { throw 'Invalid temp anchor.' }
            $Ancestor = ''
            foreach ($Component in $Anchor.TrimStart('/').Split('/')) {
                $Ancestor += "/$Component"
                if ([IO.DirectoryInfo]::new($Ancestor).LinkTarget) { throw 'Linked temp ancestor.' }
            }
            $Root = "$Anchor/mt273-$($env:MT_INVOCATION.Split('|')[4])"
            $Binding = $env:MT_BINDING.Split(':')
            $Index = 1
            foreach ($Folder in @($Anchor, $Root, "$Root/in")) {
                $Directory = [IO.DirectoryInfo]::new($Folder)
                if (!$Directory.Exists -or $Directory.LinkTarget) { throw 'Invalid synthetic directory.' }
                $Entry = (Microsoft.PowerShell.Management\Get-Item -Force -LiteralPath $Folder -ErrorAction Stop).UnixStat
                if ("$($Entry.UserId)" -cne $Binding[0] -or "$($Entry.DeviceId)" -cne $Binding[$Index] -or
                    "$($Entry.Inode)" -cne $Binding[$Index + 1] -or
                    ($Index -gt 1 -and [int][IO.File]::GetUnixFileMode($Folder) -ne 448)) {
                    throw 'Synthetic directory identity changed.'
                }
                $Index += 2
            }
            if ($Directory.GetFileSystemInfos().Length -ne 0) { throw 'Stale synthetic input.' }
            $Process = [Environment]::ProcessPath
            if ([IO.Path]::GetFileName($Process) -cne 'pwsh' -or
                ![string]::Equals($Process, (Join-Path $PSHOME 'pwsh'), [StringComparison]::Ordinal)) {
                throw 'Unexpected synthetic test executable.'
            }
            $HostDigest = (Get-FileHash -LiteralPath $Process -Algorithm SHA256).Hash.ToLowerInvariant()
            $Version = $PSVersionTable.PSVersion.ToString()
            $Clr = [Environment]::Version.ToString()
            $Architecture = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()
            $Disposition = 'publish'
            $Body = "MT1|$env:MT_INVOCATION|$Version|$Clr|$Architecture|$HostDigest|$Disposition|1:attempt:3|2:ack:2|3:complete:1"
            $Pending = [IO.Path]::Combine($Directory.FullName, 'pending')
            $Options = [IO.FileStreamOptions]::new()
            $Options.Mode = [IO.FileMode]::CreateNew
            $Options.Access = [IO.FileAccess]::Write
            $Options.Share = [IO.FileShare]::None
            $Options.UnixCreateMode = [IO.UnixFileMode]384
            $Stream = [IO.File]::Open($Pending, $Options)
            try {
                $Bytes = [Text.Encoding]::ASCII.GetBytes($Body)
                $Stream.Write($Bytes, 0, $Bytes.Length)
                $Stream.Flush($true)
            } finally {
                $Stream.Dispose()
            }
            [IO.File]::Move($Pending, [IO.Path]::Combine($Directory.FullName, 'record'), $false)
            if ($Timer.ElapsedMilliseconds -ge 10000) { throw 'Synthetic writer deadline.' }
            1 | Should -Be 1 -Because 'MT273 synthetic assertion'
        }
    }
}
