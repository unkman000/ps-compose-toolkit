# distribution-package 変更(デルタ)

## Purpose

配布ZIP(pack.cmd 生成)が新規環境で展開・起動できることに関する振る舞い。ZIP内容の必須同梱物、Launcherの起動経路、READMEの手順整合を担う。

## ADDED Requirements

### Requirement: 配布ZIPは必須同梱物を含む

配布ZIP SHALL 以下を同梱する。Launcher.exe、apps/**(app.json とスクリプト)、framework/**(scripts・modules・forms・sql・config)、apply.ps1、README.md、MANIFEST.json。data/ 配下はユーザーデータ領域のためスコープ外とする。

#### Scenario: pack.cmd で ZIP を生成する

- **WHEN** リポジトリルートで `pack.cmd` を実行する
- **THEN** `dist/MyApp_<バージョン>.zip` が生成される
- **AND** ZIP 内に上記の必須同梱物がすべて含まれる
- **AND** `new-dist-manifest.ps1` が ZIP 実体から配布スコープの MANIFEST.json(実サイズ+SHA256 付き)を生成して同梱する

### Requirement: Launcher.exe は現行レイアウトから起動する

Launcher.exe SHALL ZIP 内の `framework\scripts\main.ps1` を解決し、dev.cmd 相当の引数(-DbPath/-SqlDir/-FormsDir/-ConfigPath/-BaseDir/-AppsDir)で PowerShell を STA 起動する。

#### Scenario: 展開先からの起動

- **WHEN** 配布 ZIP を展開したフォルダで Launcher.exe を実行する
- **THEN** メインウィンドウ(業務メニュー)が表示される
- **AND** `main_ps.log` に store initialized と Main window created が記録される

### Requirement: apply.ps1 は配布スコープの MANIFEST で検証する

apply.ps1 SHALL 配布スコープの MANIFEST.json を期待一覧として使用し、ZIP 外の開発ファイルを「Missing」として報告してはならない。

#### Scenario: fresh 環境でのドライラン

- **WHEN** 展開先フォルダで `apply.ps1 -DryRun` を実行する
- **THEN** Orphans が 0 である
- **AND** Missing が 0 である(配布スコープ外の data/ は検証対象外)

### Requirement: README は fresh 環境の導入手順を記載する

README.md SHALL 展開 → 孤児確認(apply.ps1 -DryRun)→ 起動(Launcher.exe 推奨、powershell 代替)の手順を記載する。

#### Scenario: 第三者が手順に従う

- **WHEN** 第三者が README の手順に従う
- **THEN** 同じ構成でツールを起動できる
