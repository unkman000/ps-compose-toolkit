# apps/rpa-demo/scripts/actions/Invoke-NotepadRpa.ps1
# Workflow Action: UIA による外部アプリ(メモ帳)自動操作の実証。
# 安全設計(CodeRabbit レビュー対応): ユーザーが開いているメモ帳には一切触れない。
#   - 一時ファイルを作り、それを引数にメモ帳を起動 → ウィンドウタイトルに一意マーカーが付く
#   - 終了は対象ウィンドウの WindowPattern.Close() のみ(元に戻して未保存状態を解消してから)
#   - Stop-Process による強制終了は行わない(利用者の未保存編集を守る)
# 学習(実測): Win11 のメモ帳は MSIX アプリで、起動元プロセスとウィンドウ保持プロセスが異なる。
#   pid ベース探索は使えず、タイトル/クラスでの UIA 探索が定石。
function global:Invoke-NotepadRpa {
    <#
    .SYNOPSIS
        専用の一時ファイルでメモ帳を起動し、UIA ValuePattern で文字設定→読み返し→元に戻してクリーンに閉じる
    .EXAMPLE
        Invoke-NotepadRpa -Context $ctx
    #>
    param([hashtable]$Context = @{})

    function Get-RpaWindowByTitle([string]$Needle) {
        # タイトル部分一致でウィンドウを探す(PropertyCondition は完全一致のため列挙して絞り込む)。
        # 列挙中に閉じたウィンドウは Current 取得で ElementNotAvailable になるためスキップする
        $root = [System.Windows.Automation.AutomationElement]::RootElement
        $hits = @()
        foreach ($w in $root.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)) {
            try {
                if ($w.Current.Name -like ("*" + $Needle + "*")) { $hits += $w }
            } catch [System.Windows.Automation.ElementNotAvailableException] {
                continue
            }
        }
        return $hits
    }
    function Get-RpaTextTarget($Window) {
        # 編集領域: 新メモ帳=Document、クラシック=Edit。ロケール非依存にするため ControlType で探す
        foreach ($ct in 'Document', 'Edit') {
            $ctc = New-Object System.Windows.Automation.PropertyCondition(
                [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
                [System.Windows.Automation.ControlType]::$ct)
            $el = $Window.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $ctc)
            if ($el) { return $el }
        }
        return $null
    }

    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes

    $marker = 'rpa-spike-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $tmpFile = Join-Path $env:TEMP ($marker + '.txt')
    Set-Content -LiteralPath $tmpFile -Value 'original' -Encoding UTF8   # 起動直後は未保存状態を作らない
    $win = $null

    try {
        # 1) 一時ファイルを引数にメモ帳を起動 → タイトルにマーカーが付き、他のメモ帳と独立する
        Start-Process -FilePath 'notepad.exe' -ArgumentList $tmpFile | Out-Null
        $deadline = (Get-Date).AddSeconds(15)
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 300
            $hits = @(Get-RpaWindowByTitle -Needle $marker)
            if ($hits.Count -gt 0) { $win = $hits[0]; break }
        }
        if (-not $win) { throw ("notepad window not found in 15s (marker=" + $marker + ")") }
        Write-Host ("[rpa-demo] window: " + $win.Current.Name + " (pid=" + $win.Current.ProcessId + ")")

        # 2) 編集領域を UIA で特定して ValuePattern で書き込み
        $target = Get-RpaTextTarget $win
        if (-not $target) { throw 'text target (Document/Edit) not found' }
        $vp = $target.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
        $original = $vp.Current.Value
        $new = 'RPA spike from ps-compose-toolkit ({0:HH:mm:ss.fff})' -f (Get-Date)
        $vp.SetValue($new)

        # 3) 読み返して一致確認(RPA の基本サイクル: 書いて読めること)
        $back = $vp.Current.Value
        if ($back -ne $new) { throw "value mismatch: wrote '$new' read '$back'" }
        Write-AppLog -Source 'Invoke-NotepadRpa' -Level 'INFO' -Message ("notepad driven ok: " + $new)
        Write-Host ("[rpa-demo] wrote+read back: $new")

        # 4) 元に戻す(未保存状態を解消)→ ウィンドウだけをクリーンに閉じる(利用者のメモ帳には触れない)
        $vp.SetValue($original)
        $win.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern).Close()
        # 閉じ確認は期限付き(5秒・300ms 間隔)。期限内に閉じた場合のみ成功を返す
        $deadline = (Get-Date).AddSeconds(5)
        $closed = $false
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 300
            if (-not @(Get-RpaWindowByTitle -Needle $marker).Count) { $closed = $true; break }
        }
        if (-not $closed) { throw 'notepad window did not close cleanly within 5s - left open for manual handling' }
        $msg = "RPA OK (メモ帳 {0} 文字を書き込み・読み返し一致。ウィンドウはクリーンに閉じました)" -f $new.Length
    }
    finally {
        # 後片付けは一時ファイルの削除のみ。プロセスの強制終了は行わない(データ損失防止)。
        # 閉じ損なったウィンドウは警告して残す(利用者が確認・保存できるように)。
        try {
            if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
            if ($win) {
                $left = @(Get-RpaWindowByTitle -Needle $marker)
                if ($left.Count -gt 0) {
                    Write-AppLog -Source 'Invoke-NotepadRpa' -Level 'WARN' -Message 'notepad window remained open - close manually if needed'
                }
            }
        } catch {
            Write-AppLog -Source 'Invoke-NotepadRpa' -Level 'WARN' -Message ("cleanup issue: " + $_.Exception.Message)
        }
    }

    $msg
}
