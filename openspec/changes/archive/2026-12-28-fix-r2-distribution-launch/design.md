# Design: fix-r2-distribution-launch

## 決定事項

### 1. Launcher.cs は現行レイアウトを参照する

旧レイアウト(scripts/・sql/・forms/・config/ 直下)のハードコードを廃止し、`framework\scripts\main.ps1` と framework 配下の引数に統一。apps/ はルートのまま(旧新で共通)。dev.cmd(開発環境)は変更しない。

### 2. MANIFEST.json は pack 時に ZIP 実体から生成する

静的な MANIFEST を手動保守すると実体とズレる(R2 検証で発見: v0.0.8 モジュール 3 つと SQL、apps/sample/** が欠落 → apply.ps1 がコアファイルを .backup に隔離する破壊的動作)。`new-dist-manifest.ps1` を pack.cmd から呼び出し、staging ディレクトリの実ファイルから実サイズ+SHA256 付きの MANIFEST を生成して ZIP に同梱する。

### 3. data/ は MANIFEST スコープ外

apply.ps1 は preservedPaths を参照しない(実確認)。data/ を managedScope に入れると、ランタイム生成の data.accdb がオーファン隔離される(データ損失)。そのため配布 MANIFEST のスコープは apps/ + framework/ + ルート実ファイルに限定し、data/ は検証対象外とする。

### 4. ルートファイルはパターンではなく明示名で宣言する

`*.md` 等のパターンだと、利用者が展開先に置いた任意の .md が expected に取り込まれ、オーファン検出の意味が崩れる。Launcher.exe / apply.ps1 / README.md / MANIFEST.json を明示名で rootFiles に置く。

## 検証

- pack.cmd → ZIP 展開 → apply.ps1 -DryRun: Orphans 0 / Missing 0(2026-12-28 実測)
- Launcher.exe 起動: main_ps.log に Main window created(2026-12-28 実測)
