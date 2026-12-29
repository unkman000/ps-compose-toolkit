# ETL 入力フィクスチャの生成(欠落時のみ)。check-apps / check-workflow / CI から使う。
# 公開リポジトリはサンプルデータ非同梱の方針のため、テスト実行時に自己生成する。
# 4行 = 有効2(山田太郎/鈴木花子) + 不正2(佐藤一郎=Amount非数値、空Name)。BOM無しUTF-8(実データと同一形式)。
$ErrorActionPreference = 'Stop'
$fixtureDir = Join-Path $PSScriptRoot '..\data\in'
$fixtureCsv = Join-Path $fixtureDir 'customers.csv'
if (!(Test-Path -LiteralPath $fixtureCsv)) {
    New-Item -ItemType Directory -Path $fixtureDir -Force | Out-Null
    [IO.File]::WriteAllLines($fixtureCsv, @('Name,Amount', '山田太郎,1234.5', '鈴木花子,10', '佐藤一郎,abc', ',999'))
}
