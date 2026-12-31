# tests/check-uia.ps1 - UiaRpa.psm1 モジュールのセルフチェック(UI 起動なし・ヘッドレス)
# 外部アプリ(メモ帳)は起動しない: モジュール読込・エクスポート・UIA 列挙のみを検証する。
# rpa-demo のエンドツーエンド(メモ帳操作)は本チェックの対象外(Integration として別途実行者が確認)。
# run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\check-uia.ps1
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root "framework\scripts\modules\UiaRpa.psm1") -Force

# --- 1) エクスポートが存在する ---
foreach ($fn in 'Find-RpaWindow', 'Get-RpaTextTarget', 'Wait-RpaWindowClosed') {
    if (-not (Get-Command $fn -ErrorAction SilentlyContinue)) { throw "export missing: $fn" }
}
'exports OK: Find-RpaWindow / Get-RpaTextTarget / Wait-RpaWindowClosed'

# --- 2) UIA 列挙がヘッドレスで動く(遅延アセンブリ読込の検証): 存在しないマーカーは 0 件 ---
$marker = 'no-such-window-' + [guid]::NewGuid().ToString('N')
$hits = @(Find-RpaWindow -Needle $marker)
if ($hits.Count -ne 0) { throw "nonexistent marker returned $($hits.Count) windows" }
'enumerate OK: nonexistent marker -> 0 windows (UIA assembly lazy-load works)'

# --- 3) 存在しないウィンドウのクローズ確認は即 true(閉じた状態扱い) ---
if (-not (Wait-RpaWindowClosed -Needle $marker -TimeoutSec 2)) {
    throw 'Wait-RpaWindowClosed did not return true for an already-closed (nonexistent) window'
}
'closed-wait OK: nonexistent window -> true'

''
'check-uia: ALL PASS'
