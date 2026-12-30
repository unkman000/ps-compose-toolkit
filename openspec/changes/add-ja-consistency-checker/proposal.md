# Proposal: 日本語ドキュメント言語混入チェックツール(check-ja-consistency)の追加

## Why

日本語生成 LLM の出力には中国簡体字/韓国語の混入(「日本語の揺れ」)が起こり得るが、自己修正には頼れない。seihon は工程ドキュメントの用語/粒度に強い一方、簡体字/韓国語は既定検出しないため、言語層は専用ツールで対応する(ユーザー決定 (b)+(c)。実装計画は kanban タスク t_2b7753d7 として承認済み)。

## What Changes

- `tools/check-ja-consistency.ps1` を追加: 引数ファイル or 既定で git 変更ファイル(.md/.ps1/.txt)を走査。検出対象は日本語に使われない簡体字専用文字(cp932 で符号化できない CJK 統合漢字)+ ハングル(高精度のみ)。違反時は非ゼロ終了。`-SelfTest` で内包検証(検出力+非誤検出)。
- `AGENTS.md` §3 にガイドライン 1 行追記: コミット前に check-ja-consistency を実行、工程ドキュメント(要件定義/設計書等)は seihon の `check_doc.py` を使う。
- `CHANGELOG.md` [Unreleased] と README tools 一覧に 1 行追記。

## Capabilities

### New Capabilities

(なし — 開発プロセス用ツールであり、ランタイム仕様・配布物仕様の変更は発生しないため、本変更は `skip_specs: true` を宣言する)

### Modified Capabilities

(なし)

## Impact

- `tools/check-ja-consistency.ps1`(新規)/ `AGENTS.md`(1 行)/ `CHANGELOG.md`(1 行)/ `README.md`(1 行)
- 既存 headless check 7 種への影響なし(本ツールは check 種別に追加しない)
- 検出方式: cp932(Shift-JIS)で符号化できない CJK 統合漢字=非日本語漢字。常用の共有漢字(会/図/学/的/意図的 等)は誤検出しない。ただし cp932 非対応の JIS X 0213 専用漢字(俱 U+4FF1 等)は例外的に検出される(CodeRabbit 実測)。ホワイトリスト: 𠮷/𠮟/塡/剝/頰/瘦（氏名・旧字体等、日本語として正当に使われる非 JIS 漢字）。SelfTest の混入文字フィクスチャはリテラルで書かずコードポイントから構築（本ツール自身の自己走査で違反検出されるのを防ぐ）
