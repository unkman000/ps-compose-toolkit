# tests/check-uia-enum-fail.ps1 - UiaRpa.psm1 の「列挙失敗」経路の故障注入検証(UI 起動なし)
# モジュールの照合行を throw に置き換えた一時コピーを読み込み、Find が空配列を返さず
# 例外を投げ、Wait が $true を返さず $false を返すことを確認する。
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$modulePath = Join-Path $root 'framework\scripts\modules\UiaRpa.psm1'
$src = Get-Content -LiteralPath $modulePath -Raw
$target = 'if (Test-RpaNameMatch -Name $w.Current.Name -Needle $Needle) { $hits += $w }'
if ($src.IndexOf($target) -lt 0) { throw "fixture: target line not found in $modulePath" }
$src = $src.Replace($target, "throw 'simulated enumeration failure'")
$tmp = Join-Path $env:TEMP ('uia-rpa-enum-fail-{0}.psm1' -f [guid]::NewGuid().ToString('N'))
Set-Content -LiteralPath $tmp -Value $src -Encoding UTF8
try {
    Import-Module $tmp -Force

    $threw = $false
    try {
        $null = Get-RpaWindowByTitle -Needle 'x'
    } catch {
        $threw = $true
    }
    if (-not $threw) { throw 'Get-RpaWindowByTitle returned instead of throwing on enumeration failure' }

    $closed = Wait-RpaWindowClosed -Needle 'x' -TimeoutSec 1
    if ($closed -ne $false) { throw "Wait-RpaWindowClosed returned $closed on enumeration failure (expected false)" }
    Write-Host 'enum-fail OK: enumeration failure propagates / no false closed'
}
finally {
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
}