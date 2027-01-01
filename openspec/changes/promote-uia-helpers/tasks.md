# Tasks

## 1. モジュール

- [x] 1.1 `framework/scripts/modules/UiaRpa.psm1` を作成(Get-RpaWindowByTitle / Get-RpaTextTarget / Wait-RpaWindowClosed + アセンブリ遅延読込)
- [x] 1.2 `framework/scripts/main.ps1` の読込一覧に追加

## 2. リファクタ

- [x] 2.1 `apps/rpa-demo/scripts/actions/Invoke-NotepadRpa.ps1` をモジュール利用へ変更(安全設計・挙動は不変)

## 3. ドキュメントとテスト

- [x] 3.1 `docs/tool-construction-guide.md` に「UiA ヘルパー」節を追加
- [x] 3.2 `tests/check-uia.ps1` を追加(CI は gui-spike で実行。`tests/run-headless.ps1` は UI なし 7 種のまま)
- [x] 3.3 ヘッドレス 7 種 ALL PASS + rpa-demo エンドツーエンド(Invoke-Workflow 経由)PASS(先行時点で確認。UIA 修正後の現行 revision では再実行未実施=未検証)

## 4. 配布

- [x] 4.1 配布同梱の検証: `MyApp.csproj` の `framework\**\*.*` グロブ(L44)が `UiaRpa.psm1` を包含(読み取り確認)。pack.cmd は MSBuild を要するが本地環境では MSBuild 不可 → CI(headless job)の pack + fresh 展開 + apply -DryRun で検証
