# Tasks: fix-r2-distribution-launch

## 実装

- [x] 1. Launcher.cs を現行レイアウト対応に修正(main.ps1 解決先 + 引数)(PR #8)
- [x] 2. ZIP 同梱物の追加(apply.ps1 / README.md を DistContent に追加)と MANIFEST.json 更新(PR #9)
- [x] 3. README に fresh 環境の展開→起動手順を追記(PR #9)

## 検証

- [x] 4. pack.cmd で ZIP 生成を確認(警告 MSB3644 は GAC 経由で成功)
- [x] 5. 展開先で Launcher.exe 起動を確認(main window created ログ)
- [x] 6. 展開先で apply.ps1 -DryRun を確認(Orphans 0 / Missing 0)

## レビュー対応

- [x] 7. Codex 指摘 P1(Launcher 旧パス)/ P2(MANIFEST スコープ)への対応と記録(PR #9 コメント)
