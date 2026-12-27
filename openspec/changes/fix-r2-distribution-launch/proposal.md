# Proposal: R2配布検証で発見した配布起動の不整合を修正する

## Why

R2配布検証（results/r2-distribution-verification.json, Issue #7）で、配布ZIPからの起動が不可能であることが確定した。Launcher.exe が旧レイアウト（scripts/main.ps1 直下）をハードコードし、現行レイアウト（framework/ 配下）と不整合（blocker）。加えて apply.ps1 と README.md がZIP未同梱のため、展開先でREADME手順が実行不能（major）。

## What Changes

- `framework/launcher/src/Launcher.cs`: main.ps1 の解決先を `framework\scripts\main.ps1` に変更し、起動引数を dev.cmd 相当（-DbPath/-SqlDir/-FormsDir/-ConfigPath/-BaseDir/-AppsDir）に修正する。
- `MyApp.csproj`: DistContent に `apply.ps1` と `README.md` を追加し、ZIPに同梱する。
- `README.md`: 新規環境（fresh）での展開→起動手順を追記する（展開 → apply.ps1 → Launcher.exe または powershell 起動コマンド）。

## Capabilities

### New Capabilities

- `distribution-package`: 配布ZIP（pack.cmd 生成）が新規環境で展開・起動できることに関する振る舞い。ZIP内容の必須同梱物、Launcherの起動経路、READMEの手順整合を担う。

### Modified Capabilities

（なし — 既存の capability spec は未整備）

## Impact

- `framework/launcher/src/Launcher.cs`（起動経路の修正）
- `MyApp.csproj`（同梱物の追加）
- `README.md`（手順の追記）
- 影響を受ける利用者: ZIP配布から新規環境へ導入する利用者。開発環境（dev.cmd）の動作は変更しない。
