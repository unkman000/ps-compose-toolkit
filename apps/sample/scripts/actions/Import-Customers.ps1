# apps/sample/scripts/actions/Import-Customers.ps1
# Workflow Action: CSV 取込(読み込みのみ)。検証と DB 反映は Transfer-Customers が行う。
# 呼び出し経路: WorkflowRunner (M_WorkflowStep.ActionName) または import.ps1 (互換シム)
function global:Import-Customers {
    <#
    .SYNOPSIS
        Workflow Action: 顧客CSVを読み込み $Context.RawRows へ積む
    .EXAMPLE
        Import-Customers -Context $ctx -InputPath 'data\in\customers.csv'
    #>
    param(
        [hashtable]$Context = @{},
        [string]$InputPath
    )
    if (-not $InputPath) { $InputPath = 'data\in\customers.csv' }
    if (-not [System.IO.Path]::IsPathRooted($InputPath)) { $InputPath = Join-Path $global:BaseDir $InputPath }
    $Context['RawRows']   = @(Get-FileRows $InputPath)
    $Context['InputPath'] = $InputPath
    Write-AppLog -Source 'Import-Customers' -Level 'INFO' -Message "rows=$($Context.RawRows.Count) input=$InputPath"
}
