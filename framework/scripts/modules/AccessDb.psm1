Add-Type -AssemblyName System.Data

function New-AccessConnection {
    param(
        [Parameter(Mandatory=$true)][string]$DbPath,
        [string]$Provider = 'Microsoft.ACE.OLEDB.16.0'
    )
    $cs = "Provider=$Provider;Data Source=$DbPath;Persist Security Info=False;"
    $cn = New-Object System.Data.OleDb.OleDbConnection $cs
    $cn.Open()
    return $cn
}

function Invoke-AccessQuery {
    param(
        [Parameter(Mandatory=$true)][System.Data.OleDb.OleDbConnection]$Connection,
        [Parameter(Mandatory=$true)][string]$Sql,
        $Parameters = $null
    )
    $cmd = $Connection.CreateCommand()
    $cmd.CommandText = $Sql
    Add-ParametersToCommand -Command $cmd -Parameters $Parameters
    $da = New-Object System.Data.OleDb.OleDbDataAdapter $cmd
    $dt = New-Object System.Data.DataTable
    [void]$da.Fill($dt)
    return ,$dt
}

function Invoke-AccessNonQuery {
    param(
        [Parameter(Mandatory=$true)][System.Data.OleDb.OleDbConnection]$Connection,
        [Parameter(Mandatory=$true)][string]$Sql,
        $Parameters = $null,
        [System.Data.OleDb.OleDbTransaction]$Transaction = $null   # v0.0.9: Sync-Workflows 等のトランザクション用(省略可)
    )
    $cmd = $Connection.CreateCommand()
    $cmd.CommandText = $Sql
    if ($Transaction) { $cmd.Transaction = $Transaction }
    Add-ParametersToCommand -Command $cmd -Parameters $Parameters
    return $cmd.ExecuteNonQuery()
}

function Add-ParametersToCommand {
    # typed parameters: untyped params make ACE 16.0 throw "data type mismatch" on DATETIME/YESNO columns
    param($Command, $Parameters)
    if ($null -eq $Parameters) { return }

    function Add-One($Value) {
        $p = $Command.Parameters.Add((New-Object System.Data.OleDb.OleDbParameter))
        if ($null -eq $Value) {
            $p.OleDbType = [System.Data.OleDb.OleDbType]::VarChar
            $p.Value = [DBNull]::Value
            return
        }
        switch -Regex ($Value.GetType().Name) {
            '^Boolean$'                    { $p.OleDbType = [System.Data.OleDb.OleDbType]::Boolean }
            '^DateTime$'                   { $p.OleDbType = [System.Data.OleDb.OleDbType]::Date }
            '^(Int16|Int32)$'              { $p.OleDbType = [System.Data.OleDb.OleDbType]::Integer }
            '^(Int64|Double|Single|Decimal)$' { $p.OleDbType = [System.Data.OleDb.OleDbType]::Double }
            '^String$'                     { $p.OleDbType = [System.Data.OleDb.OleDbType]::VarWChar }
            default                        { $p.OleDbType = [System.Data.OleDb.OleDbType]::Variant }
        }
        $p.Value = $Value
    }

    if ($Parameters -is [System.Collections.IDictionary]) {
        foreach ($k in $Parameters.Keys) { Add-One $Parameters[$k] }
    } elseif ($Parameters -is [System.Collections.IEnumerable] -and -not ($Parameters -is [string])) {
        foreach ($v in $Parameters) { Add-One $v }
    } else {
        Add-One $Parameters
    }
}

# --- v0.0.8 additions: store initialization, provider fallback, upsert ---
# (add-only contract growth: existing functions untouched)

# ponytail: PS5.1 gotcha - Hashtable.PSObject.Properties lists .NET props (IsReadOnly...), NOT entries
function Get-Entries($Obj) {
    if ($Obj -is [System.Collections.IDictionary]) {
        foreach ($e in $Obj.GetEnumerator()) {
            [PSCustomObject]@{ Name = [string]$e.Key; Value = $e.Value }
        }
    } else {
        $Obj.PSObject.Properties
    }
}

function Get-Ident([string]$Name) {
    '[' + ($Name -replace ']', ']]') + ']'
}

