# measure-etl.ps1 - 大量データでのサンプル ETL 計測(ロードマップ: 実測が必要な候補)
# 使い方:
#   tools/measure-etl.ps1 -Rows 1000
#   tools/measure-etl.ps1 -Rows 10000 -Json results\etl-measure.json
# 出力: 全体所要・行/秒・T_Log のタイムスタンプから求めた Action 毎の所要(目安)
# 前提: リポジトリルートから実行(data/in に CSV を生成、data/data.accdb は自動生成)
param(
    [int]$Rows = 1000,
    [int]$InvalidRows = 5,
    [string]$Json
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
foreach ($m in 'AccessDb','SqlLoader','FolderPicker','WpfBuilder','WorkflowRunner','FileIo','Logger','AppLoader') {
    Import-Module (Join-Path $root "framework\scripts\modules\$m.psm1") -Force -Global
}
$global:BaseDir = $root
$global:AppsDir = Join-Path $root 'apps'
$apps = Import-Apps -AppsDir $global:AppsDir
if (-not $apps['sample']) { throw 'sample app not loaded' }

# 1) 大量データ CSV を生成(有効 $Rows 件 + 不正 $InvalidRows 件)
$inCsv = Join-Path $root 'data\in\customers.csv'
$inBak = "$inCsv.measure-bak"
if (Test-Path -LiteralPath $inBak) {
    if (Test-Path -LiteralPath $inCsv) {
        # 前回異常終了時の退避を改名保存してから、今回の退避を取り直す
        # (-Force なし: 同名があれば失敗で止まる。並行実行での退避上書きを防ぐ)
        Move-Item -LiteralPath $inBak -Destination ("$inBak-prev-" + (Get-Date -Format 'yyyyMMddHHmmss'))
        Move-Item -LiteralPath $inCsv -Destination $inBak -Force
    }
    # 入力が無い場合は既存の退避をこの実行の退避として使う(正常終了時に復元される)
} elseif (Test-Path -LiteralPath $inCsv) {
    Move-Item -LiteralPath $inCsv -Destination $inBak -Force
} else {
    $inBak = $null
}
New-Item -ItemType Directory -Path (Split-Path $inCsv -Parent) -Force | Out-Null
$resCsv = Join-Path $root 'data\out\customers_result.csv'
$resBak = $null
if (Test-Path -LiteralPath $resCsv) { $resBak = $resCsv + '.measure-bak'; Move-Item -LiteralPath $resCsv -Destination $resBak -Force }
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('Name,Amount')
$inv = [System.Globalization.CultureInfo]::InvariantCulture
for ($i = 1; $i -le $Rows; $i++) { $lines.Add(('計測顧客{0:D6},{1}' -f $i, ($i * 1.5).ToString($inv))) }
for ($i = 1; $i -le $InvalidRows; $i++) { $lines.Add(('不正顧客{0},abc' -f $i)) }
[IO.File]::WriteAllLines($inCsv, $lines)   # BOM 無し UTF-8(実データと同一形式)
Write-Host ("fixture: " + ($Rows + $InvalidRows) + " rows (valid $Rows + invalid $InvalidRows)")

# 2) 捨て DB でエンジン初期化(実データに触れない)
$global:DbPath = Join-Path $env:TEMP ("etl-measure-" + [guid]::NewGuid().ToString('N').Substring(0,8) + ".accdb")
Initialize-Store -DbPath $global:DbPath -AppJson (Get-MergedTables) | Out-Null
$global:Cn = New-AccessConnection -DbPath $global:DbPath

$mark = 'measure-' + [guid]::NewGuid().ToString('N').Substring(0,8)
try {
    Sync-Workflows -Connection $global:Cn | Out-Null
    $t0 = $mark + '-start'
    Write-AppLog -Source $t0 -Level 'INFO' -Message 'begin'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-Workflow -WorkflowId 'import-customers'
    $sw.Stop()
    $totalMs = $sw.ElapsedMilliseconds
    $rs = ($r | Out-String).Trim()
    Write-Host ("result: " + $rs)
    if ($rs -notmatch ('ok=' + $Rows)) { throw ("workflow did not import all rows: " + $rs) }

    # 3) T_Log のタイムスタンプから Action 毎の所要(目安)を算出
    # 備考: T_Log は Action 完了時に 1 行書かれるのみで、ステージ別の分解能は無い(全体時間で判断する)
    Write-Host ("total: " + $totalMs + " ms  rows/sec: " + [Math]::Round($Rows * 1000.0 / [Math]::Max(1, $totalMs), 1))

    $outCsv = Join-Path $root 'data\out\customers_result.csv'
    if (Test-Path $outCsv) {
        $n = @(Get-FileRows -Path $outCsv).Count
        Write-Host ("output rows: " + $n)
    }

    if ($Json) {
        @{ rows = $Rows; invalidRows = $InvalidRows; totalMs = $totalMs;
          rowsPerSec = [Math]::Round($Rows * 1000.0 / [Math]::Max(1, $totalMs), 1) } |
            ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $Json -Encoding UTF8
        Write-Host ("json written: " + $Json)
    }
} finally {
    $global:Cn.Close(); $global:Cn = $null
    # 退避した利用者の CSV を復元し、計測用のファイルを消す
    if ($inBak) { Move-Item -LiteralPath $inBak -Destination $inCsv -Force } else { Remove-Item -LiteralPath $inCsv -Force -ErrorAction SilentlyContinue }
    if ($resBak) { Move-Item -LiteralPath $resBak -Destination $resCsv -Force } else { Remove-Item -LiteralPath $resCsv -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 300
    [System.Data.OleDb.OleDbConnection]::ReleaseObjectPool()
    [GC]::Collect(); [GC]::WaitForPendingFinalizers(); Start-Sleep -Milliseconds 200
    Remove-Item -LiteralPath $global:DbPath -Force -ErrorAction SilentlyContinue
}
