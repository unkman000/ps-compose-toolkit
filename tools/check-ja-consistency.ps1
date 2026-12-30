# check-ja-consistency.ps1 - 日本語ドキュメントの言語混入チェック(中国簡体字/韓国語、高精度のみ)
# 検出方針: 「日本語(JIS)に使われない文字」だけを検出して誤検出を避ける。
#   - ハングル(U+1100-11FF/U+3130-318F/U+A960-A97F/U+AC00-D7A3/U+D7B0-D7FF) → 韓国語混入
#   - CJK統合漢字のうち cp932(Shift-JIS: JIS X 0208 + 拡張) で符号化できないもの → 簡体字専用文字
#     (日本語と中国語で共有する漢字 会/図/学/的/意図的 等 は cp932 で符号化できるため検出しない)
#   - 記号・仮名・CJK部首等は対象外(高精度優先)
# 使い方:
#   tools/check-ja-consistency.ps1                 # git 変更ファイル(.md/.ps1/.txt)を走査
#   tools/check-ja-consistency.ps1 a.md b\c.txt    # 指定ファイルのみ走査(拡張子不問)
#   tools/check-ja-consistency.ps1 -SelfTest       # 内包検証(検出力+非誤検出)
# 終了コード: 違反なし=0 / 違反あり・SelfTest 失敗=1
param(
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Paths,
    [switch]$SelfTest
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent

# cp932 の取得。pwsh(.NET Core) では CodePages プロバイダの登録が必要
function Get-Cp932 {
    param([switch]$Strict)
    $enc = $null
    try { $enc = [Text.Encoding]::GetEncoding(932) } catch { }
    if (-not $enc) {
        try {
            [Text.Encoding]::RegisterProvider([System.Text.CodePagesEncodingProvider]::Instance)
            $enc = [Text.Encoding]::GetEncoding(932)
        } catch { return $null }
    }
    if ($Strict -and $enc) {
        try { return [Text.Encoding]::GetEncoding(932, (New-Object Text.EncoderExceptionFallback), (New-Object Text.DecoderReplacementFallback)) }
        catch { return $null }
    }
    return $enc
}
$script:Cp932 = Get-Cp932
$script:Cp932Strict = Get-Cp932 -Strict

$script:Extensions = @('.md', '.ps1', '.txt')
# ハングル(音節+字母+互換) / 漢字対象範囲(CJK統合漢字 本体+拡張A〜C)
$script:HangulRanges = @(@(0x1100, 0x11FF), @(0x3130, 0x318F), @(0xA960, 0xA97F), @(0xAC00, 0xD7A3), @(0xD7B0, 0xD7FF))
$script:CjkRanges = @(@(0x3400, 0x4DBF), @(0x4E00, 0x9FFF), @(0x20000, 0x2A6DF), @(0x2A700, 0x2EBEF))
# 非JISだが日本語として正当な例外的漢字(氏名・旧字体等)の誤検出防止ホワイトリスト
$script:Whitelist = @(0x20BB7, 0x20B9F, 0x5861, 0x525D, 0x9830, 0x7626)   # 𠮷 𠮟 塡 剝 頰 瘦

function Test-InRanges {
    param([int]$Cp, [object[]]$Ranges)
    foreach ($r in $Ranges) { if ($Cp -ge $r[0] -and $Cp -le $r[1]) { return $true } }
    return $false
}

function Get-JaViolations {
    # テキスト中の言語混入文字を {Line,Col,CodePoint,Char,Kind} の配列で返す
    param([string]$Text)
    $found = @()
    if (-not $Text) { return ,$found }
    $lines = $Text -split '\r?\n'
    for ($li = 0; $li -lt $lines.Count; $li++) {
        $line = $lines[$li]
        $i = 0
        while ($i -lt $line.Length) {
            $c = $line[$i]
            $cp = [int]$c
            $adv = 1
            if ([char]::IsHighSurrogate($c) -and ($i + 1) -lt $line.Length -and [char]::IsLowSurrogate($line[$i + 1])) {
                $cp = [char]::ConvertToUtf32($c, $line[$i + 1]); $adv = 2
            }
            $i += $adv
            if ($script:Whitelist -contains $cp) { continue }
            $kind = $null
            if (Test-InRanges $cp $script:HangulRanges) { $kind = 'ハングル' }
            elseif ((Test-InRanges $cp $script:CjkRanges) -and $script:Cp932Strict) {
                try { [void]$script:Cp932Strict.GetBytes([char]::ConvertFromUtf32($cp)) } catch { $kind = '簡体字専用文字' }
            }
            if ($kind) {
                $found += [pscustomobject]@{
                    Line = $li + 1; Col = ($i - $adv + 1); CodePoint = $cp; Char = [char]::ConvertFromUtf32($cp); Kind = $kind
                }
            }
        }
    }
    return ,$found
}

function Read-FileText {
    # BOM あり → UTF-8/UTF-16。BOM 無しは UTF-8 厳密デコード→失敗時 cp932(置換)とみなす
    param([string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        return (New-Object Text.UTF8Encoding($false)).GetString($bytes, 3, $bytes.Length - 3)
    }
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        return [Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2)
    }
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        return [Text.Encoding]::BigEndianUnicode.GetString($bytes, 2, $bytes.Length - 2)
    }
    try { return (New-Object Text.UTF8Encoding($false, $true)).GetString($bytes) }
    catch {
        if ($script:Cp932) { return $script:Cp932.GetString($bytes) }
        throw
    }
}

