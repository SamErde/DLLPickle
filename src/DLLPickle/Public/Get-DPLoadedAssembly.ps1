function Get-DPLoadedAssembly {
    <#
    .SYNOPSIS
    Lists loaded assembly instances in the current PowerShell process.

    .DESCRIPTION
    Takes one snapshot in the affected process. Omit -Name for all assemblies.
    Each matching instance produces one row, including identical rows across contexts.
    Rows sort by assembly name, numeric version, context name and location. No match produces no output.
    Presence cannot establish which command used an assembly or whether a service will connect.
    Use Get-DPModuleDll in a separate clean process to compare files on disk.

    .PARAMETER Name
    Simple assembly names or PowerShell wildcard patterns, matched without regard to case.
    Multiple matches select an instance once. Malformed patterns fail before output.

    .INPUTS
    None. This command does not accept pipeline input.

    .OUTPUTS
    DLLPickle.LoadedAssembly. The table shows AssemblyName (simple name), AssemblyVersion
    (System.Version when available), LoadContext (runtime name) and Location (path when available).
    Assembly versions can differ from module, product and file versions. The table labels unnamed
    contexts <unnamed> and private contexts named Default as Private: Default.
    Format-List * also shows IsDefault (Boolean, based on context identity) and IsDynamic
    (Boolean). Dynamic and memory-only assemblies can lack a file location.

    .EXAMPLE
    Get-DPLoadedAssembly -Name Microsoft.Identity.Client | Format-List *
    Inspect each loaded MSAL instance after imports.

    .EXAMPLE
    Get-DPLoadedAssembly | Group-Object AssemblyName | Where-Object Count -GT 1
    Find names with multiple loaded instances.
    #>
    [CmdletBinding(PositionalBinding = $false)]
    [OutputType('DLLPickle.LoadedAssembly')]
    param(
        [Parameter()]
        [SupportsWildcards()]
        [ValidateNotNullOrEmpty()]
        [string[]]$Name
    )

    $Patterns = foreach ($Value in $Name) {
        $Pattern = [WildcardPattern]::new($Value, 'IgnoreCase')
        # PowerShell parses a pattern on first use. Validate even those masked by earlier matches.
        try {
            $null = $Pattern.IsMatch('')
        } catch {
            $PSCmdlet.ThrowTerminatingError($_)
        }
        $Pattern
    }

    $Rows = foreach ($Assembly in [AppDomain]::CurrentDomain.GetAssemblies()) {
        $Identity = $Assembly.GetName()
        if ($Patterns) {
            $Matched = $false
            foreach ($Pattern in $Patterns) {
                if ($Pattern.IsMatch($Identity.Name)) {
                    $Matched = $true
                    break
                }
            }
            if (!$Matched) { continue }
        }

        $Context = [System.Runtime.Loader.AssemblyLoadContext]::GetLoadContext($Assembly)
        [PSCustomObject]@{
            PSTypeName      = 'DLLPickle.LoadedAssembly'
            AssemblyName    = $Identity.Name
            AssemblyVersion = $Identity.Version
            LoadContext     = $Context.Name
            Location        = if (!$Assembly.IsDynamic) { $Assembly.Location }
            IsDefault       = [object]::ReferenceEquals($Context, [System.Runtime.Loader.AssemblyLoadContext]::Default)
            IsDynamic       = $Assembly.IsDynamic
        }
    }
    # A caller's Sort-Object defaults (notably -Unique) must not hide instances.
    $PSDefaultParameterValues = @{ Disabled = $true }
    $Rows | Sort-Object AssemblyName, AssemblyVersion, LoadContext, Location -Stable -CaseSensitive -Culture 'en-US'
}
