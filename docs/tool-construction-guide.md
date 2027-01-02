# ツール構築ガイド(sample App の構築・実行)

このガイドは、既存の Platform 部品群(framework/)と sample Application(`apps/sample/`)を使ってツールを構築・実行するまでの手順です。**fresh clone したリポジトリから、この手順書に書かれた前提と手順だけで完結する**ことを目標にしています。

手順に書かれていない操作が必要になった・書かれた手順では同じ結果にならない場合は、その箇所を本リポジトリの Issue として記録してください(手順書の改善につなげます)。

## 1. 前提環境

| 項目 | 要件 | 確認コマンド |
|---|---|---|
| OS | Windows 10 / 11 | — |
| PowerShell | 5.1(Windows 標準。`dev.cmd` は `powershell.exe -STA` を使用) | `powershell.exe -NoProfile -Command "$PSVersionTable.PSVersion.ToString()"` |
| Access Database Engine | **ACE OleDb プロバイダ 16.0(必須)**。accdb への OleDb 接続は既定で 16.0 を使用する(`AccessDb.psm1` の `New-AccessConnection`。12.0 のみの環境では接続に失敗するため、16.0 Redistributable の導入が必要) | レジストリ `HKLM:\SOFTWARE\Classes\Microsoft.ACE.OLEDB.16.0` の有無。`ClickToRun` 配下のキーは環境により存在しない場合があり、無くてもプロバイダが稼働する実測あり(R1 検証 2026-12-25) |
| .NET | WPF(Windows 標準に含まれる。追加インストール不要) | — |

ACE が未導入の場合は Microsoft の「Microsoft Access Database Engine 2016 Redistributable」(OS のビット数に合わせて)を導入してください。

## 2. リポジトリの取得

```bat
git clone https://github.com/unkman000/ps-compose-toolkit.git
cd ps-compose-toolkit
```

## 3. 起動(sample App の実行)

```bat
dev.cmd
```

- `dev.cmd` は `framework/scripts/main.ps1` を STA モードで起動します(引数は dev.cmd 内に定義済み)
- **accdb は手動作成不要**: 起動時に `Initialize-Store` が `data\data.accdb` を自動生成し、`apps/*/app.json` のテーブル定義をマージしてスキーマ同期します
- `apps/<名前>/` を置くだけでメニューに載ります(AppLoader が動的読込)

**期待される結果**: メイン画面「業務メニュー (WPF)」が開き、ジョブ一覧に「顧客CSV取込」が表示される。テーブル一覧(開くボタンの対象選択)に「顧客」「都道府県」が現れる。(「サンプル業務」は `apps/sample/app.json` の title であり、画面には直接表示されない)

**失敗時に確認する箇所**:

- `main_ps.log`(リポジトリルート)の最終行 — 起動時の例外
- 「プロバイダが見つからない」系エラー → ACE 未導入(上表を参照)
- 画面が出ない → `ExecutionPolicy` によるブロック(`-ExecutionPolicy Bypass` は dev.cmd 内で指定済み。自前で起動する場合も指定すること)

## 4. ジョブの実行(取込→加工→出力)

sample の workflow `import-customers` は Import→Transfer→Export の 3 ステップです。

1. 入力 CSV を `data\in\customers.csv` として作成します。**公開リポジトリにはサンプル CSV も `data\in` フォルダも含まれていません**(`data\README.txt` も参照)。まず `data\in` フォルダを作成し(エクスプローラーまたは `mkdir data\in`)、UTF-8・改行 CRLF で次の 5 行(ヘッダ + 4 行 = 正常 2 行 + 不正 2 行[名前空欄・数値不正])をそのまま保存します:

   ```csv
   Name,Amount
   山田太郎,1234.5
   鈴木花子,10
   ,999
   佐藤一郎,あああ
   ```

2. メイン画面でジョブ「顧客CSV取込」を選択し、実行
3. **期待される結果**: `data\out\customers_result.csv` が出力される。ログ画面(T_Log)に Import/Transfer/Export 各ステップの記録が残り、ワークフロー結果は **`imported ok=2 skip=2`**(正常 2 行取込、不正 2 行スキップ)になります。この期待値は `tests/check-workflow.ps1` が検証しています

**失敗時に確認する箇所**:

