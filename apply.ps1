# apply.ps1 - Workspace sync (manifest based)
#
# MANIFEST.json と現在のワークスペースを比較し、
# manifestに無いファイル (旧パッチの残骸) を .backup\ に隔離する。
#
# Usage:
#   .\apply.ps1            ... 確認あり実行
#   .\apply.ps1 -DryRun    ... 何も変更せず report のみ
#   .\apply.ps1 -Force     ... 確認なし実行

[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

$base = $PSScriptRoot
$manifestPath = Join-Path $base 'MANIFEST.json'
if (-not (Test-Path -LiteralPath $manifestPath)) {
    Write-Error "MANIFEST.json not found in: $base"
    exit 1
}

$manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json

Write-Host ""
Write-Host "=== Workspace Sync ===" -ForegroundColor Cyan
Write-Host ("Manifest version: {0}" -f $manifest.version)
Write-Host ("Generated at    : {0}" -f $manifest.generatedAt)
Write-Host ("Workspace       : {0}" -f $base)
Write-Host ""

# --- 期待ファイル集合 ---
$expected = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($f in $manifest.files) {
    [void]$expected.Add([System.IO.Path]::GetFullPath((Join-Path $base $f.path)))
}

# --- 重要: 自己保護リスト (絶対に orphan としない) ---
# MANIFEST.json と apply.ps1 は manifest 自身に含まれていなくても
# 隔離してはならない (自分自身を破壊する事故を防ぐ)
$selfProtected = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
[void]$selfProtected.Add([System.IO.Path]::GetFullPath((Join-Path $base 'MANIFEST.json')))
[void]$selfProtected.Add([System.IO.Path]::GetFullPath((Join-Path $base 'apply.ps1')))

# --- 現在のファイル列挙 ---
$current = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)

foreach ($dir in $manifest.managedScope.directories) {
    $full = Join-Path $base $dir
    if (-not (Test-Path -LiteralPath $full)) { continue }
    Get-ChildItem -LiteralPath $full -Recurse -File -Force | ForEach-Object {
        [void]$current.Add([System.IO.Path]::GetFullPath($_.FullName))
    }
}

foreach ($pattern in $manifest.managedScope.rootFiles) {
    Get-ChildItem -LiteralPath $base -File -Filter $pattern -Force -ErrorAction SilentlyContinue | ForEach-Object {
        [void]$current.Add([System.IO.Path]::GetFullPath($_.FullName))
    }
}

# --- 差分計算 ---
$orphans = @()
foreach ($f in $current) {
    if ($selfProtected.Contains($f)) { continue }   # ← 自己保護
    if (-not $expected.Contains($f)) {
        $orphans += $f
    }
}

$missing = @()
foreach ($f in $expected) {
    if (-not (Test-Path -LiteralPath $f)) {
        $missing += $f
    }
}

# --- レポート (色は $() で式化) ---
$orphanColor  = $(if ($orphans.Count -gt 0) { 'Yellow' } else { 'Green' })
$missingColor = $(if ($missing.Count -gt 0) { 'Red' }    else { 'Green' })

Write-Host ("Expected files : {0}" -f $expected.Count)
Write-Host ("Current files  : {0}" -f $current.Count)
Write-Host ("Orphans        : {0}" -f $orphans.Count) -ForegroundColor $orphanColor
Write-Host ("Missing        : {0}" -f $missing.Count) -ForegroundColor $missingColor
Write-Host ""

if ($missing.Count -gt 0) {
    Write-Host "WARNING: These files are listed in MANIFEST but missing locally:" -ForegroundColor Red
    foreach ($m in ($missing | Sort-Object)) {
        Write-Host ("  - {0}" -f $m.Substring($base.Length).TrimStart('\','/'))
    }
    Write-Host "  (You may need to re-extract the latest zip)" -ForegroundColor DarkGray
    Write-Host ""
}

if ($orphans.Count -eq 0) {
    Write-Host "Workspace is clean. Nothing to do." -ForegroundColor Green
    return
}

Write-Host "Orphan files (will be moved to .backup\):" -ForegroundColor Yellow
foreach ($o in ($orphans | Sort-Object)) {
    Write-Host ("  - {0}" -f $o.Substring($base.Length).TrimStart('\','/'))
}
Write-Host ""

if ($DryRun) {
    Write-Host "[DRY RUN] No changes made." -ForegroundColor Cyan
    return
}

if (-not $Force) {
    $resp = Read-Host "Move these orphan(s) to .backup\ ? [y/N]"
    if ($resp -notmatch '^[yY]') {
        Write-Host "Cancelled."
        return
    }
}

# --- 退避 ---
$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$backupDir = Join-Path $base ".backup\$ts\orphans"
foreach ($o in $orphans) {
    $rel = $o.Substring($base.Length).TrimStart('\','/')
    $dest = Join-Path $backupDir $rel
    $destParent = Split-Path -Path $dest -Parent
    if (-not (Test-Path -LiteralPath $destParent)) {
        New-Item -ItemType Directory -Path $destParent -Force | Out-Null
    }
    Move-Item -LiteralPath $o -Destination $dest -Force
}

# 空ディレクトリ片付け
foreach ($dir in $manifest.managedScope.directories) {
    $full = Join-Path $base $dir
    if (-not (Test-Path -LiteralPath $full)) { continue }
    Get-ChildItem -LiteralPath $full -Recurse -Directory -Force |
        Sort-Object { $_.FullName.Length } -Descending |
        Where-Object { -not (Get-ChildItem -LiteralPath $_.FullName -Force) } |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force }
}

Write-Host ""
Write-Host ("Moved {0} orphan(s) to: .backup\{1}\orphans\" -f $orphans.Count, $ts) -ForegroundColor Green
Write-Host "If something was moved by mistake, you can restore from there."
