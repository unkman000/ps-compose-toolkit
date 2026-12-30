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
$inBak = "$inCsv.measure-bak"
if (Test-Path -LiteralPath $inBak) {
    if (Test-Path -LiteralPath $inCsv) {
        # 前回異常終了時の退避を改名保存してから、今回の退避を取り直す
        # (-Force なし: 同名があれば失敗で止まる。並行実行での退避上書きを防ぐ)
        Move-Item -LiteralPath $inBak -Destination ("$inBak-prev-" + (Get-Date -Format 'yyyyMMddHHmmss'))
        Move-Item -LiteralPath $inCsv -Destination $inBak -Force
    }
    # 入力が無い場合は既存の退避をこの実行の退避として使う(正常終了時に復元される)
} elseif (Test-Path -LiteralPath $inCsv) {
    Move-Item -LiteralPath $inCsv -Destination $inBak -Force
} else {
    $inBak = $null
}
New-Item -ItemType Directory -Path (Split-Path $inCsv -Parent) -Force | Out-Null
$resCsv = Join-Path $repo 'data\out\customers_result.csv'
$resBak = $null
if (Test-Path -LiteralPath $resCsv) { $resBak = $resCsv + '.measure-bak'; Move-Item -LiteralPath $resCsv -Destination $resBak -Force }
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('Name,Amount')
$inv = [System.Globalization.CultureInfo]::InvariantCulture
for ($i = 1; $i -le $Rows; $i++) { $lines.Add(('計測顧客{0:D6},{1}' -f $i, ($i * 1.5).ToString($inv))) }
for ($i = 1; $i -le $InvalidRows; $i++) { $lines.Add(('不正顧客{0},abc' -f $i)) }
[IO.File]::WriteAllLines($inCsv, $lines)
Write-Host ("fixture: " + ($Rows + $InvalidRows) + " rows")

# 1) リソース変数を先に初期化(起動途中で失敗しても finally で後片付けできるように)
#    注意: $inBak は上で退避済みの参照を保持する必要があるため、ここでは初期化しない
$app = $null; $wd = $null; $wdScript = $null; $probeDb = $null

# 2) アプリを起動。DB は一時パスに新規初期化し、実データには触れない(data.accdb は同梱されないためコピーもしない)
$probeDb = Join-Path $env:TEMP ('ui-freeze-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.accdb')
foreach ($m in 'AccessDb','SqlLoader','FolderPicker','WpfBuilder','WorkflowRunner','FileIo','Logger','AppLoader') {
    Import-Module (Join-Path $repo "framework\scripts\modules\$m.psm1") -Force -Global
}
Initialize-Store -DbPath $probeDb -AppJson @() | Out-Null
$appLog = Join-Path $env:TEMP ('ui-freeze-app-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.log')
$app = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File',
    ('"{0}"' -f (Join-Path $repo 'framework\scripts\main.ps1')),
    '-DbPath', ('"{0}"' -f $probeDb), '-SqlDir', ('"{0}"' -f (Join-Path $repo 'framework\sql')),
    '-FormsDir', ('"{0}"' -f (Join-Path $repo 'framework\forms')),
    '-ConfigPath', ('"{0}"' -f (Join-Path $repo 'framework\config\app.config.json')),
    '-BaseDir', ('"{0}"' -f $repo)) -PassThru -RedirectStandardOutput $appLog -RedirectStandardError ($appLog + '.err')
$root = [System.Windows.Automation.AutomationElement]::RootElement
$win = $null
$deadline = (Get-Date).AddSeconds(30)
# タイトル一致 + 自分が起動した pid で限定(既存の「業務メニュー」ウィンドウを誤って使わない)
$pidCond = New-Object System.Windows.Automation.AndCondition(
    (New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::NameProperty, '業務メニュー (WPF)')),
    (New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ProcessIdProperty, $app.Id)))
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 500
    $win = $root.FindFirst([System.Windows.Automation.TreeScope]::Children, $pidCond)
    if ($win) { break }
}
if (-not $win) { throw ("menu window not found in 30s (pid=" + $app.Id + ")") }
$hwnd = [IntPtr]$win.Current.NativeWindowHandle
Write-Host ("menu window: " + $win.Current.Name + " hwnd=" + $hwnd)

function Find-Aid([System.Windows.Automation.AutomationElement]$Element, [string]$Id) {
    $Element.FindFirst([System.Windows.Automation.TreeScope]::Descendants,
        (New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::AutomationIdProperty, $Id)))
}

$tlogOk = -1   # T_Log から取れない場合は -1(verdict ゲート無効)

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
    # キー入力はフォーカス競合で不定期に失敗する(実測)ため、3 回までリトライする
    Add-Type -AssemblyName System.Windows.Forms
    $selected = $false
    for ($attempt = 1; $attempt -le 3 -and -not $selected; $attempt++) {
        try { $exp.Collapse() } catch { if ($VerbosePreference -ne 'Stop') { Write-Verbose ('collapse skipped: ' + $_.Exception.Message) } }   # ポップアップ未展開時は無視(Stop 指定でも中断させない)
        Start-Sleep -Milliseconds 300
        [void]$cbo.SetFocus()
        Start-Sleep -Milliseconds 300
        $exp.Expand(); Start-Sleep -Milliseconds 800
        [System.Windows.Forms.SendKeys]::SendWait('{DOWN}{DOWN}{ENTER}')
        Start-Sleep -Milliseconds 800
        # 新しいツリーから選択結果を検証(古い要素のキャッシュ値を避ける)
        foreach ($it in $cbo.FindAll([System.Windows.Automation.TreeScope]::Descendants, $liCond)) {
            if ($it.Current.Name -eq '顧客CSV取込') {
                if ($it.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Current.IsSelected) {
                    $selected = $true
                }
                break
            }
        }
        Write-Host ("selection attempt " + $attempt + ": " + $(if ($selected) { 'ok' } else { 'retry' }))
    }
    if (-not $selected) { throw 'job selection failed after 3 attempts (keyboard)' }
    Write-Host 'job selected: 顧客CSV取込'

    # 3) ウォッチドッグ起動(独立プロセスで 500ms 間隔に応答性を CSV 記録)
    $wdFile = Join-Path $env:TEMP ('ui-freeze-wd-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.csv')
    [IO.File]::WriteAllText($wdFile, "t,hung`r`n")
    $wdCmd = @"
