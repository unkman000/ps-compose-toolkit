# tests/check-uia.ps1 - UiaRpa.psm1 モジュールのセルフチェック(UI アプリ起動なし)
# UIA 列挙にデスクトップセッションが必要なため、CI では gui-spike ジョブで実行する。
# 外部アプリ(メモ帳)は起動しない: モジュール読込・エクスポート・照合/クローズ確認ロジックを検証する。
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

# --- 4) Needle はワイルドカードではなくリテラル部分文字列として照合する ---
$m = Get-Module UiaRpa
if (-not (& $m { Test-RpaNameMatch -Name 'rpa[1] - Notepad' -Needle 'rpa[1]' })) {
    throw 'literal needle rpa[1] did not match (wildcard regression?)'
}
if (& $m { Test-RpaNameMatch -Name 'rpa1 - Notepad' -Needle 'rpa[1]' }) {
    throw 'needle rpa[1] matched rpa1 (wildcard characters interpreted)'
}
'literal needle OK: rpa[1] matches only the literal title'

# --- 5) 列挙失敗は「閉じた」と判定しない(Wait が $true を返さない) ---
& $m {
    function Find-RpaWindow { param([string]$Needle) throw [System.InvalidOperationException]::new('simulated enumeration failure') }
}
if ((Wait-RpaWindowClosed -Needle 'x' -TimeoutSec 1)) {
    throw 'Wait-RpaWindowClosed returned true on enumeration failure'
}
'wait-fail OK: enumeration failure did not report closed'

''
'check-uia: ALL PASS'
