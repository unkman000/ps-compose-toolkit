# tests/run-headless.ps1 - UI 非依存テストの CLI 一括実行(方針: ヘッドレス check は CLI で完結させる)
# 使い方:
#   tests/run-headless.ps1              # ヘッドレス 8 種を順に実行
#   tests/run-headless.ps1 -Quiet       # 失敗した check のみ詳細表示
# 終了コード: 全 PASS=0 / 失敗あり=1(スクリプトを中断しないので全件の結果が見える)
param([switch]$Quiet)
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent

# UI に依存しないテスト(GUI 依存の check-gui* / check-uia は含めない。check-uia はデスクトップセッションが必要なため CI の gui-spike で実行)
$checks = 'access', 'apps', 'contracts', 'fileio', 'logger', 'parse', 'sqlite', 'workflow'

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
Write-Host ("HEADLESS CHECK: ALL PASS ({0}/{1})" -f $checks.Count, $checks.Count) -ForegroundColor Green
exit 0
