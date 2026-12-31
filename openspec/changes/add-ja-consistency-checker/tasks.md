# Tasks

> 注: 実装は PR #65 で先行完了済み。本 tasks.md は遡及記録(実装項目はチェック済み、OpenSpec 記録項目は本カード t_387adb11 で完了)。

## 1. チェックツール本体(PR #65 で実装済み)

- [x] 1.1 簡体字専用文字 + ハングル(音節/互換/単独/拡張字母)の検出
- [x] 1.2 ハングル NFC 正規化(NFD 分解形も検出)
- [x] 1.3 スクリプト自身のスキャン除外
- [x] 1.4 読み取り失敗・git 失敗時の非ゼロ終了
- [x] 1.5 `-SelfTest` 内包検証(単独/拡張字母は独立ケースで検証)
- [x] 1.6 `AGENTS.md` §3 ガイドライン1行

## 2. OpenSpec 記録(本カード t_387adb11)

- [ ] 2.1 遡及提案 `openspec/changes/add-ja-consistency-checker/` を作成(proposal.md / tasks.md / .openspec.yaml)
- [ ] 2.2 遡及記録noteに「実装先行・提案→承認→実装の順序未充足・事前承認なし・owner 例外(遡及)承認が必要」の4点を明記
- [ ] 2.3 `skip_specs: true` を宣言し validate を通す
- [ ] 2.4 main 直行でコミット(確立済みパターン: 変更 dir は PR ゲート外)

## 3. 検証

- [ ] 3.1 `tools/check-ja-consistency.ps1` を commit 前に実行し通過を確認(ツール自身は除外対象)
- [ ] 3.2 提案ファイルが main に存在し、遡及noteが4点を含み「要件を満たす証跡」と表現していないことを確認
