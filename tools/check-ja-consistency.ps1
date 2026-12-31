#Requires -Version 5.1
<#
.SYNOPSIS
  日本語ドキュメントの言語混入検査(中国簡体字/韓国語)。
.DESCRIPTION
  対象は日本語に使われない簡体字専用文字とハングルのみ(高精度)。共享漢字(的/失/会/来/内/後等)は誤検出しない。
  ハングルは NFC 正規化してから検査する(分解形 NFD も検出)。スクリプト自身は対象外。
  引数がなければ git の変更ファイル(.md/.ps1/.txt)をリポジトリルート基準で対象にする。
  違反・読み取り失敗・git 失敗時は非ゼロ終了。-SelfTest で内包検証を実行する。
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
$script:SimplifiedOnly = '风险实现现门开论测试验变们为发时问间这种类证说对过还车马龙电头请买乐从给'

function Get-ConsistencyHits {
    param([string]$Line)
    $normalized = $Line.Normalize([System.Text.NormalizationForm]::FormC)
    $hits = New-Object System.Collections.Generic.List[string]
    foreach ($ch in $normalized.ToCharArray()) {
        $code = [int]$ch
        if ($script:SimplifiedOnly.IndexOf($ch) -ge 0) { $hits.Add("簡体字:$ch") }
        # 音節(U+AC00–D7A3)に加え、単独/互換/拡張字母も対象(NFC正規化後も音節にならない)
        if (($code -ge 0xAC00 -and $code -le 0xD7A3) -or
            ($code -ge 0x1100 -and $code -le 0x11FF) -or
            ($code -ge 0x3130 -and $code -le 0x318F) -or
            ($code -ge 0xA960 -and $code -le 0xA97F) -or
            ($code -ge 0xD7B0 -and $code -le 0xD7FF)) { $hits.Add("ハングル:$ch") }
    }
    return $hits | Select-Object -Unique
}

if ($SelfTest) {
    $nfdHangul = '감사'.Normalize([System.Text.NormalizationForm]::FormD)
    $cases = @(
        @{ Text = '意図的で目的の失敗を検証する'; Expect = 0 }  # 共享漢字は誤検出しない
        @{ Text = 'リスクと損失の実装'; Expect = 0 }
        @{ Text = '这边の风险'; Expect = 1 }
        @{ Text = '说对过还'; Expect = 1 }
        @{ Text = '二个'; Expect = 0 }                       # 个は日本語古文書の箇の異体字(誤検出しない)
        @{ Text = '감사합니다'; Expect = 1 }                     # ハングル(NFC)
        @{ Text = $nfdHangul; Expect = 1 }                      # ハングル(NFD分解形)
        @{ Text = 'ㅋㅋㅋ'; Expect = 1 }                        # ハングル互換字母(U+314B)
        @{ Text = ([char]0x1100); Expect = 1 }   # ハングル単独字母(U+1100:合成されず単独で判定)
        @{ Text = ([char]0x1161); Expect = 1 }   # ハングル単独字母(U+1161)
        @{ Text = ([char]0xA960); Expect = 1 }   # ハングル拡張字母A(U+A960)
        @{ Text = ([char]0xD7B0); Expect = 1 }   # ハングル拡張字母B(U+D7B0)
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

# GetFullPath はプロセス基準で Set-Location とズレるため、PowerShell の現在位置基準の Resolve-Path を使う
$selfFull = (Resolve-Path -LiteralPath $PSCommandPath -ErrorAction Stop).Path

if ($Files.Count -eq 0) {
    $root = git rev-parse --show-toplevel 2>$null
    if ($LASTEXITCODE -ne 0) {
        Write-Host 'git リポジトリ外のため対象を取得できません' -ForegroundColor Red
        exit 1
    }
    $changed = @()
    # -z(NUL区切り)は PowerShell のコマンド置換で潰れるため、core.quotepath=false で引用回避し改行分割する
    $diffOut = @(git -C $root -c core.quotepath=false diff --name-only HEAD 2>$null)
    if ($LASTEXITCODE -ne 0) {
        Write-Host 'git diff に失敗しました' -ForegroundColor Red
        exit 1
    }
    $changed += $diffOut
    $lsOut = @(git -C $root -c core.quotepath=false ls-files --others --exclude-standard 2>$null)
    if ($LASTEXITCODE -ne 0) {
        Write-Host 'git ls-files に失敗しました' -ForegroundColor Red
        exit 1
    }
    $changed += $lsOut
    $Files = @($changed | Select-Object -Unique | ForEach-Object { Join-Path $root $_ } | Where-Object {
        $_ -match '\.(md|ps1|txt)$' -and (Test-Path -LiteralPath $_)
    })
}

# スクリプト自身は対象外(検出用リテラル自体が誤検出になるため)
$Files = @($Files | Where-Object { (Resolve-Path -LiteralPath $_ -ErrorAction SilentlyContinue).Path -ne $selfFull })

$violations = 0
foreach ($f in $Files) {
    try {
        $lines = @(Get-Content -LiteralPath $f -Encoding UTF8 -ErrorAction Stop)
    } catch {
        Write-Host "読み取り失敗: $f ($($_.Exception.Message))" -ForegroundColor Red
        exit 1
    }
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