- `logs\` または T_Log 画面 — Action ごとのログ(Write-AppLog)
- CSV のヘッダ名が `app.json` の fields 定義と一致しているか

## 5. テスト(Platform のセルフチェック)

```bat
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\check-access.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\check-apps.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\check-contracts.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\check-fileio.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\check-gui.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\check-gui-data.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\check-logger.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\check-parse.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\check-sqlite.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\check-workflow.ps1
```

UI 非依存の 8 種(check-contracts 含む)は CLI で一括実行できます。CI の headless ステップと同じ 8 種を実行します(判定は終了コード+成功メッセージ、1 件の失敗後も残りは実行続行)。CI はこれに加えて `System.Data.SQLite.Core` 復元後に `check-sqlite-nuget.ps1` を別ステップで実行し、失敗時は CI を落とします(ローカルの run-headless には NuGet 検証は含まれません):

```bat
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\run-headless.ps1
```

> **注意(データ書き込み)**: 一括検証は実 `data\data.accdb` と `data\out\customers_result.csv` を書き換えます。また既存の `data\in\customers.csv` がテスト用フィクスチャと異なる場合、`customers.csv.bak.<時刻>` へ退避されたうえでフィクスチャが配置され(検証後も**復元されません**)、次に顧客取込を実行すると元の CSV ではなくフィクスチャが使われます。元の CSV を使うには、まず現在配置されているフィクスチャの `customers.csv` を削除(または任意の名前に変更)してから、退避された `.bak` ファイルを `customers.csv` に名前を戻してください。

- **`check-gui.ps1` / `check-gui-data.ps1` は稼働中のアプリウィンドウを UIA で操作します**。事前に `dev.cmd` でアプリを起動したままにしてから実行してください(他の 8 種は単独実行可。`check-gui.ps1` はジョブの「実行」をクリックするため、実行中のジョブに注意)。**`check-gui-data.ps1` を実行する前に、メイン画面のテーブル一覧で「顧客」を選択しておいてください**(「都道府県」が選択されたままでは失敗します。テスト自身はテーブルを選択しません)
- `tests/check-*.ps1` は上記 10 種すべてが Platform のセルフチェックです(それぞれ Access 接続/apps 読込/契約整合(spec↔code)/ファイル IO/GUI 起動/GUI データ/ログ/パース/SQLite/ワークフローを検証)
- テストは失敗時に throw し、最後に PASS を表示します(throw-assert 方式)。check-access / check-workflow 等の書き込み先は temp accdb・temp CSV ですが、**check-workflow の入力 CSV(`data\in\customers.csv`)はフィクスチャ自己修復によりテスト用フィクスチャへ置き換わります**(次の注意を参照)。また **check-apps は実 `data\data.accdb` と `data\out\customers_result.csv` を書き換えます**
- 失敗した場合: エラーメッセージの最終行が原因(多くは ACE プロバイダまたはパス)

> **注意(パラメータ形式)**: 名前付きプレースホルダー(`:name`/`@name`/`$name`)を使う場合、NuGet 経路では辞書形式(`-Parameters @{ name = 値 }`)が必須です(位置引数 `@(値)` は System.Data.SQLite が受理せず例外になります)。winsqlite3 経路は位置引数も受理します。

## 5b. テスト設計指針(Application の詳細)

Application の Action を追加・変更するときのテスト設計。Platform の 10 種(5 章)は Platform 自身のセルフチェックで、Application 固有の検証はここを踏襲する。

- **単位**: 部品 1 個 = 1 チェック(`tests/check-<name>.ps1`)。Action 固有の処理は Action ごとに 1 チェック。1 チェックに複数の責務を詰めない
- **ヘッドレス / UI の分離**: UI を必要としない検証は CLI で完結させ(`run-headless.ps1` の 8 種)、UI を必要とする検証は `check-gui*` 系に分離する。UI を必要とするチェックは実行手順(起動・対象選択)を先に書く。デスクトップセッションは要するがアプリ画面・対象選択を要さない検証(例: `check-uia.ps1`)は `check-gui*` ではなく gui-spike ジョブに直接登録する
- **契約の束縛**: spec と code がずれないよう、仕様↔コードの束縛チェック(`check-contracts.ps1`)を同じ PR に含める。仕様変更とコード変更は同じチェックで検証する
- **境界・異常系・失敗時の副作用**: 正常系だけでなく、境界値・不正入力・失敗時の副作用(書き込み先の退避/復元、残存ファイル)の**各観点**を確認する(該当しない観点はその旨を明記)。書き込み先は temp を優先し、実データは退避と復元の扱い(5 章の注意)をテスト内に明記する
- **安全設計**: 一時ファイルと一意マーカーで対象を特定し、プロセスの強制終了は行わない(未保存編集を守る)。外部アプリを操作する場合は `apps/rpa-demo` と同じ安全設計(マーカー分離・期限付きクローズ確認)に従う
- **CI 登録**: 新しいチェックは 2 か所に登録する。UI 非依存なら `tests/run-headless.ps1` の `$checks` と `.github/workflows/tests.yml` の headless ジョブ一覧の両方に、UI が必要なら `tests.yml` の gui-spike ジョブに実行ステップを追加する(`check-uia.ps1` も gui-spike で実行)。UI 非依存のチェックは `tests/run-headless.ps1` に追加する際、終了コード 0 に加えて出力に「ALL PASS」「ALL CLEAN」「ALL OK」のいずれかを含む成功メッセージを出す
- **検証の記録**: 実行した revision・結果・失敗理由を `results/` に残し、未実行の検証は未検証として区別する

## 6. パッケージングと配布

```bat
pack.cmd
```

- **期待される結果**: `dist\MyApp_<バージョン>.zip` が生成される(v0.1.0/v0.1.1/v0.2.0 の GitHub Release で実績あり、ZIP 添付)
- **配布物の展開(`-DryRun`)と展開先からの起動は Phase R2 で検証済み**です(結果: `results/r2-distribution-verification.json` および `results/r2-distribution-verification-postfix.json`)。apply.ps1 による孤児ファイル隔離は v0.1.0 のリリース検証で確認済み(`results/v0.1.0-release-verification.json`)。CI は別 Windows ランナーで毎 PR pack+fresh 展開+`apply.ps1 -DryRun`(Orphans 0/Missing 0)を実行しますが(`.github/workflows/tests.yml`)、**配布 ZIP からの起動は CI では未確認**です

## 7. UiA ヘルパー(UiaRpa モジュール / 外部アプリ自動操作 / RPA)

UI Automation(UIA)で外部アプリ(メモ帳等)を自動操作するためのヘルパーです。Platform 共通モジュール `framework/scripts/modules/UiaRpa.psm1` が提供します。`apps/rpa-demo` の spike(PR #53)から抽出したモジュールで、**実装済み(PR #68)** です。オーナー承認の最小スコープは、ウィンドウ探索・編集領域の特定・期限付きクローズ確認の 3 関数と安全設計のみで、値の読み書きやワークフロー実行は呼び出し側の責務です。`main.ps1` が自動読込するため、Action 側での Add-Type / Import-Module は不要です。

### エクスポートされる関数

| 関数 | 役割 |
|---|---|
| `Get-RpaWindowByTitle -Needle <部分文字列>` | タイトル部分一致でウィンドウを列挙探索(配列を返すため呼び出し側は `@()` で包む)。`Needle` はリテラルな部分文字列(IndexOf、`[]` `*` `?` をワイルドカードとして解釈しない)。列挙中に閉じたウィンドウ(ElementNotAvailable)はスキップし、列挙や名前の読取の失敗は例外として伝播 |
| `Get-RpaTextTarget -Window $win` | ControlType(Document/Edit)で編集領域を特定(ロケール非依存・Name 非依存)。見つからなければ `$null` |
| `Wait-RpaWindowClosed -Needle <部分文字列> [-TimeoutSec 5]` | 期限付きのクローズ確認。期限内に閉じた場合のみ `$true`。列挙に失敗した場合は「閉じた」と判定せず、期限まで再試行して `$false` |

### 読込と使い方

- アプリの Action(`main.ps1` 経由): モジュールは自動で読込まれる。`Import-Module` / `Add-Type` は不要。
- 単体スクリプトやコンソールから: `Import-Module <path>\framework\scripts\modules\UiaRpa.psm1` で読込んでから関数を呼ぶ。UIA アセンブリの Add-Type は関数呼び出し時に遅延実行される(モジュール読込では発生しない)。

```powershell
Import-Module .\framework\scripts\modules\UiaRpa.psm1   # main.ps1 経由なら不要

