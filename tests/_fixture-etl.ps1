# ETL 入力フィクスチャの生成(欠落時のみ)。check-apps / check-workflow / CI から使う。
# 公開リポジトリはサンプルデータ非同梱の方針のため、テスト実行時に自己生成する。
# 4行 = 有効2(山田太郎/鈴木花子) + 不正2(佐藤一郎=Amount非数値、空Name)。BOM無しUTF-8(実データと同一形式)。
$ErrorActionPreference = 'Stop'
$fixtureDir = Join-Path $PSScriptRoot '..\data\in'
$fixtureCsv = Join-Path $fixtureDir 'customers.csv'
$fileIo = Join-Path $PSScriptRoot '..\framework\scripts\modules\FileIo.psm1'
$expectedData = @('山田太郎,1234.5', '鈴木花子,10', '佐藤一郎,abc', ',999')
$fixtureOk = $false
if (Test-Path -LiteralPath $fixtureCsv) {
    # 存在だけでなく内容も検証する(計測ツール等が残した別データを誤って使わない)。
    # 利用側(Get-FileRows)と同じ経路で読み、利用側が読めないエンコーディング/壊れた列名を有効と判定しない。
    Import-Module $fileIo -Force -ErrorAction Stop
    try {
        $rows = @(Get-FileRows $fixtureCsv)
        $fixtureOk = ($rows.Count -eq $expectedData.Count)
        if ($fixtureOk) {
            $names = @($rows[0].PSObject.Properties.Name)
            $fixtureOk = ($names.Count -eq 2) -and
                [string]::Equals($names[0], 'Name', [StringComparison]::Ordinal) -and
                [string]::Equals($names[1], 'Amount', [StringComparison]::Ordinal)
        }
        if ($fixtureOk) {
            for ($i = 0; $i -lt $expectedData.Count; $i++) {
                $line = ([string]$rows[$i].Name) + ',' + ([string]$rows[$i].Amount)
                if (-not [string]::Equals($line, $expectedData[$i], [StringComparison]::Ordinal)) { $fixtureOk = $false; break }
            }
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
    [IO.File]::WriteAllLines($fixtureCsv, (@('Name,Amount') + $expectedData))
}
