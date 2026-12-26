# UIA: click 開く on the main window, then verify the 顧客 data window opened with rows
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

$root = [System.Windows.Automation.AutomationElement]::RootElement
$winCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, '業務メニュー (WPF)')
$win = $root.FindFirst([System.Windows.Automation.TreeScope]::Children, $winCond)
if (-not $win) { throw 'main window not found' }

$btnCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, '開く')
$btn = $win.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $btnCond)
if (-not $btn) { throw 'button not found: 開く' }
$btn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
"clicked: 開く"
Start-Sleep -Seconds 3

# データウィンドウ(顧客)は UIA ルート直下ではなくメインウィンドウのサブツリーに現れる(R1 検証 2026-12-25 実測)
$dataCond = New-Object System.Windows.Automation.AndCondition(
    (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, '顧客')),
    (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Window)))
$dataWin = $win.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $dataCond)
if (-not $dataWin) { throw 'data window not found: 顧客' }
"data window found: $($dataWin.Current.Name)"

"--- 顧客 window contents ---"
$all = $dataWin.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
$names = @(); foreach ($e in $all) { if ($e.Current.Name) { $names += $e.Current.Name } }
if ($names -notcontains 'Id') { throw 'grid Id column header missing' }
if ($names -notcontains '氏名') { throw 'grid 氏名 column header missing' }
if ($names -notcontains '山田太郎') { throw 'row data 山田太郎 missing' }
if ($names -notcontains '鈴木花子') { throw 'row data 鈴木花子 missing' }
"grid headers + 2 data rows visible: OK"
"TASK6 GUI CHECK: PASS"
