# apps/sample/scripts/actions/Transfer-Customers.ps1
# Workflow Action: 検証 + DB反映(Merge-Row upsert)。エラー行は skip + WARN ログ。
function global:Transfer-Customers {
    <#
    .SYNOPSIS
        Workflow Action: $Context.RawRows を検証し customers テーブルへ upsert、$Context.OutRows を作る
    #>
    param([hashtable]$Context = @{})

    $raw = @($Context['RawRows'])
    $out = @(); $ok = 0; $skip = 0; $i = 0
    foreach ($r in $raw) {
        $i++
        $name = ''
        if ($r.PSObject.Properties['Name']) { $name = ([string]$r.PSObject.Properties['Name'].Value).Trim() }
        try {
            if (-not $name) { throw 'Name が空です' }
            $amount = 0.0
            $rawAmount = ''
            if ($r.PSObject.Properties['Amount']) { $rawAmount = [string]$r.PSObject.Properties['Amount'].Value }
            if (-not [double]::TryParse($rawAmount, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$amount)) {
                throw "Amount が数値ではありません: '$rawAmount'"
            }
            $null = Merge-Row -Table 'customers' -KeyField 'Name' -Row @{ Name = $name; Amount = $amount }
            $out += [PSCustomObject][ordered]@{ Row = $i; Name = $name; Amount = $amount; Status = 'OK' }
            $ok++
        } catch {
            Write-AppLog -Source 'Transfer-Customers' -Level 'WARN' -Message "row ${i} skipped: $_"
            $out += [PSCustomObject][ordered]@{ Row = $i; Name = $name; Amount = ''; Status = "SKIP: $_" }
            $skip++
        }
    }
    $Context['OutRows']   = $out
    $Context['OkCount']   = $ok
    $Context['SkipCount'] = $skip
    Write-AppLog -Source 'Transfer-Customers' -Level 'INFO' -Message "ok=$ok skip=$skip"
}
