# self-check for Logger.psm1 (Task 3)
# run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\check-logger.ps1
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'framework\scripts\modules\Logger.psm1') -Force
Import-Module (Join-Path $root 'framework\scripts\modules\AccessDb.psm1') -Force

$tmpDb = Join-Path $env:TEMP 'ite_logger_check.accdb'
$tmpBase = Join-Path $env:TEMP ('ite_logger_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
Remove-Item $tmpDb -Force -ErrorAction SilentlyContinue
Remove-Item $tmpBase -Recurse -Force -ErrorAction SilentlyContinue

try {
    # --- 1. no DB, no BaseDir set yet -> file fallback into $tmpBase/logs ---
    $global:BaseDir = $tmpBase
    Remove-Item Variable:global:DbPath -ErrorAction SilentlyContinue
    $global:DbPath = Join-Path $tmpBase 'nonexistent.accdb'   # unreachable DB -> fallback
    Write-AppLog -Source 'test' -Level 'WARN' -Message 'fallback message'
    $logFile = Join-Path (Join-Path $tmpBase 'logs') ('{0:yyyy-MM-dd}.log' -f (Get-Date))
    if (!(Test-Path $logFile)) { throw 'file fallback log missing' }
    if ((Get-Content $logFile -Raw) -notmatch 'fallback message') { throw 'file fallback content missing' }

    # --- 2. with DB -> row lands in T_Log ---
    $global:DbPath = $tmpDb
    Initialize-Store -DbPath $tmpDb | Out-Null
    $global:Cn = New-AccessConnection -DbPath $tmpDb
    Write-AppLog -Source 'check-logger' -Level 'INFO' -Message 'db message 123'
    Write-AppLog -Source 'check-logger' -Level 'ERROR' -Message 'db message err'
    $dt = Invoke-AccessQuery -Connection $global:Cn -Sql 'SELECT [Level], [Source], [Message] FROM [T_Log] ORDER BY [Timestamp]'
    if ($dt.Rows.Count -lt 2) { throw "T_Log rows: $($dt.Rows.Count)" }
    if ([string]$dt.Rows[$dt.Rows.Count - 2]['Message'] -ne 'db message 123') { throw 'db log content mismatch' }

    # --- 3. select_log.sql (the log screen query) works against what we wrote ---
    Import-Module (Join-Path $root 'framework\scripts\modules\SqlLoader.psm1') -Force
    $sql = Get-SqlText -SqlDir (Join-Path $root 'framework\sql') -Name 'select_log'
    $dt2 = Invoke-AccessQuery -Connection $global:Cn -Sql $sql -Parameters @('%', 'ALL', 'ALL')
    if ($dt2.Rows.Count -lt 2) { throw 'select_log query failed' }

    $global:Cn.Close(); $global:Cn = $null
    Write-Host 'TASK3 CHECK: ALL PASS'
} finally {
    Remove-Item $tmpDb -Force -ErrorAction SilentlyContinue
    Remove-Item $tmpBase -Recurse -Force -ErrorAction SilentlyContinue
}
