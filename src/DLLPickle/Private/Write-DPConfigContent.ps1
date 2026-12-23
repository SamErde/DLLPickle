function Write-DPConfigContent {
    param(
        [Parameter(Mandatory)]
        [IO.FileStream]$Stream,

        [Parameter(Mandatory)]
        [string]$JsonContent
    )

    $Bytes = [Text.Encoding]::UTF8.GetBytes($JsonContent + [Environment]::NewLine)
    $Stream.Write($Bytes, 0, $Bytes.Length)
    $Stream.Flush()
}
