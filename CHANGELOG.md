# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/ja/1.1.0/).

## [Unreleased]

### Changed

- リリース/配布方針(オプションB)を決定: MyApp の実名化・リリース整備は当面行わず、タグのみ維持。ZIP 本格化とリネームは実業務部署先決定時に**判断する**(実施は未決定。決定記録: `docs/development-roadmap.md`・PR #67・遡及 OpenSpec 提案 `record-release-policy-option-b`)

### Added

- `framework/scripts/modules/SqliteDb.psm1`: SQLite データバックエンド(AccessDb と同じ add-only 契約)。winsqlite3(System32 同梱・ゼロ依存 P/Invoke・既定)と NuGet(System.Data.SQLite.Core・ADO.NET)の 2 パターン。検証: `tests/check-sqlite.ps1`(headless 必須)+ `tests/check-sqlite-nuget.ps1`(ローカルは管理 DLL 不在時のみスキップ、CI ではリストア失敗/DLL 不在/ALL PASS 不在を失敗扱い)。実行時切替(store.backend)はエンジンディスパッチの別変更として後続
- `tests/run-headless.ps1`: UI に依存しないテスト(ヘッドレス check 8 種)を CLI で一括実行するツール。失敗時は非ゼロ終了
- テストフィクスチャの自己修復: `_fixture-etl.ps1` が `data/in/customers.csv` の存在だけでなく内容も検証し、計測ツール等が残した別データを誤使用しないように変更
- ロードマップ更新: v0.2.0 マイルストーン、RPA 実証、計測結果(非同期化見送り)、新機能候補(エディタ/SQLite)を反映
- 計測ツール: `tools/measure-etl.ps1`(大量データ ETL の所要時間測定)+ `tools/probe-ui-freeze.ps1`(ジョブ実行中の UI 応答性を SendMessageTimeout で計測)。実測結果と非同期化の採否判断は `results/measurement-2026-12-30.json`

## [0.2.0] - 2026-12-30

v0.2.0 は「検証の自動化」と「自動操作の実証」をまとめたマイナーリリースです。

### Added

- RPA/UiA 実証: `tools/uia-inspect.ps1`(コントロールツリー ダンプ)+ `apps/rpa-demo`(外部アプリ自動操作のサンプルアプリ、メモ帳への書き込み/読み返しを実証)。採否判断材料は `results/uia-rpa-spike.json`
- CI: GitHub Actions(windows-latest)でヘッドレス検証7種+pack+apply.ps1 -DryRun を自動化(`.github/workflows/tests.yml`)。GUI のランナー実行は spike ジョブで実証中
- `tests/check-contracts.ps1`: spec↔code 束縛チェッカー(app.json 宣言と actions 実装・job 実行手段・ジョブタイトルユニーク(コンボ衝突)・forms/handlers の整合性を検証、ネガティブテスト付き)。AEL 不採用時に決めた契約チェッカー代替の本体。CI の headless チェックに追加済み

### Changed

- テスト整備: `tests/probe-*.ps1`(5ファイル)と `tests/screenshot.ps1`(デバッグ用残骸)を削除
- `check-apps.ps1` / `check-workflow.ps1` が `data/in/customers.csv` を欠落時のみ自己生成するように変更(公開リポジトリはサンプルデータ非同梱の方針のため、新規 clone でもテストが完走する)

### Fixed

- `tests/check-workflow.ps1` の空 catch ブロックを解消(Issue #49、後片付け失敗時に Write-Warning)

## [0.1.1] - 2026-12-29

### Fixed

- CodeFactor 静的解析指摘の解消(Issue #20〜#46、動作変更なし):
  - イベントハンドラの自動変数名衝突: `framework/forms/*.handlers.ps1` の `param($Sender, $EventArgs)` を `($Src, $Ev)` にリネーム(宣言のみで未使用)
  - `WpfBuilder.psm1` のローカル変数 `$input`(自動変数)を `$inpCtrl` にリネーム
  - 空 catch 8 箇所(`main.ps1`×4、`Logger.psm1`×2、`WpfBuilder.psm1`×2)に `Write-Verbose` 追加

## [0.1.0] - 2026-12-28

### 配布経路の整備 (Phase R2/R3)

作業場: 公開リポジトリ(PSR #6〜#10、kanban 8 カード)。詳細な検証記録は `results/` を参照。

### Added
- **新規最小 Application 作成ガイド (新規)**: `docs/new-application-guide.md`(app.json 最小記法+Action 契約+失敗時確認)+ 実例 `apps/hello/`(R3)
- **new-dist-manifest.ps1 (新規)**: pack 時に ZIP 実体から配布スコープの MANIFEST.json(実サイズ+SHA256)を生成し同梱。data/ はスコープ外(ユーザーデータ保護)
- **配布 ZIP 同梱物の追加**: apply.ps1 / README.md / MANIFEST.json を同梱(DistContent)

### Fixed
- **Launcher.exe が旧レイアウトを参照する問題を修正**: `framework\scripts\main.ps1` を解決し、起動引数を dev.cmd 相当に修正(配布 ZIP からの起動が可能に)
- **README**: fresh 環境の展開→孤児確認→起動手順を追記、Launcher エラー時の代替コマンドを明記
- **ステータス表示の `_` エスケープ (F6)**: WPF Label が `_` をアクセスキーとして解釈し表示が欠落する問題を修正(ジョブ名・実行結果・エラー表示)
- **ビルドスクリプトを tools/ へ移動**: new-dist-manifest.ps1 を tools/ 配下に集約し、csproj の旧 MANIFEST コピー手順を除去(生成物をリポジトリに置かない)

### マスタ駆動Workflowの参照実装 (Issue #4)

作業場: 非公開のローカル環境 (v0.0.8末にリポジトリ名を `ps-compose-toolkit` へ変更)

### Added
- **app.json `workflows` セクション (新規)**: Workflow/Step を Application 側で宣言的に定義
- **`AppLoader.psm1` 契約拡張 (追加のみ)**
  - `Get-MergedWorkflows`: 全 App の workflows を集約 (id 重複は後勝ち+警告。Get-MergedTables と同じパターン)
  - `Sync-Workflows`: 起動時に app.json を唯一の正として `M_Workflow` / `M_WorkflowStep` へ全同期 (DELETE→INSERT。Phase 1 は差分保護なし。DB手動編集は次回起動時に上書きされる)
- **`apps/sample/scripts/actions/` (新規)**: import.ps1 の処理を Verb-Noun Action に分割 (`Import-Customers` / `Transfer-Customers` / `Export-Customers`)。Action 間の受け渡しは WorkflowRunner の Context hashtable 経由
- **`tests/check-workflow.ps1` (新規)**: GUIなしで app.json→マスタ同期→Workflow実行→T_Log記録→ガードを検証 (捨てaccdb使用、実DBに触れない)

### Changed
- **`Sync-Workflows` トランザクション化 (レビュー指摘)**: DELETE→INSERT 全体を1つのトランザクションに含め、途中失敗時は Rollback して既存マスタを復元。`Invoke-AccessNonQuery` に省略可能な `-Transaction` パラメータを追加 (契約の追加のみ)
- **`Invoke-Workflow` の 0件扱いをエラー化 (レビュー指摘)**: 未定義Workflow と 有効Step 0件 を区別するメッセージで throw (旧: Warning で正常return → 呼び出し側が完了と誤認する恐れ)
- **`tests/check-workflow.ps1` の隔離強化 (レビュー指摘)**: Export の出力先を DB マスタ側でテンポラリに差し替え (リポジトリ内 data/out/ を保護 + 「実行時は DB マスタの Parameters を使う」検証)。後片付けを finally へ移動し、ACE 接続プールのファイルロック対策 (ReleaseObjectPool + リトライ) を追加
- **`framework/scripts/main.ps1`**: 起動シーケンスに `Sync-Workflows` を追加 (Initialize-Store + 接続確立の後)
- **`main.handlers.ps1`**: ジョブ実行を `workflowId` 優先に変更 (workflowId があれば `Invoke-Workflow`、なければ従来どおり `script` 直接実行、どちらも無ければエラー)。ジョブ一覧構築時に実行手段が無い job は警告してスキップ
- **`apps/sample/app.json`**: `jobs[]` に `workflowId` を追加 (UI実行は Workflow 経路に切り替わる。`script` は維持=優先順位の実証)
- **`apps/sample/scripts/import.ps1`**: 互換用シムに変更 (同じ Action を順に呼ぶだけ。タスクスケジューラ等の単独実行経路を維持)
- **`WorkflowRunner.psm1`**: Context を常時各ステップへ渡すように修正 (旧実装は空 hashtable だと渡らないため、Action 間受け渡しが効かなかった)

### v0.0.8 進行中 (2026-11-24) — ETL基盤の積み増し

作業場: 非公開のローカル環境 (旧 `W:\study\sandbox\powershell\ite`、2026-12-02 にリポジトリ名変更)

### Added
- **`framework/scripts/modules/FileIo.psm1` (新規)**
  - `Get-FileRows` / `Save-FileRows`: CSV(UTF-8 BOM有無/Shift_JIS 自動判別)とExcel(xlsx, ACE生成)の取込・出力を1本化
  - Import-Transfer-Export フローの Import / Export を担う
- **`framework/scripts/modules/Logger.psm1` (新規, Phase 1 TODO消化)**
  - `Write-AppLog`: DB接続があれば T_Log へ INSERT(ログ画面の select_log 表示がそのまま有効)、無ければ `logs/日付.log` へフォールバック
- **`AccessDb.psm1` 契約拡張 (追加のみ、既存3関数は無変更)**
  - `Initialize-Store`: accdb 自動生成(ADOX, プロバイダ 16.0→12.0 フォールバック) + 基本DDL(T_Log / M_Workflow / M_WorkflowStep) + app.json テーブルの CREATE / ADD COLUMN 同期(追加のみ)
  - `Merge-Row`: キーで引き当て UPDATE / 無ければ INSERT (upsert 一本道)
- `framework/sql/select_workflow_steps.sql` 追加 (WorkflowRunner のフォールバックSQLをファイル化)
- `tests/` 新設: `check-access.ps1` / `check-fileio.ps1` / `check-logger.ps1` (各セルフチェック、実DBに触れない)

### Fixed
- **SQL識別子を `[ ]` で括る**: Jet 予約語(Level / Parameters 等)を素の識別子にするとステートメントごと拒否されていた — select_log / select_active_steps / select_workflow_steps / WorkflowRunner フォールバックSQL
- **`SqlLoader.psm1`**: `--` コメント行を除去(ACE OleDb はコメントを含むSQLを拒否)
- **型付きパラメータ**(`Add-ParametersToCommand`): 無型パラメータは ACE が DATETIME / YESNO 列で「データ型が一致しません」を投げるため、値型から OleDbType を推論
- テーブル定義が既定PK(AUTOINCREMENT/PRIMARY KEY)を持つ場合に汎用 `Id` を二重付与しない

### Changed
- 作業場を `powershell/ite/` に移設(gitリポジトリ化)
- 製品名は宣言的に運用: 窓タイトル = main.json の `form.title` (改名 = JSON 1行、コード名は不変)
- メイン画面: ジョブ選択コンボ+実行ボタン(OnFormLoaded/OnRunJob)、タイトル「業務メニュー」
- `main.ps1` に `-AppsDir` パラメータ追加(Launcher.cs が渡していたのに main.ps1 側で未定義だった潜在バグ fix)
- `WpfBuilder.psm1`: grid レイアウトにも起動時フック `OnFormLoaded` を追加(settings/log レイアウトと同じパターン)
- GUI自動検証: UIAutomation で窓を操作する `tests/check-gui.ps1` と全ps1構文チェック `tests/check-parse.ps1`

## [0.0.7] - 2026-06-24

### Changed (Restructure / Major)
- **バージョンを実態に合わせて 1.0.6 → 0.0.7 に再採番**
  - 0.0.x = 初期構築・実験フェーズ
  - 1.0.0 は API 安定宣言時に予約
  - VISION.md にバージョニング方針を明文化
- **フォルダ構造を Framework + Apps の 2 層に再編成**
  - `src/` → `framework/launcher/src/`
  - `scripts/` → `framework/scripts/`
  - `scripts/lib/` → `framework/scripts/modules/` (PowerShell Module の慣例に整合)
  - `forms/` → `framework/forms/`
  - `sql/` → `framework/sql/`
  - `config/` → `framework/config/`
  - `apps/` ディレクトリを新設（v0.1.0 以降で sample_app 等を配置）
- ドキュメント整理
  - `VISION.md` を新設（設計思想・判断ログ・フェーズ定義・ループ警戒事項）
  - `README.md` のバージョン表記を `MyApp_X.Y.Z` 汎用形式に変更

### Added
- **`framework/scripts/modules/WorkflowRunner.psm1`**
  - マスタ駆動ワークフロー実行エンジン
  - `M_WorkflowStep`（または論理クエリ）から有効ステップを取得
  - PowerShell 関数を Action として動的呼出
  - VBA 時代の「論理テーブル + FROM-TO + 動的実行」構想を PowerShell で実現
  - これは DSL/Engine ではなく、ただのマスタ駆動ループ
- `framework/sql/select_active_steps.sql`（Access SQL 版サンプル）
- `VISION.md`（設計思想・アーキテクチャ・ループ警戒事項・議論サマリ）
- `migrate-to-0.0.7.ps1`（旧構造からの一度限りの移行スクリプト）
- `main.ps1` に `-BaseDir` パラメータ追加（Launcher.exe / dev.cmd から渡される）

### Paths Updated
- `Launcher.cs`: main.ps1 のパスを `framework/scripts/main.ps1` に変更
- `dev.cmd`: 全パスを `framework/` 配下に変更、`-BaseDir` 引数追加
- `main.ps1`: `lib/` → `modules/`、`-BaseDir` 受け取り対応
- `MyApp.csproj`:
  - `<AppVersion>` を `0.0.7` に更新
  - `<Compile Include>` を `framework\launcher\src\Launcher.cs`
  - `<DistContent Include>` を `framework\**\*.*` と `apps\**\*.*`

### Notes (v0.0.7 適用手順)
旧構造から移行する場合は、必ず以下の順序で:

1. パッチ zip を上書き展開
2. `migrate-to-0.0.7.ps1` を実行（既存ファイルを `framework/` 配下へ移動）
3. `apply.ps1` を実行（孤児ファイル隔離）
4. `pack.cmd` を実行（Launcher.exe を新パスでビルド）
5. `dev.cmd` で動作確認

## [1.0.6] - 2026-06-23
### Added
- 新式フォルダ選択ダイアログ (`FolderPicker.psm1`)
  - IFileDialog + FOS_PICKFOLDERS
  - Add-Type で C# COM Interop を動的コンパイル
- `Show-FolderPickerDialog` 関数

### Changed
- `WpfBuilder.psm1` の `New-WpfFolderPickerControl` を新式に切り替え

## [1.0.5] - 2026-06-23
### Added
- 新レイアウト `wpf:settings` (VSCode 風カード型設定画面)
  - title / description / value を縦に並べる
  - `ScrollViewer` で項目可変対応
  - `sectionHeader` でセクション見出し
- `CheckBox` の `label` プロパティ対応

### Changed
- `forms/settings.json` を `wpf:settings` レイアウトに変更

## [1.0.4] - 2026-06-23
### Fixed
- pack.cmd 実行時の CS0012 エラー (`System.Xaml` 参照不足)
- CS1691 警告 (`NoWarn` の値が csc に伝播していた)

### Changed
- `MyApp.csproj` に `System.Xaml` 参照を追加
- `<NoWarn>` を `<MSBuildWarningsAsMessages>` に変更

### Removed
- `PATCH_README.md` 方式を廃止し、本 CHANGELOG に統合

## [1.0.3] - 2026-06-23
### Fixed
- `apply.ps1` が `MANIFEST.json` を orphan として隔離するバグ
- `managedScope.rootFiles` に `*.bat`, `*.md`, `*.ps1` が含まれていなかった

### Added
- `apply.ps1` に自己保護機構

## [1.0.2] - 2026-06-23
### Fixed
- `apply.ps1` のインライン `if` 構文エラー
- `$()` (部分式) で `if` 文の値を取得する形に修正

## [1.0.1] - 2026-06-23
### Added
- マニフェスト駆動ワークスペース管理機構
- `apply.ps1` (孤児ファイル隔離)

## [1.0.0] - 2026-06-22
### Added
- WPF 版初期実装 (オブジェクトツリー方式)
- JSON 駆動 UI ビルダー (`WpfBuilder.psm1`)
- 3 画面構成 (メイン / 設定 / ログ)
- MSBuild ビルド構成
- 配布構成 (`dist/MyApp_X.Y.Z/` + `dist/MyApp_X.Y.Z.zip`)

### Changed
- `Launcher.cs` を薄い Process.Start ラッパー (約 30 行) に縮小
- 本体ロジックは全て PowerShell + JSON + SQL に集約

### Removed
- WinForms 版資産
- 旧ビルドスクリプト
- in-process PowerShell ホスト機構