function Get-GitChangedFiles {
    param([string]$Root)
    $files = @()
    $raw = & git -C $Root status --porcelain=v1 -z --untracked-files=all
    if ($LASTEXITCODE -ne 0) { throw "git status に失敗したため走査対象を取得できません(exit $LASTEXITCODE)。ファイルを引数で指定してください" }
    $entries = @(($raw -split "`0") | Where-Object { $_ -ne '' })
    for ($i = 0; $i -lt $entries.Count; $i++) {
        if ($entries[$i].Length -lt 4) { continue }
        $status = $entries[$i].Substring(0, 2)
        $path = $entries[$i].Substring(3)
        if ($status -match '^[RC]') { $i++ }   # -z 形式ではリネーム元パスが次要素に来る
        if ($status -match 'D') { continue }   # 削除済みは走査対象外
        if ([IO.Path]::GetExtension($path) -notin $script:Extensions) { continue }
        $full = Join-Path $Root $path
        if (Test-Path -LiteralPath $full -PathType Leaf) { $files += $full }
    }
    return ,$files
}

function Invoke-ScanFile {
    param([string]$Path)
    $violations = Get-JaViolations (Read-FileText $Path)
    foreach ($v in $violations) {
        Write-Host ("{0}:{1}:{2}: {3} '{4}' (U+{5:X4})" -f $Path, $v.Line, $v.Col, $v.Kind, $v.Char, $v.CodePoint)
    }
    return $violations.Count
}

function Assert-Case {
    param([string]$Name, [bool]$Ok)
    if ($Ok) { Write-Host ("PASS  " + $Name) }
    else { Write-Host ("FAIL  " + $Name) -ForegroundColor Red; $script:SelfFailures++ }
}

function ConvertFrom-CodePoints {
    # コードポイント配列から文字列を構築(SelfTest フィクスチャ用。混入文字をリテラルで書くと本ツールの自己走査で違反検出されるため)
    param([int[]]$CodePoints)
    return -join ($CodePoints | ForEach-Object { [char]::ConvertFromUtf32($_) })
}

