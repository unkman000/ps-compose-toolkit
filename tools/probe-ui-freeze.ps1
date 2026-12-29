# probe-ui-freeze.ps1 - ジョブ実行中の UI 固まりを計測(非同期化の採否材料)
# 使い方(アプリを本ツールが起動・終了する):
#   tools/probe-ui-freeze.ps1 -Rows 10000
# 方式(実測で判明した制約への対応):
#   - UIA の Invoke は UI スレッドが塞がっている間「呼び出し元ごとブロック」する(これ自体が固まりの証拠)
#   - そこで、応答性の監視は「独立したウォッチドッグ プロセス」に任せる(SendMessageTimeout(WM_NULL) を
#     500ms 間隔で記録。タスクマネージャの「応答なし」検出と同じ原理)
#   - メインスクリプトは UIA でジョブを選択して実行(ブロックされる=ジョブ完了待ち)し、
#     戻った後にウォッチドッグの記録から固まり時間を算出する
# 出力: 実行全体時間 / 固まっていた時間 / 最長連続固まり / 固まり区間数
param(
    [int]$Rows = 10000,
    [int]$InvalidRows = 5,
    [int]$ProbeTimeoutMs = 2000
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

$repo = Split-Path $PSScriptRoot -Parent

# 0) 大量データ CSV を生成(check-contracts の fixture と同じ形式+大量行)
$inCsv = Join-Path $repo 'data\in\customers.csv'
$inBak = $null
if (Test-Path -LiteralPath $inCsv) { $inBak = $inCsv + '.measure-bak'; Move-Item -LiteralPath $inCsv -Destination $inBak -Force }
New-Item -ItemType Directory -Path (Split-Path $inCsv -Parent) -Force | Out-Null
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('Name,Amount')
$inv = [System.Globalization.CultureInfo]::InvariantCulture
for ($i = 1; $i -le $Rows; $i++) { $lines.Add(('計測顧客{0:D6},{1}' -f $i, ($i * 1.5).ToString($inv))) }
for ($i = 1; $i -le $InvalidRows; $i++) { $lines.Add(('不正顧客{0},abc' -f $i)) }
[IO.File]::WriteAllLines($inCsv, $lines)
Write-Host ("fixture: " + ($Rows + $InvalidRows) + " rows")

# 1) アプリを起動。DB は一時パスに新規初期化し、実データには触れない(data.accdb は同梱されないためコピーもしない)
$probeDb = Join-Path $env:TEMP ('ui-freeze-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.accdb')
foreach ($m in 'AccessDb','SqlLoader','FolderPicker','WpfBuilder','WorkflowRunner','FileIo','Logger','AppLoader') {
    Import-Module (Join-Path $repo "framework\scripts\modules\$m.psm1") -Force -Global
}
Initialize-Store -DbPath $probeDb -AppJson @() | Out-Null
$appLog = Join-Path $env:TEMP ('ui-freeze-app-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.log')
$app = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File',
    (Join-Path $repo 'framework\scripts\main.ps1'),
    '-DbPath', $probeDb, '-SqlDir', (Join-Path $repo 'framework\sql'),
    '-FormsDir', (Join-Path $repo 'framework\forms'),
    '-ConfigPath', (Join-Path $repo 'framework\config\app.config.json'),
    '-BaseDir', $repo) -PassThru -RedirectStandardOutput $appLog -RedirectStandardError ($appLog + '.err')
$root = [System.Windows.Automation.AutomationElement]::RootElement
$win = $null
$deadline = (Get-Date).AddSeconds(30)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 500
    $win = $root.FindFirst([System.Windows.Automation.TreeScope]::Children,
        (New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::NameProperty, '業務メニュー (WPF)')))
    if ($win) { break }
}
if (-not $win) { throw 'menu window not found in 30s' }
$hwnd = [IntPtr]$win.Current.NativeWindowHandle
Write-Host ("menu window: " + $win.Current.Name + " hwnd=" + $hwnd)

function Find-Aid([System.Windows.Automation.AutomationElement]$Element, [string]$Id) {
    $Element.FindFirst([System.Windows.Automation.TreeScope]::Descendants,
        (New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::AutomationIdProperty, $Id)))
}

