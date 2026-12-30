# ps-compose-toolkit

PowerShell + WPF + JSON + Access(accdb) を基盤に、Windows 業務ツールを構築するための **Platform 共通部品群**。
位置づけは **ローカル稼働のローコード RAD(社内業務ツール基盤)**。
業務の流れは **取込(Import)→ 加工(Transfer) → 出力(Export)**。
Access/VBA 等の既存資産は参照元の一つであり、置き換え・移行そのものが目的ではない(現行方針は [docs/development-roadmap.md](./docs/development-roadmap.md) を参照)。

設計思想・アーキテクチャ判断の詳細は [VISION.md](./VISION.md) を参照。
変更履歴は [CHANGELOG.md](./CHANGELOG.md) を参照。
当面の開発順序は [docs/development-roadmap.md](./docs/development-roadmap.md) を参照。
sample App の構築・実行手順は [docs/tool-construction-guide.md](./docs/tool-construction-guide.md) を参照。

## 主な機能

- **ETL基盤**: `FileIo.psm1`(`Get-FileRows`/`Save-FileRows` — CSV[UTF-8/Shift_JIS]とExcel xlsx の取込・出力)
- **`AccessDb.psm1` 拡張**: `Initialize-Store`(accdb自動生成+スキーマ同期[追加のみ])/ `Merge-Row`(upsert)/ プロバイダフォールバック(16.0→12.0)
- **`Logger.psm1`**: `Write-AppLog`(T_Log へ記録、ログ画面で閲覧可。DB無効時は logs/ へ)
- **`AppLoader.psm1`**: `apps/<名前>/` を置くだけでメニューに載る(動的読込)
- **データ閲覧/編集画面**: テーブル選択→[開く]→一覧(DataGrid)+追加/編集/削除(必須・数値検証・lookup対応)
- メイン画面: ジョブ選択+実行ボタン
- `tests/`: セルフチェック 9 種(check-access / check-apps / check-contracts / check-fileio / check-gui / check-gui-data / check-logger / check-parse / check-workflow)+ CLI 一括実行 `tests/run-headless.ps1`(UI 非依存 7 種)。全 PR の CI で自動実行(`.github/workflows/tests.yml`)

### ジョブ実行の経路

`app.json` の `jobs[]` は 2 つの実行手段を持ち、優先順位は次のとおり:

1. `workflowId` がある → `M_Workflow` / `M_WorkflowStep` マスタ経由で `Invoke-Workflow` (Action を順次実行)
2. なければ `script` を直接実行 (単独実行用スクリプト)
3. どちらもなければ、ジョブ一覧に載せず警告

Workflow 定義は `app.json` の `workflows` セクションが唯一の正で、起動時に `M_Workflow` / `M_WorkflowStep` へ同期される (Phase 1 は差分保護なし。DB の手動編集は次回起動時に上書きされる)。

## ジョブの書き方 (Import → Transfer → Export)

```powershell
# apps/<名前>/scripts/<ジョブ名>.ps1
$rows = Get-FileRows "data\in\input.csv"     # Import (CSV/Excel)
#   ... Transfer: 加工・検証(エラー行は Write-AppLog して skip) ...
Merge-Row -Table '<table>' -KeyField '<key>' -Row $row   # DB格納(upsert)
Save-FileRows "data\out\result.csv" $out     # Export
```

`app.json` の `jobs` に登録するとメイン画面の実行ボタンから呼べます。

## ワークスペース運用

新しい zip を上書き展開したあと:

```cmd
powershell -ExecutionPolicy Bypass -File apply.ps1
```

