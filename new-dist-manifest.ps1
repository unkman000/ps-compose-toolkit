# new-dist-manifest.ps1 - 配布ZIP用のMANIFEST.jsonを生成する(pack.cmdから呼び出す)
#
# ZIP と staging ディレクトリ(dist\MyApp_<version>\)の実体から、
# 配布スコープに限定した MANIFEST.json を生成し、staging と ZIP の両方に書き込む。
# これにより apply.ps1 の期待ファイル一覧が ZIP 内容と完全一致し、
# Launcher.exe やユーザーデータがオーファン隔離されることを防ぐ。
#
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File new-dist-manifest.ps1 -RepoRoot <repo>

param(
    [string]$RepoRoot = (Split-Path -Parent $PSCommandPath)
)

$ErrorActionPreference = 'Stop'

$distDir = Join-Path $RepoRoot 'dist'
Write-Host ("[debug] RepoRoot=[$RepoRoot] distDir=[$distDir] exists=" + (Test-Path -LiteralPath $distDir))
if (-not (Test-Path -LiteralPath $distDir)) { throw "dist/ not found: $distDir" }

# 最新の staging ディレクトリ(dist\MyApp_X.Y.Z)を探す
$staging = Get-ChildItem -LiteralPath $distDir -Directory |
    Where-Object { $_.Name -like 'MyApp_*' } |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $staging) { throw "staging directory (dist\MyApp_*) not found" }

# 最新の ZIP を探す(MSBuild が生成したもの)
$zip = Get-ChildItem -LiteralPath $distDir -File -Filter '*.zip' |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $zip) { throw "zip not found in $distDir" }

$version = $staging.Name -replace '^MyApp_', ''

# staging 内の全ファイルを列挙(MANIFEST.json 自身と data/ は除外)
# - data/ はユーザーデータ領域(実行時に accdb が生成される)のため
#   managedScope に入れると apply.ps1 が accdb をオーファン隔離する(preservedPaths は未実装のため)
$files = @()
$dirs = New-Object 'System.Collections.Generic.HashSet[string]'
Get-ChildItem -LiteralPath $staging.FullName -Recurse -File |
    Where-Object { $_.Name -ne 'MANIFEST.json' -and $_.FullName -notmatch '\\data\\' } |
    ForEach-Object {
        $rel = [System.IO.Path]::GetFullPath($_.FullName).Substring(
            [System.IO.Path]::GetFullPath($staging.FullName).Length).TrimStart('\').Replace('\', '/')
        # Get-FileHash が環境によって利用できないため .NET を直接使用
        $shaAlg = [System.Security.Cryptography.SHA256]::Create()
        try {
            $sha = [BitConverter]::ToString($shaAlg.ComputeHash([System.IO.File]::ReadAllBytes($_.FullName))).Replace('-', '').ToLowerInvariant()
        } finally { $shaAlg.Dispose() }
        $files += [ordered]@{ path = $rel; size = $_.Length; sha256 = $sha }
        $d = Split-Path $rel -Parent
        if ($d) { [void]$dirs.Add($d) }
    }

# managedScope: アプリコードのディレクトリ + ルートの実ファイル名(明示指定がパターンより安全)
$rootNames = @($files | ForEach-Object { ($_.path -split '/')[0] } | Where-Object { $_ -notmatch '/' } | Sort-Object -Unique)
$rootFiles = @($rootNames | Where-Object { $_ -match '\.' }) + @('MANIFEST.json')
$dirList = @($dirs | Sort-Object)

$manifest = [ordered]@{
    version         = $version
    generatedAt     = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    managedScope    = [ordered]@{
        directories = $dirList
        rootFiles   = $rootFiles
    }
    # data/ はスコープ外(ユーザーデータ領域。preservedPaths は apply.ps1 未実装のため記載しない)
    files           = $files
}

$json = $manifest | ConvertTo-Json -Depth 6
$manifestPath = Join-Path $staging.FullName 'MANIFEST.json'
[System.IO.File]::WriteAllText($manifestPath, $json, (New-Object System.Text.UTF8Encoding($true)))

# ZIP にも MANIFEST.json を追加/更新
Add-Type -AssemblyName System.IO.Compression.FileSystem
$update = [System.IO.Compression.ZipFile]::Open($zip.FullName, 'Update')
try {
    $existing = $update.GetEntry('MANIFEST.json')
    if ($existing) { $existing.Delete() }
    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
        $update, $manifestPath, 'MANIFEST.json') | Out-Null
}
finally { $update.Dispose() }

Write-Host ("dist MANIFEST generated: {0} files, scope dirs=[{1}] root=[{2}]" -f
    $files.Count, ($dirList -join ','), ($rootFiles -join ','))