# 2) 顧客CSV取込ジョブを選択して実行
try {
    $cbo = Find-Aid $win 'cboJobs'
    if (-not $cbo) { throw 'cboJobs not found' }
    $exp = $cbo.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern)
    $exp.Expand(); Start-Sleep -Milliseconds 800
    $liCond = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
        [System.Windows.Automation.ControlType]::ListItem)
    $target = $null
    foreach ($it in $cbo.FindAll([System.Windows.Automation.TreeScope]::Descendants, $liCond)) {
        if ($it.Current.Name -eq '顧客CSV取込') { $target = $it; break }
    }
    if (-not $target) { throw 'job item 顧客CSV取込 not found' }
    # UIA SelectionItem は WPF ComboBox で選択が定着しない事がある(実測)ため、
    # 人の操作と同じキーボード操作(展開→↓↓→Enter)で選ぶ。項目順: 挨拶(0)/RPA実証(1)/顧客CSV取込(2)
    $cbo.SetFocus()
    Start-Sleep -Milliseconds 300
    $exp.Expand(); Start-Sleep -Milliseconds 800
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.SendKeys]::SendWait('{DOWN}{DOWN}{ENTER}')
    Start-Sleep -Milliseconds 800
    # collapse 後に新しいツリーから選択結果を検証(古い要素のキャッシュ値を避ける)
    $hit2 = $null
    foreach ($it in $cbo.FindAll([System.Windows.Automation.TreeScope]::Descendants, $liCond)) {
        if ($it.Current.Name -eq '顧客CSV取込') { $hit2 = $it; break }
    }
    if (-not $hit2) { throw 'job item lost after keyboard selection' }
    $selPat = $hit2.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)
    if (-not $selPat.Current.IsSelected) { throw 'keyboard selection did not stick' }
    Write-Host 'job selected: 顧客CSV取込'

    # 3) ウォッチドッグ起動(独立プロセスで 500ms 間隔に応答性を CSV 記録)
    $wdFile = Join-Path $env:TEMP ('ui-freeze-wd-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.csv')
    [IO.File]::WriteAllText($wdFile, "t,hung`r`n")
    $wdCmd = @"
Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class HP { [DllImport('user32.dll', SetLastError=true)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, IntPtr l, uint f, uint t, out IntPtr r); }'
`$sw = [Diagnostics.Stopwatch]::StartNew()
`$hwnd = [IntPtr]$hwnd
while (`$sw.Elapsed.TotalSeconds -lt 600) {
    `$t0 = [DateTime]::Now
    [IntPtr]`$res = [IntPtr]::Zero
    `$ok = [HP]::SendMessageTimeout(`$hwnd, [uint32]0, [IntPtr]::Zero, [IntPtr]::Zero, [uint32]2, [uint32]$ProbeTimeoutMs, [ref]`$res)
    `$hung = (`$ok -eq [IntPtr]::Zero)
    `$v = 0; if (`$hung) { `$v = 1 }
    Add-Content -LiteralPath '$wdFile' -Value ((`$sw.ElapsedMilliseconds.ToString()) + ',' + `$v)
    `$rest = 500 - (([DateTime]::Now - `$t0).TotalMilliseconds)
    if (`$rest -gt 0) { Start-Sleep -Milliseconds ([int]`$rest) }
}
"@
    $wdScript = Join-Path $env:TEMP ('ui-freeze-wd-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.ps1')
    [IO.File]::WriteAllText($wdScript, $wdCmd)
    $wd = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $wdScript) -PassThru -WindowStyle Hidden
    Write-Host ("watchdog started pid=" + $wd.Id + " file=" + $wdFile)

    # 4) ジョブ実行(UIA Invoke は完了までブロックする=それ自体が固まり時間の一部として観測される)
    $btn = Find-Aid $win 'btnRun'
    if (-not $btn) { throw 'btnRun not found' }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $btn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
    $sw.Stop()
    Write-Host ("invoke returned in " + $sw.ElapsedMilliseconds + " ms")
    # 診断: 呼び出し直後のステータスを観測(ハンドラが何をしたかの証拠)
    for ($i = 1; $i -le 4; $i++) {
        try { $s = (Find-Aid $win 'lblStatus').Current.Name } catch { $s = '(read failed: ' + $_.Exception.Message + ')' }
        Write-Host ("t+" + $i + "s status: " + $s)
        Start-Sleep -Seconds 1
    }
    # 診断: アプリが書いた T_Log を確認(実行の証跡)
    try {
        $dbgDb = Join-Path $env:TEMP ('tlog-dump-' + [guid]::NewGuid().ToString('N').Substring(0,8) + '.accdb')
        Copy-Item -LiteralPath $probeDb -Destination $dbgDb -Force
        Add-Type -AssemblyName System.Data
        $cn = New-Object System.Data.OleDb.OleDbConnection ('Provider=Microsoft.ACE.OLEDB.12.0;Data Source=' + $dbgDb + ';Mode=Read')
        $cn.Open()
        $da = New-Object System.Data.OleDb.OleDbDataAdapter ('SELECT TOP 8 [Timestamp],[Level],[Source],[Message] FROM [T_Log] ORDER BY [Timestamp] DESC', $cn)
        $da2 = New-Object System.Data.OleDb.OleDbDataAdapter ('SELECT COUNT(*) AS C FROM [customers]', $cn)
        $dt = New-Object System.Data.DataTable
        [void]$da.Fill($dt)
        foreach ($r in $dt.Rows) { Write-Host ('  T_Log: ' + $r['Timestamp'] + ' [' + $r['Level'] + '] ' + $r['Source'] + ': ' + ([string]$r['Message']).Substring(0, [Math]::Min(70, ([string]$r['Message']).Length))) }
        $dt2 = New-Object System.Data.DataTable
        [void]$da2.Fill($dt2)
        Write-Host ('  customers rows in app DB: ' + $dt2.Rows[0]['C'])
        $cn.Close(); $cn.Dispose()
        Remove-Item -LiteralPath $dbgDb -Force -ErrorAction SilentlyContinue
    } catch { Write-Host ('  T_Log dump failed: ' + $_.Exception.Message) }

    # 5) ウォッチドッグ停止+集計
    Stop-Process -Id $wd.Id -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    $samples = @([IO.File]::ReadAllLines($wdFile) | Select-Object -Skip 1 | Where-Object { $_ -match '^\d+,[01]$' })
    $totalMs = 0; $hungMs = 0; $maxHang = 0; $curHang = 0; $intervals = 0
    foreach ($line in $samples) {
        $parts = $line -split ','
        $totalMs += 500
        if ($parts[1] -eq '1') { $hungMs += 500; $curHang += 500; if ($curHang -gt $maxHang) { $maxHang = $curHang } }
        else { if ($curHang -gt 0) { $intervals++ }; $curHang = 0 }
    }
    if ($curHang -gt 0) { $intervals++ }
    Write-Host ('observed: ' + $totalMs + ' ms, hung ' + $hungMs + ' ms (' + [Math]::Round($hungMs * 100.0 / [Math]::Max(1, $totalMs), 1) + '%), max hang ' + $maxHang + ' ms, intervals ' + $intervals)
    $verdict = if ($samples.Count -lt 5) { 'watchdog failure - no conclusion (samples insufficient)' }
               elseif ($totalMs -eq 0) { 'no samples' }
               elseif ($hungMs -gt $totalMs * 0.5) { 'UI freeze dominates - 非同期化の価値が高い' }
               elseif ($hungMs -gt 0) { 'UI freeze detected - 体感に影響' }
               else { 'UI stayed responsive' }
    Write-Host ('verdict: ' + $verdict)

    $outJson = Join-Path $env:TEMP 'ui-freeze-last.json'
    @{ rows = $Rows; invokeMs = $sw.ElapsedMilliseconds; observedMs = $totalMs;
       hungMs = $hungMs; maxHangMs = $maxHang; hangIntervals = $intervals;
       verdict = $verdict; samples = $samples.Count } |
        ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $outJson -Encoding UTF8
    Write-Host ('json written: ' + $outJson)
}
finally {
    # 6) 後片付け: 自分が起動したアプリ/ウォッチドッグ/捨て DB
    foreach ($proc in @($app, $wd)) {
        if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    }
    Start-Sleep -Milliseconds 800
    [System.Data.OleDb.OleDbConnection]::ReleaseObjectPool()
    Remove-Item -LiteralPath $probeDb -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $wdScript -Force -ErrorAction SilentlyContinue
    if ($inBak) { Move-Item -LiteralPath $inBak -Destination $inCsv -Force } else { Remove-Item -LiteralPath $inCsv -Force -ErrorAction SilentlyContinue }
}
