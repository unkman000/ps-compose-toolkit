# 新規最小 Application 作成手順(最小ツールの例と app.json 記法)

このガイドは、**sample 以外の最小 Application**(1 つのジョブ=1 つの Workflow=1 つの Action)を新規作成し、実行するまでの手順です。

前提環境・リポジトリ取得・起動・既存テスト・配布の共通部分は `docs/tool-construction-guide.md` に譲ります(本ガイドでは重複記載しません)。

## 対象と非対象

- **対象**: sample 以外の最小ツールを新規作成・実行する
- **対象外**: 候補部品の追加実装・動的ロード(Application 単位の選択機構)。部品のロードは現行の固定読込方式(main.ps1 が全てのモジュールを読み込む方式)を前提にします
- **対象外**: 候補部品の追加実装。tables / データ閲覧 / 検索等の高度な構成はこの最小範囲には含めません

## 1. 必要ファイル一式

| ファイル | 必須 | 内容 |
|---|---|---|
| `apps/<名前>/app.json` | 必須 | App 定義 |
| `apps/<名前>/scripts/actions/<Action>.ps1` | workflowId 方式では必須 | Action 関数定義(1 ステップ 1 関数) |

- `scripts/import.ps1` 互換シムは不要です。タスクスケジューラ等の単独実行が必要になった時だけ追加します(sample の構成を参照)
- `tables` 定義は不要です(省略可)。データ閲覧ウィンドウが必要な場合だけ `tables` を定義します
- UI は共通(`framework/forms/` の main.json)です。Application ごとの UI 作成は行いません

## 2. app.json 最小記法

最小構成は **name / title / workflows / jobs** の 4 項目です。

```json
{
  "name": "hello",
  "title": "最小ツール",
  "workflows": [
    {
      "id": "greet",
      "name": "挨拶",
      "steps": [
        { "order": 1, "action": "Greet" }
      ]
    }
  ],
  "jobs": [
    {
      "name": "greet",
      "title": "挨拶",
      "workflowId": "greet"
    }
  ]
}
```

### フィールド

| フィールド | 必須 | 説明 |
|---|---|---|
| `name` | 省略可 | 省略時はディレクトリ名が使用される |
| `title` | 省略可 | 情報用。現行コードは参照しません(ジョブ一覧には `jobs[].title` が出る) |
| `workflows[].id` | 必須 | ワークフロー ID。`jobs[].workflowId` から参照される(同一 ID の重複は後勝ちで警告) |
| `workflows[].name` | 省略可 | ログ等での表示名 |
| `workflows[].steps[].order` | 省略可 | 省略時は配列順(1, 2, 3 …) |
| `workflows[].steps[].action` | 必須 | 実行する Action 関数名。`scripts/actions/*.ps1` 内の関数名と**完全一致**する必要があります |
| `workflows[].steps[].params` | 省略可 | JSON オブジェクト。ワークフロー実行時に Step 関数へ PS パラメータとして渡されます |
| `jobs[].name` | 推奨(画面表示の識別子) | 省略時はジョブが匿名オブジェクト扱いになり、実行時エラーメッセージ等で分かりづらくなります |
| `jobs[].title` | 省略可 | ジョブ一覧に表示。省略時は `name` |
| `jobs[].workflowId` | 必須(または `script`) | `workflows[].id` を参照する標準経路。代わりに `script`(互換シムパス)も使えますが、最小例は workflowId 方式だけを扱います |

### テーブル(省略可)

`tables` は省略可能です。省略した最小例は「開く」ボタンでは sample のテーブルだけが選択できます。
`tables` を定義する場合の記法も最小範囲で示します:

- `tables/<テーブル名>`: `label`(省略可)/ `fields[]`
- `fields[]`: `name` / `label` / `type`(text / number / date / bool / lookup) / `required`(省略可)/ `table`(lookup 型の時の参照先テーブル名)

複雑なテーブル定義はこのガイドの対象外です(sample の app.json を参照)。