$marker = 'rpa-demo-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
# 対象アプリを起動し、タイトルに $marker を含める(他ウィンドウと区別する)
$win = @(Get-RpaWindowByTitle -Needle $marker)[0]   # 0 件なら Index 例外。事前に Count を確認
$edit = Get-RpaTextTarget -Window $win
if (-not $edit) { throw 'text target not found' }
$vp = $edit.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
$original = $vp.Current.Value
try {
    $vp.SetValue('hello from UiaRpa')    # 書き込み
    $vp.Current.Value                   # 読み返し
}
finally {
    $vp.SetValue($original)             # Close の前に元の内容に戻す
}
$win.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern).Close()
if (-not (Wait-RpaWindowClosed -Needle $marker -TimeoutSec 5)) { throw 'window did not close cleanly' }
```

- **状態/スコープ**: 実装済み(PR #68)。オーナー承認の最小スコープは上記 3 関数と安全設計のみ(値の読み書きは ValuePattern を呼び出し側で使う。プロセス強制終了やワークフロー実行は含まない)。
- **安全設計**(spike 踏襲・実測記録: `results/uia-rpa-spike.json`): プロセスの強制終了(`Stop-Process`)は行わない(利用者の未保存編集を守る)。クローズは `WindowPattern.Close()` のみ。
- **マーカー分離**: ウィンドウタイトルに一意マーカー(例: GUID)を付け、同種の他のウィンドウに触れないようにする。
- **ロケール非依存**: 編集領域は Name ではなく ControlType(新メモ帳=Document、クラシック=Edit)+ ValuePattern で特定する。
- **UIA アセンブリは遅延読込**: `UIAutomationClient`/`UIAutomationTypes` はヘルパー内の関数呼び出しで Add-Type するため、モジュール読込や非 RPA の App 起動に影響しない。
- **照合と失敗時**: `Needle` はリテラルな部分文字列として照合する(`-like` のワイルドカード解釈なし。例: タイトルに `rpa[1]` があっても `rpa[1]` で一致)。`Get-RpaWindowByTitle` は列挙やウィンドウ名の読取に失敗したら例外を伝播し、`Wait-RpaWindowClosed` は「閉じた」と判定しない(期限まで再試行し、確認できなければ `$false`)。名前読取の `ElementNotAvailableException`(消えたウィンドウ)はスキップする。
- **画面(デスクトップセッション)が必要**。画面ロック中でも UIA 読取は可(実測済み)。
- **Win11 のメモ帳は MSIX アプリ**: 起動元プロセスとウィンドウ保持プロセスが異なるため pid ベース探索は使えない。タイトル/クラスでの UIA 探索が定石。

具体例は `apps/rpa-demo` にある(メモ帳を起動 → ValuePattern で書き込み → 読み返し一致 → 元に戻してクリーンに閉じる)。モジュール単位の検証は `tests/check-uia.ps1` と `tests/check-uia-enum-fail.ps1` で行います。実際の UIA 列挙を含む `check-uia.ps1` はデスクトップセッションが必要なため、CI の gui-spike ジョブで実行します(代替ルートによる検証も子プロセスで実行)。

## 8. SQLite データバックエンド(SqliteDb モジュール)

ACE OLEDB(.accdb)以外のデータ層選択肢として SQLite を使えるようにするモジュールです。Platform 共通モジュール `framework/scripts/modules/SqliteDb.psm1` が AccessDb と同じ契約(add-only)で提供します。

### プロバイダ 2 パターン

- **winsqlite3(既定・ゼロ依存)**: `C:\Windows\System32\winsqlite3.dll`(Win10 1803+ / Win11 標準同梱)へ P/Invoke します。追加 DLL 不要ですが、Windows 内部用途の非公開 API であるため OS アップデートでの変更リスクがあり、Win10 1803 未満では使えません
- **NuGet パターン(System.Data.SQLite.Core)**: ADO.NET 経由で、`System.Data.SQLite.dll` + `SQLite.Interop.dll`(ビット数一致)の配置が必要です。取得は `nuget install System.Data.SQLite.Core -Version 1.0.119 -OutputDirectory packages`(リポジトリ直下の `packages/` は gitignore 済み)。CI の headless ジョブで自動復元されます。**配置の仕組み**: モジュールは `packages/` 以下を再帰探索して net4 系の `System.Data.SQLite.dll` を見つけ、packages 全体から実行ビット数と一致する `SQLite.Interop.dll`(build/<tfm>/<arch>/ 配下)を探し、その DLL ディレクトリの `<arch>/` サブディレクトリへ自動コピーします(手作業の配置は不要)。配布物では nuget の復元レイアウト(`packages/System.Data.SQLite.Core/...` **と依存先の `packages/Stub.System.Data.SQLite.Core.NetFramework/...` の両方**を同梱 — 管理 DLL と Interop DLL は Stub 側が提供します)をそのまま同梱するか、モジュール読込後に `Set-SqliteNuGetDir -Path <dir>`(`System.Data.SQLite.dll` と `SQLite.Interop.dll` を置いたディレクトリ)を指定してください。呼び出し側からの `$script:SqliteNuGetDir` 代入ではモジュール変数が更新されないため、公開関数 `Set-SqliteNuGetDir` を使うこと。`Set-SqliteNuGetDir` は `<dir>\<arch>\SQLite.Interop.dll`(System.Data.SQLite のネイティブ事前読み込み経路)に Interop が無い場合、`<dir>` 内から対応ビット数のものを自動コピーします。**注意**: 自動コピーは配置ディレクトリへの書き込みが必要ため、読み取り専用の配布先では動作しません。書き込み可能なディレクトリを使うか、`<dir>\<arch>\SQLite.Interop.dll` を事前配置したディレクトリを `Set-SqliteNuGetDir` で指定してください(事前配置済みならコピーは発生しません)。**配布物への packages/ 同梱について**: 現行の `pack.cmd`/MyApp.csproj は `packages/` を ZIP に含めません(自動同梱は後続課題)。NuGet パターンを選ぶ配布先では、復元レイアウト(System.Data.SQLite.Core と Stub の両方)を手動で配布物の `packages/` へコピーするか、`System.Data.SQLite.dll` + `SQLite.Interop.dll` を置いたディレクトリを `Set-SqliteNuGetDir` で指定してください。`nuget install` には NuGet CLI が必要です(CI ランナーにはプレインストール済み)。CLI のない環境では DLL を手動で取得して配置してください

### エクスポートされる関数(AccessDb 相当)

`New-SqliteConnection`(-Provider winsqlite3|nuget)/ `Invoke-SqliteQuery`(DataTable を返す)/ `Invoke-SqliteNonQuery` / `Initialize-SqliteStore`(DB 生成 + 基本DDL + app.json テーブルの add-only 同期)/ `Merge-SqliteRow`(キー upsert)/ `Get-SqliteLookupRows`

### DDL 型マッピング(app.json field type → SQLite)

text→TEXT / number→REAL / date→TEXT(ISO8601)/ bool→INTEGER(0/1)/ lookup→INTEGER / 自動ID→`INTEGER PRIMARY KEY AUTOINCREMENT`

### 制約と状態

- **状態(2027-01-01)**: モジュール/テスト/CI は実装済み。`store.backend=sqlite` の実行時切替はエンジン層(Sync-Workflows/WorkflowRunner/handlers の `Invoke-Access*`・`BeginTransaction`・`True` リテラル結合)のディスパッチ抽象化を伴うため**後続変更**として分割済み。既定は AccessDb のまま
- accdb→sqlite のデータ移行ツールは範囲外(別課題)
- SQL 文は UTF-8(NUL 終端バイト列)で `sqlite3_prepare_v2` に渡すため、本文に非 ASCII を含められる。テーブル名/列名は app.json 由来の値を使う前提
- 検証: `tests/check-sqlite.ps1`(winsqlite3・ヘッドレス必須)/ `tests/check-sqlite-nuget.ps1`(NuGet・パッケージ不在時はスキップ)

## 9. このガイドの検証状況

- **fresh clone からの実行検証を実施済み**(2026-12-25、Phase R1 の完了条件検証)。手順・結果・判明した不一致と修正は `results/r1-guide-verification.json` を参照
- **CI 整備済み**(2026-12-30): 全 PR でヘッドレス検証+GUI 検証が自動実行されます(`.github/workflows/tests.yml`)。v0.2.0 の検証記録: `results/v0.2.0-release-verification.json`
- それ以前の「実装あり・サンプル動作確認済み」の実績は、開発環境での起動・ジョブ実行(PR #4/#6)に基づきます
- 別 Windows・クリーン環境での検証: CI ランナー(別 Windows)で pack+fresh 展開+apply -DryRun は毎 PR 実施済み。手元の実機での完全な手動検証は未実施(将来課題)
