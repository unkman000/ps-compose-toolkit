# migrate-to-0.0.7.ps1
# v0.0.7 構造への移行スクリプト (一度だけ実行)
#
# 旧構造:
#   src/, scripts/, forms/, sql/, config/   (フラット)
# 新構造:
#   framework/launcher/src/, framework/scripts/, framework/forms/, ...
#
# このスクリプトは既存ファイルを framework/ 配下へ Move-Item する。
# パッチ zip からの新規/差し替えファイル (Launcher.cs, main.ps1, WorkflowRunner.psm1 等)
# は zip 展開時にすでに framework/ 配下に配置されているので、上書きされる形になる。

[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$base = $PSScriptRoot

Write-Host ""
Write-Host "=== Migrate to v0.0.7 ===" -ForegroundColor Cyan
Write-Host "Base: $base"
Write-Host ""

# 移行対象 (Source -> Destination)
$moves = @(
    @{ From = "src";             To = "framework\launcher\src" },
    @{ From = "scripts\main.ps1"; To = "framework\scripts\main.ps1" },
    @{ From = "scripts\lib";      To = "framework\scripts\modules" },
    @{ From = "forms";            To = "framework\forms" },
    @{ From = "sql";              To = "framework\sql" },
    @{ From = "config";           To = "framework\config" }
)

$plan = @()
foreach ($m in $moves) {
    $src  = Join-Path $base $m.From
    $dest = Join-Path $base $m.To
    if (Test-Path -LiteralPath $src) {
        $plan += [PSCustomObject]@{
            From   = $m.From
            To     = $m.To
            Exists = $true
        }
    }
}

if ($plan.Count -eq 0) {
    Write-Host "移行対象が見つかりません。既に v0.0.7 構造に移行済みかもしれません。" -ForegroundColor Yellow
    return
}

Write-Host "以下の移動を実施します:" -ForegroundColor Yellow
foreach ($p in $plan) {
    Write-Host ("  {0,-25} -> {1}" -f $p.From, $p.To)
}
Write-Host ""

if ($DryRun) {
    Write-Host "[DRY RUN] 実際の変更は行いません。" -ForegroundColor Cyan
    return
}

if (-not $Force) {
    $resp = Read-Host "実行しますか? [y/N]"
    if ($resp -notmatch '^[yY]') {
        Write-Host "キャンセルしました。"
        return
    }
}

# 実際の移動
foreach ($p in $plan) {
    $src  = Join-Path $base $p.From
    $dest = Join-Path $base $p.To

    # 移動先の親フォルダを作る
    $destParent = Split-Path $dest -Parent
    if (-not (Test-Path -LiteralPath $destParent)) {
        New-Item -ItemType Directory -Path $destParent -Force | Out-Null
    }

    # 移動先が既に存在する場合の処理
    if (Test-Path -LiteralPath $dest) {
        # ディレクトリ同士 → 中身をマージ
        if ((Get-Item -LiteralPath $src).PSIsContainer -and (Get-Item -LiteralPath $dest).PSIsContainer) {
            Get-ChildItem -LiteralPath $src -Force | ForEach-Object {
                $childDest = Join-Path $dest $_.Name
                if (Test-Path -LiteralPath $childDest) {
                    # 既存ファイルはパッチからの新しいものを優先 (移動元を捨てる)
                    Remove-Item -LiteralPath $_.FullName -Recurse -Force
                } else {
                    Move-Item -LiteralPath $_.FullName -Destination $childDest -Force
                }
            }
            # 空になった src を削除
            if (-not (Get-ChildItem -LiteralPath $src -Force)) {
                Remove-Item -LiteralPath $src -Force
            }
            Write-Host ("Merged: {0} -> {1}" -f $p.From, $p.To) -ForegroundColor Green
            continue
        }

        # ファイル同士 → 既存（パッチ）を優先、移動元を捨てる
        if (-not (Get-Item -LiteralPath $src).PSIsContainer -and -not (Get-Item -LiteralPath $dest).PSIsContainer) {
            Remove-Item -LiteralPath $src -Force
            Write-Host ("Kept patch version, removed old: {0}" -f $p.From) -ForegroundColor DarkGray
            continue
        }
    }

    Move-Item -LiteralPath $src -Destination $dest -Force
    Write-Host ("Moved: {0} -> {1}" -f $p.From, $p.To) -ForegroundColor Green
}

# 空になった scripts/ を片付け
$scriptsDir = Join-Path $base 'scripts'
if ((Test-Path -LiteralPath $scriptsDir) -and -not (Get-ChildItem -LiteralPath $scriptsDir -Force)) {
    Remove-Item -LiteralPath $scriptsDir -Force
    Write-Host "Removed empty: scripts" -ForegroundColor DarkGray
}

Write-Host ""
Write-Host "移行完了。次の手順:" -ForegroundColor Cyan
Write-Host "  1. apply.ps1 を実行 (孤児ファイル隔離)"
Write-Host "  2. pack.cmd を実行 (Launcher.exe を新しいパスでビルド)"
Write-Host "  3. dev.cmd で動作確認"
