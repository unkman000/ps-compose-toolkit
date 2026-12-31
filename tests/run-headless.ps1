# tests/run-headless.ps1 - UI アプリを起動しないテストの CLI 一括実行(方針: ヘッドレス check は CLI で完結させる)
# 使い方:
#   tests/run-headless.ps1              # ヘッドレス 8 種を順に実行
#   tests/run-headless.ps1 -Quiet       # 失敗した check のみ詳細表示
# 終了コード: 全 PASS=0 / 失敗あり=1(スクリプトを中断しないので全件の結果が見える)
param([switch]$Quiet)
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent

# UI アプリを起動しないテスト(GUI アプリの E2E は check-gui*)。
# uia は UIA 列挙にデスクトップセッションが必要なため、デスクトップ上で実行すること。
$checks = 'access', 'apps', 'contracts', 'fileio', 'logger', 'parse', 'uia', 'workflow'

$failed = @()
foreach ($c in $checks) {
    $file = Join-Path $root "tests\check-$c.ps1"
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $file 2>&1
    $sw.Stop()
    $ok = ($LASTEXITCODE -eq 0) -and ($out | Where-Object { $_ -match 'ALL PASS|ALL CLEAN|ALL OK' })
    if ($ok) {
        Write-Host ("PASS  check-{0}  ({1} ms)" -f $c, $sw.ElapsedMilliseconds)
        if (-not $Quiet) { $out | ForEach-Object { Write-Host ("    " + $_) -ForegroundColor DarkGray } }
    } else {
        Write-Host ("FAIL  check-{0}  ({1} ms)" -f $c, $sw.ElapsedMilliseconds) -ForegroundColor Red
        $out | ForEach-Object { Write-Host ("    " + $_) }
        $failed += $c
    }
}

Write-Host ''
if ($failed.Count) {
    Write-Host ("HEADLESS CHECK: FAILED ({0})" -f ($failed -join ', ')) -ForegroundColor Red
    exit 1
}
Write-Host 'HEADLESS CHECK: ALL PASS (8/8)' -ForegroundColor Green
exit 0
