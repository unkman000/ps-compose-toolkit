#Requires -Version 5.1
<#
.SYNOPSIS
  日本語ドキュメントの言語混入検査(中国簡体字/韓国語)。
.DESCRIPTION
  対象は日本語に使われない簡体字専用文字とハングルのみ(高精度)。共享漢字(的/失/会/来/内/後等)は誤検出しない。
  引数がなければ git の変更ファイル(.md/.ps1/.txt)を対象にする。違反があれば非ゼロ終了。
  -SelfTest で内包検証を実行する。
.EXAMPLE
  powershell.exe -File tools/check-ja-consistency.ps1 docs/foo.md
  powershell.exe -File tools/check-ja-consistency.ps1 -SelfTest
#>
[CmdletBinding()]
param(
    [string[]]$Files = @(),
    [switch]$SelfTest
)

# 日本語に使われない簡体字専用文字(共享漢字は除外: 的/失/会/来/内/後/種/類/実/現等)
$script:SimplifiedOnly = '风险实现现门开论测试验变们为发时问间这种类证'

function Get-ConsistencyHits {
    param([string]$Line)
    $hits = New-Object System.Collections.Generic.List[string]
    foreach ($ch in $Line.ToCharArray()) {
        $code = [int]$ch
        if ($script:SimplifiedOnly.IndexOf($ch) -ge 0) { $hits.Add("簡体字:$ch") }
        if ($code -ge 0xAC00 -and $code -le 0xD7A3) { $hits.Add("ハングル:$ch") }
    }
    return $hits | Select-Object -Unique
}

if ($SelfTest) {
    $cases = @(
        @{ Text = '意図的で目的の失敗を検証する'; Expect = 0 }  # 共享漢字は誤検出しない
        @{ Text = 'リスクと損失の実装'; Expect = 0 }
        @{ Text = '这边の风险'; Expect = 1 }
        @{ Text = '감사합니다'; Expect = 1 }                     # ハングル
        @{ Text = ''; Expect = 0 }
    )
    $fail = 0
    foreach ($c in $cases) {
        $h = @(Get-ConsistencyHits $c.Text)
        $ok = ($h.Count -eq 0) -eq ($c.Expect -eq 0)
        if (-not $ok) { $fail++; Write-Host "FAIL: '$($c.Text)' -> $($h -join ',') (expected hit=$($c.Expect))" }
    }
    if ($fail -eq 0) { Write-Host 'SelfTest: PASS'; exit 0 } else { Write-Host "SelfTest: $fail FAIL"; exit 1 }
}

if ($Files.Count -eq 0) {
    $changed = @()
    $changed += @(git diff --name-only HEAD -- 2>$null)
    $changed += @(git ls-files --others --exclude-standard 2>$null)
    $Files = @($changed | Select-Object -Unique | Where-Object {
        $_ -match '\.(md|ps1|txt)$' -and (Test-Path $_)
    })
}

$violations = 0
foreach ($f in $Files) {
    $lines = @(Get-Content -LiteralPath $f -Encoding UTF8)
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $h = @(Get-ConsistencyHits $lines[$i])
        if ($h.Count -gt 0) {
            $violations++
            Write-Host "${f}:$($i + 1): $($h -join ',')"
        }
    }
}

if ($violations -gt 0) {
    Write-Host "言語混入: $violations 件" -ForegroundColor Red
    exit 1
}
Write-Host '言語混入: なし'
exit 0
