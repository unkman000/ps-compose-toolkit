# Tasks

## 1. モジュール

- [ ] 1.1 `framework/scripts/modules/UiaRpa.psm1` を作成(Find-RpaWindow / Get-RpaTextTarget / Wait-RpaWindowClosed + アセンブリ遅延読込)
- [ ] 1.2 `framework/scripts/main.ps1` の読込一覧に追加

## 2. リファクタ

- [ ] 2.1 `apps/rpa-demo/scripts/actions/Invoke-NotepadRpa.ps1` をモジュール利用へ変更(安全設計・挙動は不変)

## 3. ドキュメントとテスト

- [ ] 3.1 `docs/tool-construction-guide.md` に「UiA ヘルパー」節を追加
- [ ] 3.2 `tests/check-uia.ps1` を追加し `tests/run-headless.ps1` に登録(7 種→8 種)
- [ ] 3.3 ヘッドレス 8 種 ALL PASS + rpa-demo エンドツーエンド(Invoke-Workflow 経由)PASS

## 4. 配布

- [ ] 4.1 `pack.cmd` 検収(新モジュールが ZIP に含まれる)
