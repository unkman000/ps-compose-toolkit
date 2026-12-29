# apps/sample/scripts/import.ps1 - 互換用エントリ (タスクスケジューラ等の単独実行用)
# 通常のUI実行は app.json → workflowId → WorkflowRunner → Action の経路を使う (本ファイルを経由しない)。
# 本ファイルは同じ Action を順に呼ぶだけの互換シム。
param(
    [string]$InputPath,
    [string]$OutputPath
)
$ErrorActionPreference = 'Stop'

# --- 単独実行(タスクスケジューラ)対応: GUI経由なら各モジュールは既にロード済み ---
if (-not (Get-Command Get-FileRows -ErrorAction SilentlyContinue)) {
    $iteRoot = (Get-Item (Join-Path $PSScriptRoot '..\..\..')).FullName   # scripts → sample → apps → リポジトリルート
    foreach ($m in 'FileIo', 'AccessDb', 'Logger', 'SqlLoader', 'AppLoader') {
        Import-Module (Join-Path $iteRoot "framework\scripts\modules\$m.psm1") -Force -Global
    }
    if (-not $global:BaseDir) { $global:BaseDir = $iteRoot }
    # app テーブル同期必須: AppJson 省略だと新規DBに customers 等が作られず全行 skip になる(CI 実測 2026-12-29)
    Import-Apps -AppsDir (Join-Path $iteRoot 'apps') | Out-Null
    Initialize-Store -DbPath (Join-Path $iteRoot 'data\data.accdb') -AppJson (Get-MergedTables) | Out-Null
    $global:Cn = New-AccessConnection -DbPath (Join-Path $iteRoot 'data\data.accdb')
}

# --- Action 定義を取り込む (GUI経由なら AppLoader が dot-source 済み) ---
if (-not (Get-Command Import-Customers -ErrorAction SilentlyContinue)) {
    Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'actions') -Filter '*.ps1' | ForEach-Object { . $_.FullName }
}

# --- 同じ Action を順に呼ぶ (Workflow のステップ順と同じ) ---
$ctx = @{}
Import-Customers   -Context $ctx -InputPath $InputPath
Transfer-Customers -Context $ctx
Export-Customers   -Context $ctx -OutputPath $OutputPath