孤児ファイルが `.backup\` に隔離されます。
- `apply.ps1 -DryRun` ... 何も変更せず report のみ
- `apply.ps1 -Force`  ... 確認なしで実行

## 開発フロー

| やりたいこと | コマンド |
|---|---|
| 開発 (即起動) | `dev.cmd` |
| 配布物作成 | `pack.cmd` |
| 中間ファイル削除 | `clean.cmd` |
| 孤児ファイル隔離 | `apply.ps1` |
| ヘッドレス検証一括 | `powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\run-headless.ps1` |

> **注意**: この検証は実 `data\data.accdb` と `data\out\customers_result.csv` に書き込み、`data\in\customers.csv` をテスト用フィクスチャに置き換えます。元の CSV は `.bak` に退避されますが、自動では復元されません。隔離コピーで実行するか、[docs/tool-construction-guide.md](./docs/tool-construction-guide.md) の「注意(データ書き込み)」と復元手順を確認してください。

`dev.cmd` は `powershell.exe -STA -File framework\scripts\main.ps1` を直接叩くだけ。
**Launcher.exe ビルド不要、サイクル1秒**。

`pack.cmd` だけが MSBuild を起動して `dist\MyApp_X.Y.Z.zip` を生成します。
（X.Y.Z は `MyApp.csproj` の `<AppVersion>` から自動取得）

## Hermes team workflow（AIエージェント用）

AIエージェントに開発させる場合は `AGENTS.md` と `.agents/patterns.md` を参照。固定: Hermes kanban/役割/安全原則。可変: タスク単位/レビュー/マージのゲート/CI/モデル/評価記録/統合cleanup。

- タスク: Hermes kanban ボード `ps-compose-toolkit`
- テスト: `tests/run-headless.ps1`(CLI 一括)+ 各 PR の CI(`.github/workflows/tests.yml`)
- タスク単位: 1課題=1ブランチ=1PR
- レビュー: CodeRabbit レビュー+オーナーによる最終ゲート(最終 head のレビュー本文確認後にマージ)
- 記録: `results/_template.json` をコピーして使用
- issue: `.github/ISSUE_TEMPLATE/change.yml`
- PR: `.github/pull_request_template.md`

## フォルダ構成

```
[Git管理]
ps-compose-toolkit/
├─ framework/                    ← フレームワーク層
│   ├─ launcher/
│   │   ├─ src/Launcher.cs       ← 配布時の実行エントリ ソース
│   │   └─ bin/Launcher.exe      ← ビルド成果物
│   ├─ scripts/
│   │   ├─ main.ps1              ← エントリ
│   │   └─ modules/              ← PowerShell モジュール (.psm1)
│   ├─ forms/                    ← UI 定義 (JSON + ハンドラ)
│   ├─ sql/                      ← SQL
│   └─ config/                   ← 共通設定
│
├─ apps/                         ← 業務アプリ層 (apps/<名前>/ を追加するだけで読込まれる)
│   ├─ hello/                    ← 最小 Application 実例 (docs/new-application-guide.md)
│   ├─ sample/                   ← サンプル業務 (app.json 定義 + Action スクリプト)
│   └─ rpa-demo/                 ← RPA/UiA 実証 (メモ帳の UIA 自動操作, tools/uia-*.ps1 と使用)
│
├─ tests/                        ← セルフチェック 9 種 (check-*.ps1) + run-headless.ps1
├─ docs/                         ← 手順・ガイド
├─ tools/                        ← ビルド/計測/検証スクリプト (new-dist-manifest / probe-ui-freeze / measure-etl / uia-inspect / uia-app)
├─ data/                         ← ランタイムデータ
│   ├─ data.accdb                ← 実 DB (Git 管理外)
│   └─ README.txt
│
├─ results/                      ← 検証記録 JSON (R1〜R3 / リリース検証 / 計測)
├─ openspec/                     ← OpenSpec 提案・仕様 (AGENTS.md セクション 1.5)
├─ .github/workflows/            ← CI (tests.yml: headless+GUI / coderabbit-auto-review.yml)
├─ MyApp.csproj
├─ dev.cmd / pack.cmd / clean.cmd
├─ apply.ps1                     ← ワークスペース同期 (配布 ZIP にも同梱)
├─ CHANGELOG.md                  ← 変更履歴
├─ VISION.md                     ← 設計思想・判断ログ
├─ .gitignore .gitattributes
└─ README.md

[管理対象外 (apply.ps1 が触らない)]
├─ data/*.accdb                  ← 実DB
├─ bin/ obj/                     ← MSBuild 中間
├─ dist/                         ← 配布物 (MyApp_X.Y.Z.zip + MANIFEST は ZIP 内に同梱)
├─ .backup/                      ← apply.ps1 の退避先
├─ .git/                         ← Git
└─ *.log                         ← ログ
```
## エンドユーザー向け配布物

1. `MyApp_X.Y.Z.zip` を解凍
2. `data\` に `data.accdb` を配置
3. `Launcher.exe` をダブルクリック

## 新環境（fresh）への導入手順

配布 ZIP を新規環境に展開して使う場合:

1. **解凍**: `MyApp_X.Y.Z.zip` を導入先フォルダに展開
2. **孤児ファイルの確認**: 展開先フォルダで以下を実行し、`[DRY RUN]` / `Orphans: 0` になることを確認する
   ```powershell
   powershell -ExecutionPolicy Bypass -File apply.ps1 -DryRun
   ```
   （Orphan が見つかった場合は確認あり（`apply.ps1`）または `-Force` で `.backup\` に隔離できます。`-DryRun` は変更を行いません）
3. **起動**:
   - **推奨**: `Launcher.exe` をダブルクリック(「main.ps1 not found」エラーが出る場合は古いビルドの ZIP の可能性 → 代替コマンドを使用)
   - **代替**: 展開先フォルダで powershell を直接起動
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -STA -File framework\scripts\main.ps1 -DbPath ".\data\data.accdb" -SqlDir ".\framework\sql" -FormsDir ".\framework\forms" -ConfigPath ".\framework\config\app.config.json" -BaseDir "." -AppsDir ".\apps"
     ```

   ※ `data\data.accdb` は同梱されていないため、必要に応じて手元の実DBを配置してください（新規環境では同梱の `data\README.txt` に従います）。

## バージョン更新

`MyApp.csproj` の `<AppVersion>` を編集 -> 次回 `pack.cmd` で
`dist\MyApp_X.Y.Z.zip` が出力されます。

```xml
<AppVersion>0.2.0</AppVersion>
```
