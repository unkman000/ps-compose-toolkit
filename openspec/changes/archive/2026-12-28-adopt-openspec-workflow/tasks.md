# Tasks

## 1. AGENTS.md への運用ルール追記

- [x] 1.1 `AGENTS.md` に「変更フロー（OpenSpec）」の節を追加する。内容: どの変更を `/openspec-propose` の提案フローに通すか（コード・テスト・配布物に影響する変更は必須、タイポ修正などの瑣末は除外）、提案→承認→apply→archive の順序、CLI が無い環境では openspec/ 配下のマークダウンを直接読んで同じ手順を踏むこと。検証: AGENTS.md に節が存在し、既存の「進め方」節と矛盾しない
- [x] 1.2 変更をコミットする（コミットメッセージ: `docs: AGENTS.md に OpenSpec 運用ルールを追記 (adopt-openspec-workflow)`）。検証: `git status` がクリーンで、コミットに AGENTS.md の差分のみ含まれる

## 2. 検証

- [x] 2.1 `openspec validate --change adopt-openspec-workflow` が PASS すること。検証: コマンド終了コード 0
- [x] 2.2 提案フローの通し動作確認として、本変更が apply → archive まで進むこと（archive は `openspec/changes/archive/` へ移動し、仕様ファイルは skip_specs のため増減しない）。検証: archive 後に `openspec list` で本変更が表示されない
