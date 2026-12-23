function Get-DPPackageFileMatch {
    param($Package, [Collections.Generic.HashSet[string]]$Names)

    if ($Package.Type -ne 'Module') { return }
    foreach ($Path in ([string]$Package.AdditionalMetadata.FileList).Split('|')) {
        $Leaf = $Path.Substring($Path.LastIndexOfAny([char[]]'\/') + 1)
        if ($Names.Contains($Leaf)) {
            [pscustomobject]@{ RelativePath = $Path; FileName = $Leaf }
        }
    }
}