if ($SelfTest) {
    $script:SelfFailures = 0
    # (1) 機構前提: 共有漢字は cp932 で符号化でき、簡体字専用文字はできない
    $ok = ($null -ne $script:Cp932Strict)
    try { [void]$script:Cp932Strict.GetBytes('意図的'); $ok = $ok -and $true } catch { $ok = $false }
    try { [void]$script:Cp932Strict.GetBytes((ConvertFrom-CodePoints @(0x4EEC))); $ok = $false } catch { }
    Assert-Case '前提: cp932 で共有漢字=符号化可/簡体字専用=不可' $ok
    # (2) 検出力: 簡体字文
    $v = Get-JaViolations (ConvertFrom-CodePoints @(0x4ED6, 0x4EEC, 0x8BF4, 0x8FD9, 0x4E2A, 0x8F6F, 0x4EF6, 0x5F88, 0x597D, 0x7528, 0x3002))
    Assert-Case ('検出: 簡体字文(検出 {0} 件, U+4EEC を含む)' -f $v.Count) ($v.Count -ge 2 -and ($v | Where-Object { $_.CodePoint -eq 0x4EEC }))
    # (3) 検出力: ハングル文
    $v = Get-JaViolations (ConvertFrom-CodePoints @(0xD55C, 0xAD6D, 0xC5B4, 0x20, 0xD14D, 0xC2A4, 0xD2B8, 0xC785, 0xB2C8, 0xB2E4))
    Assert-Case ('検出: ハングル文(検出 {0} 件)' -f $v.Count) ($v.Count -ge 2)
    # (4) 非誤検出: クリーンな日本語(共有漢字)
    $v = Get-JaViolations '意図的な共有漢字の確認: 会社・図書館・学校・的確・転機々々。カタカナと漢字、日本語の文章。「引用符」やＯＫ(全角)も混在。'
    Assert-Case ('非誤検出: クリーンな日本語(検出 {0} 件)' -f $v.Count) ($v.Count -eq 0)
    # (5) 非誤検出: ホワイトリスト(サロゲートペア)
    $v = Get-JaViolations ((ConvertFrom-CodePoints @(0x20BB7, 0x20B9F, 0x5861, 0x525D, 0x9830, 0x7626)) + '野家は日本語の氏名等で使う例外的漢字')
    Assert-Case '非誤検出: ホワイトリスト(𠮷/𠮟/塡/剝/頰/瘦)' ($v.Count -eq 0)
    # (6) E2E: UTF-8(BOM) ファイル読込+行番号
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('ja-check-' + [Guid]::NewGuid().ToString('N') + '.md')
    [IO.File]::WriteAllText($tmp, ("一行目は日本語`r`n二行目に{0}が混入`r`n" -f (ConvertFrom-CodePoints @(0x4EEC))), (New-Object Text.UTF8Encoding($true)))
    $v = Get-JaViolations (Read-FileText $tmp)
    Assert-Case ('E2E: UTF-8 読込+行番号(検出 {0} 件)' -f $v.Count) ($v.Count -eq 1 -and $v[0].Line -eq 2)
    Remove-Item -LiteralPath $tmp -Force
    # (7) E2E: cp932(Shift-JIS) ファイル読込
    if ($script:Cp932) {
        $tmp2 = Join-Path ([IO.Path]::GetTempPath()) ('ja-check-' + [Guid]::NewGuid().ToString('N') + '.txt')
        [IO.File]::WriteAllText($tmp2, ' Shift-JIS でも日本語は誤検出しない', $script:Cp932)
        $v = Get-JaViolations (Read-FileText $tmp2)
        Assert-Case ('E2E: cp932 読込(検出 {0} 件)' -f $v.Count) ($v.Count -eq 0)
        Remove-Item -LiteralPath $tmp2 -Force
    } else {
        Assert-Case 'E2E: cp932 読込(環境に cp932 が無いためスキップ)' $true
    }
    if ($script:SelfFailures -eq 0) {
        Write-Host 'SELF-TEST: ALL PASS (7 cases)' -ForegroundColor Green
        exit 0
    }
    Write-Host ("SELF-TEST: FAILED ({0} cases)" -f $script:SelfFailures) -ForegroundColor Red
    exit 1
}

if (-not $script:Cp932Strict) {
    Write-Host 'WARN: cp932 を取得できないため漢字検出は無効(ハングルのみ検出)' -ForegroundColor Yellow
}
$targets = @()
if ($Paths) {
    foreach ($p in $Paths) { $targets += (Resolve-Path -LiteralPath $p).Path }
} else {
    $targets = Get-GitChangedFiles $root
}
$total = 0
foreach ($t in $targets) { $total += Invoke-ScanFile $t }
if ($total -gt 0) {
    Write-Host ("JA-CONSISTENCY: FAILED ({0} 件の言語混入)" -f $total) -ForegroundColor Red
    exit 1
}
if ($targets.Count) { Write-Host ("JA-CONSISTENCY: ALL CLEAN ({0} ファイル)" -f $targets.Count) -ForegroundColor Green }
else { Write-Host 'JA-CONSISTENCY: ALL CLEAN (対象ファイル 0 件)' -ForegroundColor Green }
exit 0
