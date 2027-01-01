#Requires -Version 5.1
<#
.SYNOPSIS
  RPA/外部アプリ自動操作用の UIA(UI Automation)ヘルパー。
.DESCRIPTION
  apps/rpa-demo の spike(PR #53)から抽出したヘルパーの framework モジュール昇格(0.3.0 候補):
  タイトル部分一致でのウィンドウ探索、ControlType による編集領域の特定、期限付きのクローズ確認。
  UIA アセンブリ(UIAutomationClient/UIAutomationTypes)は関数内で遅延 Add-Type するため、
  モジュール読込自体は非 RPA の App 起動に影響しない。
  安全設計(spike 踏襲): プロセスの強制終了は行わない(利用者の未保存編集を守る)。
  クローズ確認は期限付きpolling で、期限内に閉じた場合のみ true を返す。
  Get-RpaWindowByTitle は列挙に失敗したら例外を伝播し、Wait-RpaWindowClosed は $true(閉じた)とせず
  期限まで再試行して $false を返す。
.EXAMPLE
  Get-RpaWindowByTitle -Needle 'rpa-spike-abcd1234'
  Get-RpaTextTarget -Window $win
  Wait-RpaWindowClosed -Needle 'rpa-spike-abcd1234' -TimeoutSec 5
#>

function script:Import-UiaAssembly {
    # 遅延読込: 型が未解決ならだけ Add-Type(冪等)。非 RPA 経路では呼ばれない。
    if (-not ('System.Windows.Automation.AutomationElement' -as [type])) {
        Add-Type -AssemblyName UIAutomationClient -ErrorAction Stop
        Add-Type -AssemblyName UIAutomationTypes -ErrorAction Stop
    }
}

function Get-UiaRootElement {
    Import-UiaAssembly
    return [System.Windows.Automation.AutomationElement]::RootElement
}

function Test-RpaNameMatch {
    <#
    .SYNOPSIS
      ウィンドウ名に Needle がリテラルな部分文字列として含まれるか(ワイルドカード解釈なし)
    .DESCRIPTION
      -like は Needle 内の [] * ? をワイルドカードとして解釈するため使わない。
      部分一致は OrdinalIgnoreCase の IndexOf で判定する(例: Needle 'rpa[1]' は 'rpa[1] - Notepad' にのみ一致)。
    #>
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Name,
        [Parameter(Mandatory = $true)][string]$Needle
    )
    return ($Name.IndexOf($Needle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
}

function Get-RpaWindowByTitle {
    <#
    .SYNOPSIS
      タイトル部分一致でウィンドウを列挙探索する(PropertyCondition は完全一致のため列挙して絞り込む)
    .DESCRIPTION
      列挙中に閉じたウィンドウは名前読取で ElementNotAvailable になるためスキップする。
      列挙そのもの、またはウィンドウ名の読取が他の理由で失敗した場合は空配列(該当なし)にせず、
      例外を伝播する(Wait-RpaWindowClosed が「閉じた」と誤判定しないようにする)。
    .PARAMETER Needle
      ウィンドウタイトルに含む部分文字列(ワイルドカードではなくリテラルとして照合。一意マーカーを推奨)
    .OUTPUTS
      System.Windows.Automation.AutomationElement の配列(該当なしなら空配列)
    #>
    param([Parameter(Mandatory = $true)][string]$Needle)
    $hits = @()
    try {
        $root = Get-UiaRootElement
        $windows = $root.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)
        foreach ($w in $windows) {
            try {
                # リテラル部分一致(ワイルドカード解釈なし)は Test-RpaNameMatch に集約
                # Name プロパティは例外を $null として抑制するため、GetCurrentPropertyValue で明示的に取得する
                $name = [string]$w.GetCurrentPropertyValue([System.Windows.Automation.AutomationElement]::NameProperty)
                if (Test-RpaNameMatch -Name $name -Needle $Needle) { $hits += $w }
            }
            catch [System.Windows.Automation.ElementNotAvailableException] {
                continue
            }
            catch {
                # PowerShell のメソッド呼び出しラッパー内側にも ElementNotAvailable が入る(2段のチェーン)
                $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }
                if ($e -is [System.Windows.Automation.ElementNotAvailableException]) { continue }
                throw
            }
        }
    }
    catch {
        # 列挙自体の失敗を「該当なし」として扱わない(空配列=閉じた の誤判定を防ぐ)
        throw ("UIA ウィンドウ列挙に失敗しました: " + $_.Exception.Message)
    }
    # カンマなしで返す: 呼び出し側は @() で包み配列として扱う。
    # `,$hits` にすると空配列が 1 要素として包まれ Count が 1 になる。
    return $hits
}

function Get-RpaTextTarget {
    <#
    .SYNOPSIS
      編集領域を ControlType で特定する(ロケール非依存: 新メモ帳=Document、クラシック=Edit)
    .DESCRIPTION
      Name(ロケール依存)ではなく ControlType + ValuePattern で探す。
    .PARAMETER Window
      対象ウィンドウの AutomationElement
    .OUTPUTS
      編集領域の AutomationElement(見つからなければ $null)
    #>
    param([Parameter(Mandatory = $true)]$Window)
    Import-UiaAssembly
    foreach ($ct in 'Document', 'Edit') {
        $ctc = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
            [System.Windows.Automation.ControlType]::$ct)
        $el = $Window.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $ctc)
        if ($el) { return $el }
    }
    return $null
}

function Wait-RpaWindowClosed {
    <#
    .SYNOPSIS
      期限付きのクローズ確認(300ms 間隔でpolling)
    .DESCRIPTION
      期限内にウィンドウが消えた場合のみ $true。タイムアウトしても $false を返し、
      呼び出し側で「閉じ損ねて残った」ことを判定できるようにする(強制終了はしない)。
      列挙に失敗した場合は「閉じた」と判定しない(期限まで再試行し、確認できなければ $false)。
    .PARAMETER Needle
      Get-RpaWindowByTitle と同じマーカー部分文字列
    .PARAMETER TimeoutSec
      猶予秒数(既定 5)
    .OUTPUTS
      [bool] 期限内に閉じたなら $true
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Needle,
        [int]$TimeoutSec = 5
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        try {
            if (-not @(Get-RpaWindowByTitle -Needle $Needle).Count) { return $true }
        }
        catch {
            # 列挙失敗は「ウィンドウなし=閉じた」の証拠にしない。期限まで再試行し、
            # 最後まで確認できなければ $false(呼び出し側は失敗として扱う)。
            Write-Verbose "UIA 列挙失敗のためクローズ確認を継続: $($_.Exception.Message)"
        }
    }
    return $false
}

Export-ModuleMember -Function Get-RpaWindowByTitle, Get-RpaTextTarget, Wait-RpaWindowClosed