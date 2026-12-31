# Proposal: UiA ヘルパーの framework モジュール昇格(UiaRpa.psm1)

## Why

RPA/UiA spike(PR #53)で外部アプリ自動操作の可否は実証済みだが、UiA ヘルパー(タイトル部分一致でのウィンドウ探索・ControlType による編集領域特定)は `apps/rpa-demo` の Action 内に留まっている。`docs/development-roadmap.md` が「UiA ヘルパーの modules 化」を 0.3.0 候補としており、owner が 2026-12-31 に昇格を承認した(spike 記録の「消費者が増えた時点で昇格」を踏まえつつ、現状消費者 1 つでの先回り昇格は owner 指示)。モジュール化により今後の RPA 系 App がヘルパーを複製せず再利用できる。

## What Changes

- `framework/scripts/modules/UiaRpa.psm1` を追加する(新規・加算のみ、既存 8 モジュールは不変):
  - `Find-RpaWindow`: タイトル部分一致でウィンドウを列挙探索(ElementNotAvailable はスキップ。Needle はリテラル部分文字列で、列挙自体の失敗は例外として伝播)
  - `Get-RpaTextTarget`: ControlType(Document/Edit)で編集領域を特定(ロケール非依存)
  - `Wait-RpaWindowClosed`: 期限付きのクローズ確認。列挙失敗を「閉じた」と判定しない(期限まで再試行し、確認できなければ `$false`)
  - UIA アセンブリ(UIAutomationClient/UIAutomationTypes)は関数内で遅延 Add-Type するため、非 RPA App の起動に影響しない
- `framework/scripts/main.ps1` の読込一覧に 1 行追加(既存モジュールと同じ `Import-Module -Force -Global`)
- `apps/rpa-demo/scripts/actions/Invoke-NotepadRpa.ps1` をモジュール利用へリファクタする(外部から観測可能な動作・安全設計は不変)
- `docs/tool-construction-guide.md` に「UiA ヘルパー(外部アプリ自動操作)」節を追加する
- `tests/check-uia.ps1` を追加する(モジュール読込・エクスポート検証・存在しないマーカーでの UIA 列挙・リテラル照合・列挙失敗時のクローズ判定)+ `tests/run-headless.ps1` の一覧へ登録(7 種→8 種)。CI は `gui-spike` ジョブで `check-uia.ps1` を実行する

## Capabilities

### New Capabilities

(なし — `openspec/specs/` に framework モジュールの既存 spec 無く spec レベルの delta は記述できないため、本変更は `skip_specs: true` を宣言する。UiaRpa.psm1 は Platform 共通部品としての追加であり、プロダクト spec(distribution-package)は不変)

### Modified Capabilities

(なし)

## Impact

- 新規モジュール `UiaRpa.psm1`(加算のみ)
- `framework/scripts/main.ps1`(読込 1 行追加)
- `apps/rpa-demo` Action(リファクタ・挙動不変)
- `docs/tool-construction-guide.md`(節追加)
- `tests/check-uia.ps1`(新規)+ `tests/run-headless.ps1`(7 種→8 種)
- 配布: `framework/**` と `apps/**` は ZIP に同梱されるため新モジュールは自動的に含まれる(pack.cmd が検収)

## 承認記録

- owner が 2026-12-31 にスコープを承認(「進めて下さい」)。提示スコープ: ヘルパー昇格 / UIA 遅延読込 / rpa-demo リファクタ / ガイド節追加。
- 判断材料: `results/uia-rpa-spike.json`(3 連続成功・安全設計 v4)。
