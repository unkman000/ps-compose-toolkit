# ETL 入力フィクスチャの生成(欠落時のみ)。check-apps / check-workflow / CI から使う。
# 公開リポジトリはサンプルデータ非同梱の方針のため、テスト実行時に自己生成する。
# 4行 = 有効2(山田太郎/鈴木花子) + 不正2(佐藤一郎=Amount非数値、空Name)。BOM無しUTF-8(実データと同一形式)。
$ErrorActionPreference = 'Stop'
$fixtureDir = Join-Path $PSScriptRoot '..\data\in'
$fixtureCsv = Join-Path $fixtureDir 'customers.csv'
$expected = @('Name,Amount', '山田太郎,1234.5', '鈴木花子,10', '佐藤一郎,abc', ',999')
$fixtureOk = $false
if (Test-Path -LiteralPath $fixtureCsv) {
    # 存在だけでなく内容も検証する(計測ツール等が残した別データを誤って使わない)
    try {
        $cur = [IO.File]::ReadAllLines($fixtureCsv)
        $fixtureOk = ($cur.Count -eq $expected.Count)
        if ($fixtureOk) {
            for ($i = 0; $i -lt $cur.Count; $i++) { if ($cur[$i] -cne $expected[$i]) { $fixtureOk = $false; break } }
        }
    } catch { $fixtureOk = $false }
}
if (-not $fixtureOk) {
    New-Item -ItemType Directory -Path $fixtureDir -Force | Out-Null
    if (Test-Path -LiteralPath $fixtureCsv) {
        # 期待と一致しない既存ファイルは消さず、バックアップに退避してからフィクスチャを作る(利用者のデータを守る)
        $stamp = Get-Date -Format 'yyyyMMddHHmmss'
        $bak = '{0}.bak.{1}' -f $fixtureCsv, $stamp
        $n = 1
        while (Test-Path -LiteralPath $bak) { $n++; $bak = '{0}.bak.{1}.{2}' -f $fixtureCsv, $stamp, $n }
        # 退避先が衝突しても既存の退避を上書き/削除しない
        Move-Item -LiteralPath $fixtureCsv -Destination $bak -Force
        Write-Warning ("既存 customers.csv を " + $bak + " に退避してフィクスチャを生成しました")
    }
    [IO.File]::WriteAllLines($fixtureCsv, $expected)
}
