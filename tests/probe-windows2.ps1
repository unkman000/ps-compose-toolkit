# list all top-level windows right now (name + pid + class)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName UIAutomationClient
$root = [System.Windows.Automation.AutomationElement]::RootElement
foreach ($w in $root.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)) {
    "{0} | pid={1} | class={2}" -f $w.Current.Name, $w.Current.ProcessId, $w.Current.ClassName
}
