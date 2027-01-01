# tests/check-uia-enum-fail.ps1 - UIA の代替ルートで照合と列挙/名前の読取失敗を検証する(デスクトップ不要)
# check-uia.ps1 から別プロセスで実行し、実際の UIA 型とモジュール状態を混在させない。
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$modulePath = Join-Path $root 'framework\scripts\modules\UiaRpa.psm1'
$m = Import-Module $modulePath -Force -PassThru
try {
    & $m { Import-UiaAssembly }

    # ウィンドウの名前はモジュール本体と同じ GetCurrentPropertyValue 経由で読む。
    # NameFailure を設定するとその例外を送出し、例外が $null に抑制されないことを確認する。
    function New-FixtureWindow {
        param([string]$Name, $NameFailure = $null)
        $w = [pscustomobject]@{ Name = $Name; NameFailure = $NameFailure }
        $w | Add-Member -MemberType ScriptMethod -Name GetCurrentPropertyValue -Value {
            param($property)
            if ($this.NameFailure) { throw $this.NameFailure }
            return $this.Name
        }
        return $w
    }

    $fixture = [pscustomobject]@{
        Failure = $null
        Windows = @(
            (New-FixtureWindow -Name 'RPA[1] - Notepad')
            (New-FixtureWindow -Name 'rpa1 - Notepad')
            (New-FixtureWindow -Name '')
        )
    }
    $fixture | Add-Member -MemberType ScriptMethod -Name FindAll -Value {
        param($scope, $condition)
        if ($this.Failure) { throw $this.Failure }
        return $this.Windows
    }
    & $m {
        param($fixtureRoot)
        $script:uiaFixtureRoot = $fixtureRoot
        function script:Get-UiaRootElement { return $script:uiaFixtureRoot }
    } $fixture

    # リテラル部分一致(ワイルドカード解釈なし)
    $hits = @(Get-RpaWindowByTitle -Needle 'rpa[1]')
    if ($hits.Count -ne 1 -or $hits[0].Name -cne 'RPA[1] - Notepad') {
        throw 'literal needle rpa[1] did not match only the expected title'
    }
    Write-Host 'literal needle OK: rpa[1] matches only the literal title'

    # 列挙失敗は空配列にせず例外として伝播し、閉じたと判定しない
    $ErrorActionPreference = 'Continue'
    foreach ($failure in @(
        [System.Windows.Automation.ElementNotAvailableException]::new('simulated UIA failure')
        [System.Runtime.InteropServices.COMException]::new('simulated COM failure')
    )) {
        $fixture.Failure = $failure
        $caught = $null
        try {
            $null = Get-RpaWindowByTitle -Needle 'x'
        } catch {
            $caught = $_
        }
        # COM 例外も UIA 例外と同じ列挙エラー処理を通ることを確認する。
        if (-not $caught -or -not $caught.Exception.Message.StartsWith('UIA ウィンドウ列挙に失敗しました: ') -or
            -not $caught.Exception.Message.Contains($failure.Message)) {
            throw "Get-RpaWindowByTitle did not report the injected enumeration failure: $($failure.GetType().Name)"
        }
        if ((Wait-RpaWindowClosed -Needle 'x' -TimeoutSec 1) -ne $false) {
            throw "Wait-RpaWindowClosed did not return false for $($failure.GetType().Name)"
        }
    }
    $fixture.Failure = $null
    Write-Host 'enum-fail OK: enumeration failure propagates / no false closed'

    # 名前読取の失敗: ElementNotAvailable は消えたウィンドウとしてスキップし、
    # それ以外の例外は「閉じた」にせず伝播する(以前の $true 誤判定の回帰)。
    $fixture.Windows[0].NameFailure = [System.Windows.Automation.ElementNotAvailableException]::new('stale window')
    $hits = @(Get-RpaWindowByTitle -Needle 'Notepad')
    if ($hits.Count -ne 1 -or $hits[0].Name -cne 'rpa1 - Notepad') {
        throw 'a window with ElementNotAvailable on name read was not skipped'
    }
    Write-Host 'name-read skip OK: ElementNotAvailable window skipped'

    $fixture.Windows[0].NameFailure = $null
    $fixture.Windows[1].NameFailure = [System.Runtime.InteropServices.COMException]::new('simulated name read failure')
    $caught = $null
    try {
        $null = Get-RpaWindowByTitle -Needle 'rpa'
    } catch {
        $caught = $_
    }
    if (-not $caught -or -not $caught.Exception.Message.StartsWith('UIA ウィンドウ列挙に失敗しました: ') -or
        -not $caught.Exception.Message.Contains('simulated name read failure')) {
        throw 'name read failure was not reported as an enumeration failure'
    }
    if ((Wait-RpaWindowClosed -Needle 'rpa' -TimeoutSec 1) -ne $false) {
        throw 'Wait-RpaWindowClosed returned true for a name read failure'
    }
    Write-Host 'name-read fail OK: name read failure propagates / no false closed'
}
finally {
    Remove-Module -ModuleInfo $m
}