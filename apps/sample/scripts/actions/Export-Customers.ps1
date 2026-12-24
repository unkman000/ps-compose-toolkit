# apps/sample/scripts/actions/Export-Customers.ps1
# Workflow Action: 結果CSV出力。サマリ文字列を返す(UIの完了表示に使われる)。
function global:Export-Customers {
    <#
    .SYNOPSIS
        Workflow Action: $Context.OutRows を CSV へ出力する
    #>
    param(
        [hashtable]$Context = @{},
        [string]$OutputPath
    )
    if (-not $OutputPath) { $OutputPath = 'data\out\customers_result.csv' }
    if (-not [System.IO.Path]::IsPathRooted($OutputPath)) { $OutputPath = Join-Path $global:BaseDir $OutputPath }
    $outDir = Split-Path $OutputPath -Parent
    if ($outDir -and -not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }

    Save-FileRows $OutputPath @($Context['OutRows'])
    Write-AppLog -Source 'Export-Customers' -Level 'INFO' -Message "output=$OutputPath ok=$($Context['OkCount']) skip=$($Context['SkipCount'])"
    "imported ok=$($Context['OkCount']) skip=$($Context['SkipCount']) -> $OutputPath"
}
