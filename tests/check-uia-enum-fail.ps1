# tests/check-uia-enum-fail.ps1 - UIA の代替ルートで照合と列挙失敗を検証する(デスクトップ不要)
# check-uia.ps1 から別プロセスで実行し、実際の UIA 型とモジュール状態を混在させない。
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$modulePath = Join-Path $root 'framework\scripts\modules\UiaRpa.psm1'
$m = Import-Module $modulePath -Force -PassThru
try {
    & $m { Import-UiaAssembly }
    $fixture = [pscustomobject]@{
        Failure = $null
        Windows = @(
            [pscustomobject]@{ Current = @{ Name = 'RPA[1] - Notepad' } }
            [pscustomobject]@{ Current = @{ Name = 'rpa1 - Notepad' } }
            [pscustomobject]@{ Current = @{ Name = '' } }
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

    $hits = @(Get-RpaWindowByTitle -Needle 'rpa[1]')
    if ($hits.Count -ne 1 -or $hits[0].Current.Name -cne 'RPA[1] - Notepad') {
        throw 'literal needle rpa[1] did not match only the expected title'
    }
    Write-Host 'literal needle OK: rpa[1] matches only the literal title'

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
    Write-Host 'enum-fail OK: enumeration failure propagates / no false closed'
}
finally {
    Remove-Module -ModuleInfo $m
}