## 3. Action 関数の契約

- 配置: `apps/<名前>/scripts/actions/<Action>.ps1`(拡張子は `.ps1`)
- 定義: `function global:<Action名>`(AppLoader が actions を dot-source するため、**グローバル関数**として定義します)
- 引数: `[hashtable]$Context` が必ず渡されます。**Action 間の受け渡しはこの Context 経由**(同じオブジェクトが各ステップに渡される)
- 戻り値: 各ステップの出力がワークフローの戻り値となり、ジョブ完了後のステータス表示に使われます(全ステップ分が出力順に含まれます。WorkflowRunner.psm1 参照)
- ログ: `Write-AppLog -Source '<名前>' -Level 'INFO' -Message '...'`(DB 接続があれば T_Log、無ければ logs/ にフォールバック)
- リポジトリルート相対パスは `$global:BaseDir` 基準で扱う(import.ps1 互換シム参照)
- **エンコーディング**: `.ps1` に日本語を含む場合は **UTF-8(BOM 付き)**で保存すること。Windows PowerShell 5.1 は BOM 無しの UTF-8 を ANSI として読み込み、文字列が文字化けします(2026-12-28 の第三者検証で実確認)

最小例(実例はこのリポジトリの `apps/hello/scripts/actions/Greet.ps1`):

```powershell
function global:Greet {
    param([hashtable]$Context = @{})
    $msg = ("こんにちは ({0:yyyy-MM-dd})" -f (Get-Date))
    Write-AppLog -Source 'Greet' -Level 'INFO' -Message $msg
    $msg
}
```

## 4. 作成手順

1. `docs/tool-construction-guide.md` の前提(リポジトリ取得・起動・テスト)を確認済みであること
2. `apps/<名前>/` を新規作成します(例: `apps/hello/`)
3. `app.json` を追加します(§2 の記法。最小構成の JSON は §2 末尾を直接使えます)
4. `scripts/actions/<Action>.ps1` を追加し、§3 の契約どおり Action 関数を定義します
5. `dev.cmd` でアプリを起動します
6. ジョブ一覧で作成したジョブを選択し「実行」をクリックします

## 5. 期待結果

- メイン画面のジョブ一覧に作成したジョブ(例:「挨拶」)が表示される
- ジョブを選択して「実行」すると、ステータス表示が「完了 (こんにちは (YYYY-MM-DD))」に変わり、T_Log に `Source='Greet'` のログが記録されます
- sample のジョブ・テーブルは引き続き表示されます

## 6. 失敗時に確認する箇所

- **ジョブが一覧に出ない** → app.json の JSON 構文・関数名の照合。AppLoader は app.json の parse 失敗を警告のみでスキップします(ジョブは一切載りません)。また `jobs[].workflowId` が `workflows[].id` と一致しているかを確認します
- **「Action not found」系エラー** → `steps[].action` の関数名が `scripts/actions/*.ps1` 内の関数名と完全一致しているか確認します(大文字小文字も一致が必要です)
- **ステップが 0 件** → `workflows[].steps` が空、または全ステップが非活性になっていないか確認します
- **完了後にステータスが変わらない / エラー表示** → ログ画面(T_Log)を確認します。Action の例外は OnRunJob が捕捉して Write-AppLog に記録するため、`main_ps.log` には実行失敗の原因が書かれません(forms/main.handlers.ps1 参照)
- 互換経路(`script`)はこの最小ガイドの対象外です

## 7. 補足

- ジョブ一覧の並びはディレクトリ名昇順(AppLoader は `Sort-Object Name` でソート)です。`hello` は `sample` より先に表示されます
- ジョブ実行自体は共通経路(`main.handlers.ps1` → `Invoke-Workflow` → `WorkflowRunner` → Action)で行われます
- スタンドアロン / タスクスケジューラ等の単独実行はこのガイドの範囲外です(互換経路は sample の import.ps1 を参照)
