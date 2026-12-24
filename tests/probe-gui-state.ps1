# dump: all top-level windows + main window tree + main_ps.log tail
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName UIAutomationClient
$root = [System.Windows.Automation.AutomationElement]::RootElement
"--- top-level windows ---"
foreach ($w in $root.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)) {
    "{0} | pid={1}" -f $w.Current.Name, $w.Current.ProcessId
}
$winCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, '業務メニュー (WPF)')
$win = $root.FindFirst([System.Windows.Automation.TreeScope]::Children, $winCond)
if ($win) {
    "--- main window tree ---"
    foreach ($e in $win.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
        if ($e.Current.Name) { "{0}: {1}" -f $e.Current.ControlType.ProgrammaticName, $e.Current.Name }
    }
}
"--- main_ps.log tail ---"
Get-Content 'W:\study\sandbox\powershell\ite\main_ps.log' -Tail 6 -ErrorAction SilentlyContinue
