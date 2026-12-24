function Get-SqlText {
    param(
        [Parameter(Mandatory=$true)][string]$SqlDir,
        [Parameter(Mandatory=$true)][string]$Name
    )
    $path = Join-Path $SqlDir "$Name.sql"
    if (-not (Test-Path -LiteralPath $path)) {
        throw "SQL not found: $path"
    }
    # strip "-- comment" lines: ACE OleDb rejects statements containing them
    $lines = Get-Content -LiteralPath $path -Encoding UTF8 | Where-Object { $_ -notmatch '^\s*--' }
    return ($lines -join "`r`n")
}
Export-ModuleMember -Function Get-SqlText
