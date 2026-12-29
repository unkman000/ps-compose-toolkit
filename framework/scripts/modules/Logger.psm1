# Logger.psm1 - Write-AppLog: business log to T_Log (DB), fallback to logs/YYYY-MM-DD.log
# The log screen (forms/log.json) reads T_Log via sql/select_log.sql - DB logging keeps it working unchanged.

function Write-AppLog {
    <#
    .SYNOPSIS
        業務ログを記録する。DB接続があれば T_Log へ、無ければ logs/日付.log へ書く
    .EXAMPLE
        Write-AppLog -Source 'import-sales' -Level 'INFO' -Message '10 rows imported'
    #>
    param(
        [string]$Source = 'App',
        [ValidateSet('DEBUG', 'INFO', 'WARN', 'ERROR')][string]$Level = 'INFO',
        [string]$Message = ''
    )
    $stamp = Get-Date

    $cn = $null
    if ($null -ne $global:Cn) { $cn = $global:Cn }
    elseif ($global:DbPath -and (Test-Path -LiteralPath $global:DbPath)) {
        # standalone runs (Task Scheduler) get a short-lived connection
        try { $cn = New-Object System.Data.OleDb.OleDbConnection "Provider=Microsoft.ACE.OLEDB.16.0;Data Source=$($global:DbPath)"; $cn.Open() } catch { $cn = $null }
    }

    if ($cn) {
        try {
            $cmd = $cn.CreateCommand()
            $cmd.CommandText = 'INSERT INTO [T_Log] ([Timestamp], [Level], [Source], [Message]) VALUES (?, ?, ?, ?)'
            # typed params: untyped ones make ACE throw "data type mismatch" on DATETIME columns
            $vals = @($stamp, $Level, $Source, $Message)
            $types = @([System.Data.OleDb.OleDbType]::Date, [System.Data.OleDb.OleDbType]::VarChar, [System.Data.OleDb.OleDbType]::VarChar, [System.Data.OleDb.OleDbType]::LongVarWChar)
            for ($i = 0; $i -lt 4; $i++) {
                $p = $cmd.Parameters.Add((New-Object System.Data.OleDb.OleDbParameter))
                $p.OleDbType = $types[$i]
                $p.Value = $vals[$i]
            }
            [void]$cmd.ExecuteNonQuery(); $cmd.Dispose()
            if ($cn -ne $global:Cn) { $cn.Close() }
            return
        } catch {
            if ($cn -ne $global:Cn) { try { $cn.Close() } catch { Write-Verbose ("cn close failed: " + $_.Exception.Message) } }
            # fall through to file
        }
    }

    # file fallback
    try {
        $dir = if ($global:BaseDir) { Join-Path $global:BaseDir 'logs' } else { Join-Path $PSScriptRoot '..\..\logs' }
        if (!(Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2} {3}' -f $stamp, $Level, $Source, $Message
        Add-Content -LiteralPath (Join-Path $dir ('{0:yyyy-MM-dd}.log' -f $stamp)) -Value $line -Encoding UTF8
    } catch { Write-Verbose ("file log write failed: " + $_.Exception.Message) }
}

Export-ModuleMember -Function Write-AppLog
