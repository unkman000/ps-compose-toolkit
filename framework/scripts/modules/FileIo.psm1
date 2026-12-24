# FileIo.psm1 - file Import/Export used by jobs (the Import/Export of Import-Transfer-Export)
# Get-FileRows / Save-FileRows dispatch by extension. CSV = native, Excel = ACE OleDb (no new installs).

# ponytail: BOM-less CSV is decoded as Shift_JIS (Japanese Excel default); strict UTF-8 tried first.
function Get-FileText([string]$Path) {
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        return [System.Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3)
    }
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        return [System.Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2)
    }
    try {
        $strict = New-Object System.Text.UTF8Encoding($false, $true)
        return $strict.GetString($bytes)
    } catch {
        return [System.Text.Encoding]::GetEncoding(932).GetString($bytes)
    }
}

function Convert-DataTableToRows([System.Data.DataTable]$Table) {
    $rows = @()
    foreach ($r in $Table.Rows) {
        $h = [ordered]@{}
        foreach ($c in $Table.Columns) {
            $v = $r[$c.ColumnName]
            $h[$c.ColumnName] = if ($v -is [DBNull]) { $null } else { $v }
        }
        $rows += [PSCustomObject]$h
    }
    $rows
}

function Get-FileRows {
    <#
    .SYNOPSIS
        CSV / Excel(xlsx) を読み、同一形式(オブジェクト配列)で返す
    .EXAMPLE
        $rows = Get-FileRows 'C:\data\import.csv'
    #>
    param([Parameter(Mandatory=$true)][string]$Path)
    if (!(Test-Path -LiteralPath $Path)) { throw "file not found: $Path" }
    switch ([System.IO.Path]::GetExtension($Path).ToLower()) {
        '.csv' {
            $text = Get-FileText $Path
            $lines = $text -split "`r`n|`n"
            ,$lines | Where-Object { $_ -ne '' } | ConvertFrom-Csv
        }
        '.xlsx' {
            $cs = "Provider=Microsoft.ACE.OLEDB.16.0;Data Source=$Path;Extended Properties='Excel 12.0 Xml;HDR=YES;IMEX=1'"
            $conn = New-Object System.Data.OleDb.OleDbConnection $cs
            try {
                $conn.Open()
                $sheet = $null
                foreach ($t in $conn.GetSchema('Tables').Rows) {
                    # real worksheets end with '$'; named ranges don't - prefer the sheet
                    if ([string]$t['TABLE_TYPE'] -eq 'TABLE' -and [string]$t['TABLE_NAME'].EndsWith('$')) {
                        $sheet = [string]$t['TABLE_NAME']; break
                    }
                }
                if (!$sheet) { throw "no sheet found in $Path" }
                $cmd = $conn.CreateCommand()
                $cmd.CommandText = "SELECT * FROM [$sheet]"
                $da = New-Object System.Data.OleDb.OleDbDataAdapter $cmd
                $dt = New-Object System.Data.DataTable
                [void]$da.Fill($dt)
                Convert-DataTableToRows $dt
            } finally { $conn.Close() }
        }
        default { throw "unsupported extension: $Path (csv/xlsx only)" }
    }
}

function Save-FileRows {
    <#
    .SYNOPSIS
        オブジェクト配列を CSV / Excel(xlsx) として書き出す(既存ファイルは上書き)
    .EXAMPLE
        Save-FileRows 'C:\data\report.csv' $rows
    .NOTES
        列は最初の行のキー順(できれば [ordered])。ponytail: xlsx の列は VARCHAR(255) - 長文はCSVを使う
    #>
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)]$Rows
    )
    $rowsArr = @($Rows)
    $dir = Split-Path $Path -Parent
    if ($dir -and !(Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    switch ([System.IO.Path]::GetExtension($Path).ToLower()) {
        '.csv' {
            $rowsArr | Export-Csv -LiteralPath $Path -NoTypeInformation -Encoding UTF8
        }
        '.xlsx' {
            if ($rowsArr.Count -eq 0) { throw 'no rows to write' }
            if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
            $first = $rowsArr[0]
            $names = if ($first -is [System.Collections.IDictionary]) { @($first.Keys) } else { @($first.PSObject.Properties.Name) }
            $cols = ($names | ForEach-Object { "[$_] VARCHAR(255)" }) -join ', '
            # ACE creates the workbook file itself on first CREATE TABLE - no ADOX needed
            $cs = "Provider=Microsoft.ACE.OLEDB.16.0;Data Source=$Path;Extended Properties='Excel 12.0 Xml;HDR=YES'"
            $conn = New-Object System.Data.OleDb.OleDbConnection $cs
            try {
                $conn.Open()
                $sheet = $names[0]
                $cmd = $conn.CreateCommand()
                $cmd.CommandText = "CREATE TABLE [$sheet] ($cols)"
                [void]$cmd.ExecuteNonQuery(); $cmd.Dispose()
                foreach ($r in $rowsArr) {
                    $vals = @(); foreach ($n in $names) { $v = if ($first -is [System.Collections.IDictionary]) { $r[$n] } else { $r.$n }; $vals += $(if ($null -eq $v) { [DBNull]::Value } else { [string]$v }) }
                    $cmd = $conn.CreateCommand()
                    $cmd.CommandText = "INSERT INTO [$sheet] ($( ($names | ForEach-Object { "[$_]" }) -join ', ' )) VALUES ($( ($names | ForEach-Object { '?' }) -join ', ' ))"
                    foreach ($v in $vals) {
                        $p = $cmd.Parameters.Add((New-Object System.Data.OleDb.OleDbParameter))
                        $p.Value = $v
                    }
                    [void]$cmd.ExecuteNonQuery(); $cmd.Dispose()
                }
            } finally { $conn.Close() }
        }
        default { throw "unsupported extension: $Path (csv/xlsx only)" }
    }
}

Export-ModuleMember -Function Get-FileRows, Save-FileRows