Add-Type -TypeDefinition "using System; using System.Runtime.InteropServices; public static class HP { [DllImport(\"user32.dll\", SetLastError=true)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, IntPtr l, uint f, uint t, out IntPtr r); }"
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
    $wd = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $wdScript)) -PassThru -WindowStyle Hidden
    Write-Host ("watchdog started pid=" + $wd.Id + " file=" + $wdFile)

    # 3.5) ウォッチドッグの最初のサンプルを待つ(準備完了前のジョブ開始で観測漏れするのを防ぐ)
    $wdReady = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $wdReady) {
        Start-Sleep -Milliseconds 300
        $n = 0
        try { $n = @([IO.File]::ReadAllLines($wdFile) | Where-Object { $_ -match '^\d+,[01]$' }).Count } catch { if ($VerbosePreference -ne 'Stop') { Write-Verbose ('wd file not ready: ' + $_.Exception.Message) } }   # まだ書かれていないだけ
        if ($n -ge 1) { break }
    }
    Write-Host ("watchdog ready (samples=" + $n + ")")

    # 4) ジョブ実行(UIA Invoke は完了までブロックする=それ自体が固まり時間の一部として観測される)
    # shortcut: ジョブが未処理例外で失敗するとアプリ側がモーダル MessageBox を出し、Invoke が戻らず
    #   集計に進めない。その場合は手動で閉じる(通常の不正行は SKIP になるため発生は稀)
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
        foreach ($r in $dt.Rows) { if ($r['Source'] -eq 'Transfer-Customers' -and ([string]$r['Message']) -match '^ok=(\d+)') { $tlogOk = [int]$Matches[1] } }
        $cn.Close(); $cn.Dispose()
        Remove-Item -LiteralPath $dbgDb -Force -ErrorAction SilentlyContinue
    } catch { Write-Host ('  T_Log dump failed: ' + $_.Exception.Message) }

    # 5) ウォッチドッグ停止+集計
    Stop-Process -Id $wd.Id -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    $samples = @([IO.File]::ReadAllLines($wdFile) | Select-Object -Skip 1 | Where-Object { $_ -match '^\d+,[01]$' })
    # 集計はサンプルのタイムスタンプ差で行う(hung サンプルの計測自体が最大 2s かかるため間隔は一定ではない)
    $totalMs = 0; $hungMs = 0; $maxHang = 0; $curHang = 0; $intervals = 0
    for ($si = 0; $si -lt $samples.Count; $si++) {
        $parts = $samples[$si] -split ','
        $t = [int]$parts[0]
        $nextT = if ($si -lt $samples.Count - 1) { [int]($samples[$si + 1] -split ',')[0] } else { $t }
        $dt = $nextT - $t
        if ($dt -le 0) { continue }   # 最終サンプルや同時刻は計上しない
        $totalMs += $dt
        if ($parts[1] -eq '1') { $hungMs += $dt; $curHang += $dt; if ($curHang -gt $maxHang) { $maxHang = $curHang } }
        else { if ($curHang -gt 0) { $intervals++ }; $curHang = 0 }
    }
    if ($curHang -gt 0) { $intervals++ }
    Write-Host ('observed: ' + $totalMs + ' ms, hung ' + $hungMs + ' ms (' + [Math]::Round($hungMs * 100.0 / [Math]::Max(1, $totalMs), 1) + '%), max hang ' + $maxHang + ' ms, intervals ' + $intervals)
    # 検出限界: SendMessageTimeout のタイムアウト 2 秒未満の停止は hung として検出されない
    # verdict はジョブの完了・取込件数の確認後に出す(T_Log の ok 件数でゲート)
    $verdict = if ($samples.Count -lt 5) { 'watchdog failure - no conclusion (samples insufficient)' }
               elseif ($totalMs -eq 0) { 'no samples' }
               elseif ($tlogOk -ge 0 -and $tlogOk -lt $Rows) { ("job did not import all rows (ok=" + $tlogOk + ") - inconclusive") }
               elseif ($totalMs -lt $sw.ElapsedMilliseconds - 30000) { ("partial observation (watchdog 600s cap ended before the job finished) - inconclusive") }
               elseif ($hungMs -gt $totalMs * 0.5) { 'UI freeze dominates - 非同期化の価値が高い' }
               elseif ($hungMs -gt 0) { 'UI freeze detected - 体感に影響' }
               else { 'UI stayed responsive (detection limit: stalls under 2s are not counted)' }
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
    if ($probeDb) { Remove-Item -LiteralPath $probeDb -Force -ErrorAction SilentlyContinue }
    if ($wdScript) { Remove-Item -LiteralPath $wdScript -Force -ErrorAction SilentlyContinue }
    if ($inBak) { Move-Item -LiteralPath $inBak -Destination $inCsv -Force } else { Remove-Item -LiteralPath $inCsv -Force -ErrorAction SilentlyContinue }
    if ($resBak) { Move-Item -LiteralPath $resBak -Destination $resCsv -Force } else { Remove-Item -LiteralPath $resCsv -Force -ErrorAction SilentlyContinue }
}