# app.json field type -> Access DDL type
function Get-DDLType([string]$Type) {
    switch ($Type) {
        'number' { 'DOUBLE' }
        'date'   { 'DATETIME' }
        'bool'   { 'YESNO' }
        'lookup' { 'LONG' }
        default  { 'VARCHAR(255)' }
    }
}

# ACE OLEDB providers to try, in order (16.0 ships with M365/Office, 12.0 with the redistributable)
$script:AccessProviders = @('Microsoft.ACE.OLEDB.16.0', 'Microsoft.ACE.OLEDB.12.0')

function Initialize-Store {
    <#
    .SYNOPSIS
        accdb が無ければ生成し、基本DDL(T_Log等)と app.json のテーブル/列を同期する(追加のみ)
    .EXAMPLE
        Initialize-Store -DbPath 'C:\app\data\ITE.accdb' -AppJson $merged
    #>
    param(
        [Parameter(Mandatory=$true)][string]$DbPath,
        $AppJson = $null
    )
    $dir = Split-Path $DbPath -Parent
    if (!(Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    if (!(Test-Path -LiteralPath $DbPath)) {
        $created = $false
        $lastErr = $null
        foreach ($p in $script:AccessProviders) {
            $cat = $null
            try {
                $cat = New-Object -ComObject ADOX.Catalog
                [void]$cat.Create("Provider=$p;Data Source=$DbPath")
                $cat.ActiveConnection.Close()
                $created = $true
                break
            } catch { $lastErr = $_ } finally {
                if ($cat) { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($cat) }
            }
        }
        if (!$created) { throw "accdb create failed (need ACE OLEDB 16.0/12.0): $lastErr" }
    }

    # base DDL: tables the framework expects (add-only; never drop/rename)
    # NOTE: bracket every identifier - e.g. Parameters is an Access reserved word
    $baseTables = @{
        'T_Log'         = @('[Timestamp] DATETIME', '[Level] VARCHAR(20)', '[Source] VARCHAR(100)', '[Message] LONGTEXT')
        'M_Workflow'    = @('[WorkflowId] VARCHAR(50) PRIMARY KEY', '[Name] VARCHAR(100)', '[IsActive] YESNO')
        'M_WorkflowStep' = @('[StepId] AUTOINCREMENT PRIMARY KEY', '[WorkflowId] VARCHAR(50)', '[StepOrder] LONG', '[ActionName] VARCHAR(100)', '[Parameters] LONGTEXT', '[Note] VARCHAR(255)', '[IsActive] YESNO', '[ValidFrom] DATETIME', '[ValidTo] DATETIME')
    }

    $conn = New-AccessConnection -DbPath $DbPath
    try {
        $existing = @{}
        foreach ($t in $conn.GetSchema('Tables').Rows) {
            if ([string]$t['TABLE_TYPE'] -eq 'TABLE') { $existing[[string]$t['TABLE_NAME']] = $true }
        }

        $defs = @{}
        foreach ($k in $baseTables.Keys) { $defs[$k] = $baseTables[$k] }
        if ($AppJson -and $AppJson.tables) {
            foreach ($prop in (Get-Entries $AppJson.tables)) {
                $defs[$prop.Name] = @($prop.Value.fields | ForEach-Object { '{0} {1}' -f (Get-Ident $_.name), (Get-DDLType $_.type) })
            }
        }

        foreach ($name in $defs.Keys) {
            if (!$existing.ContainsKey($name)) {
                # prepend a generic Id autonumber ONLY when the definition has no PK/auto field of its own
                $hasOwnPk = ($defs[$name] | Where-Object { $_ -match 'AUTOINCREMENT|PRIMARY KEY' })
                $cols = @()
                if (!$hasOwnPk) { $cols += 'Id AUTOINCREMENT PRIMARY KEY' }
                $cols += $defs[$name]
                $cmd = $conn.CreateCommand()
                $cmd.CommandText = 'CREATE TABLE {0} ({1})' -f (Get-Ident $name), ($cols -join ', ')
                [void]$cmd.ExecuteNonQuery(); $cmd.Dispose()
            } else {
                # add-only column sync
                $cmd = $conn.CreateCommand()
                $cmd.CommandText = 'SELECT * FROM {0} WHERE 1=0' -f (Get-Ident $name)
                $r = $cmd.ExecuteReader()
                $have = @{}
                for ($i = 0; $i -lt $r.FieldCount; $i++) { $have[$r.GetName($i)] = $true }
                $r.Close(); $cmd.Dispose()
                foreach ($col in $defs[$name]) {
                    if ($col -match '^\s*\[?([^\]\s]+)\]?') {
                        $colName = $Matches[1]
                        if (!$have.ContainsKey($colName)) {
                            $cmd = $conn.CreateCommand()
                            $cmd.CommandText = 'ALTER TABLE {0} ADD COLUMN {1}' -f (Get-Ident $name), $col
                            [void]$cmd.ExecuteNonQuery(); $cmd.Dispose()
                        }
                    }
                }
            }
        }
    } finally { $conn.Close() }
    $DbPath
}

function Merge-Row {
    <#
    .SYNOPSIS
        キーで引き当てて UPDATE / 無ければ INSERT (Access に MERGE 構文が無いため全ジョブの upsert はここを通る)
    .EXAMPLE
        Merge-Row -Table 'customers' -KeyField 'Name' -Row @{ Name='山田'; Amount=1 }
    #>
    param(
        $Connection = $null,
        [Parameter(Mandatory=$true)][string]$Table,
        [Parameter(Mandatory=$true)][string]$KeyField,
        [Parameter(Mandatory=$true)]$Row
    )
    if ($null -eq $Connection) {
        if ($null -eq $global:Cn) { throw "No DB connection. Provide -Connection or set `$global:Cn" }
        $Connection = $global:Cn
    }

    $names = @($Row.Keys)
    $plist = @()
    foreach ($n in $names) { $plist += $(if ($null -eq $Row[$n]) { [DBNull]::Value } else { $Row[$n] }) }

    $key = $Row[$KeyField]
    $sqlFind = 'SELECT Id FROM {0} WHERE {1} = ?' -f (Get-Ident $Table), (Get-Ident $KeyField)
    $found = Invoke-AccessQuery -Connection $Connection -Sql $sqlFind -Parameters @([string]$key)

    if ($found.Rows.Count -gt 0) {
        $id = [int]$found.Rows[0].Id
        $sql = 'UPDATE {0} SET {1} WHERE Id = ?' -f (Get-Ident $Table),
            (($names | ForEach-Object { '{0} = ?' -f (Get-Ident $_) }) -join ', ')
        $plist += $id
        [void](Invoke-AccessNonQuery -Connection $Connection -Sql $sql -Parameters $plist)
        $id
    } else {
        $sql = 'INSERT INTO {0} ({1}) VALUES ({2})' -f (Get-Ident $Table),
            (($names | ForEach-Object { Get-Ident $_ }) -join ', '),
            (($names | ForEach-Object { '?' }) -join ', ')
        [void](Invoke-AccessNonQuery -Connection $Connection -Sql $sql -Parameters $plist)
        [int](Invoke-AccessQuery -Connection $Connection -Sql 'SELECT @@IDENTITY').Rows[0][0]
    }
}

function Get-LookupRows {
    <#
    .SYNOPSIS
        lookup 用の選択肢 (Id + 表示列) を返す
    .EXAMPLE
        Get-LookupRows -Table 'prefs' -DisplayColumn 'Name'
    #>
    param(
        $Connection = $null,
        [Parameter(Mandatory=$true)][string]$Table,
        [Parameter(Mandatory=$true)][string]$DisplayColumn
    )
    if ($null -eq $Connection) {
        if ($null -eq $global:Cn) { throw "No DB connection. Provide -Connection or set `$global:Cn" }
        $Connection = $global:Cn
    }
    $sql = 'SELECT [Id], {1} FROM {0} ORDER BY {1}' -f (Get-Ident $Table), (Get-Ident $DisplayColumn)
    return (Invoke-AccessQuery -Connection $Connection -Sql $sql)
}

Export-ModuleMember -Function New-AccessConnection, Invoke-AccessQuery, Invoke-AccessNonQuery, Initialize-Store, Merge-Row, Get-LookupRows
