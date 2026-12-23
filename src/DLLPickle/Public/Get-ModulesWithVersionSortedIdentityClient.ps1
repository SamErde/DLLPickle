function Get-ModulesWithVersionSortedIdentityClient {
    <#
    .SYNOPSIS
    Compares the highest usable MSAL file version in each estimated module import candidate.

    .DESCRIPTION
    Searches each candidate for Microsoft.Identity.Client.dll and compares file versions numerically.
    Results are sorted by descending DLLVersion, then Name and ModuleBase. This does not predict which
    assembly will load or recommend an import order. Use -Verbose to see absent files and unusable file versions.
    A missing candidate or a candidate with only unusable file versions produces a nonterminating error.
    Use -ErrorAction Stop to stop on the first error.

    .PARAMETER Name
    Supply literal module names in an array or pipe objects with a Name property.
    All records are compared together. Plain strings do not bind from the pipeline.

    .OUTPUTS
    PSCustomObject with string Name and ModuleBase and System.Version ModuleVersion and DLLVersion.

    .EXAMPLE
    Get-ModulesWithVersionSortedIdentityClient -Name 'Az.Accounts','ExchangeOnlineManagement'
    Compares packaged MSAL file versions for both candidates.

    .EXAMPLE
    Get-ModuleImportCandidate -Name 'Az.Accounts','ExchangeOnlineManagement' | Get-ModulesWithVersionSortedIdentityClient
    Compares both names together. Only the Name property is used to resolve each candidate.
    #>
    [CmdletBinding()]
    param(
        [Parameter(
            Position = 0,
            ValueFromPipelineByPropertyName,
            HelpMessage = 'Enter literal module names to compare.'
        )]
        [string[]]$Name
    )

    begin {
        $Names = [System.Collections.Generic.List[string]]::new()
    } # end begin block

    process {
        if ($PSBoundParameters.ContainsKey('Name')) {
            $Names.AddRange(($Name ?? [string[]]@('')))
        }
    }

    end {
        if (!$Names.Count) { return }
        $Candidates = Get-ModuleImportCandidate -Name $Names
        [object[]]$Results = foreach ($Module in $Candidates) {
            $Files = Get-ChildItem -LiteralPath $Module.ModuleBase -File -Filter 'Microsoft.Identity.Client.dll' -Recurse -Force |
                Where-Object { !$_.LinkTarget -and $_.Name -eq 'Microsoft.Identity.Client.dll' }
            if (-not $Files) {
                Write-Verbose "No 'Microsoft.Identity.Client.dll' found in $($Module.ModuleBase)."
                continue
            }

            $Highest = $null
            foreach ($File in $Files) {
                $Version = $null
                if (![version]::TryParse($File.VersionInfo.FileVersion, [ref]$Version)) {
                    Write-Verbose "Skipping '$($File.FullName)' because its file version is unusable."
                } elseif ($Version -gt $Highest) {
                    $Highest = $Version
                }
            }
            if (!$Highest) {
                Write-Error "No usable MSAL file version for '$($Module.Name)' in '$($Module.ModuleBase)'." -Category InvalidData -TargetObject $Module.ModuleBase
                continue
            }

            [PSCustomObject]@{
                Name          = $Module.Name
                ModuleBase    = $Module.ModuleBase
                ModuleVersion = $Module.Version
                DLLVersion    = $Highest
            }
        }

        # Linguistic sorting can treat distinct filesystem spellings as equal.
        if ($Results.Count -gt 1) {
            [array]::Sort[object]($Results, [Comparison[object]] {
                    param($Left, $Right)
                    $Order = $Right.DLLVersion.CompareTo($Left.DLLVersion)
                    if ($Order) { return $Order }
                    $Order = [string]::CompareOrdinal($Left.Name, $Right.Name)
                    if ($Order) { return $Order }
                    return [string]::CompareOrdinal($Left.ModuleBase, $Right.ModuleBase)
                })
        }
        if ($Results) { $Results }
    } # end block
} # end Get-ModulesWithVersionSortedIdentityClient function
