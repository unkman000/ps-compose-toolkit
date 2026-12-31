# tests/check-uia-enum-fail.ps1 - UiaRpa.psm1 の「列挙失敗」経路のスタブ検証(UI 起動なし)
# 実際の UIA ツリーは使わず、System.Windows.Automation の最小スタブを定義して
# 列挙が ElementNotAvailableException を投げる状況を作る。
# 期待: Find-RpaWindow は空配列を返さず例外を投げ、Wait-RpaWindowClosed は $true を返さない。
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Collections;
using System.Collections.Generic;

namespace System.Windows.Automation {
    public enum TreeScope { Children = 0, Descendants = 1 }
    public class Condition {
        public static Condition TrueCondition = new TrueCondition();
        private sealed class TrueCondition : Condition { }
    }
    public class ElementNotAvailableException : Exception {
        public ElementNotAvailableException() : base("simulated enumeration failure") { }
    }
    public class AutomationElementCollection : IEnumerable<AutomationElement> {
        public IEnumerator<AutomationElement> GetEnumerator() {
            throw new ElementNotAvailableException();
        }
        IEnumerator IEnumerable.GetEnumerator() {
            return GetEnumerator();
        }
    }
    public class AutomationElement {
        public static AutomationElement RootElement = new AutomationElement();
        public AutomationElementCollection FindAll(TreeScope scope, Condition condition) {
            return new AutomationElementCollection();
        }
    }
}
'@
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root "framework\scripts\modules\UiaRpa.psm1") -Force

$threw = $false
try {
    $null = Find-RpaWindow -Needle 'x'
} catch {
    $threw = $true
}
if (-not $threw) { throw 'Find-RpaWindow returned instead of throwing on enumeration failure' }

$closed = Wait-RpaWindowClosed -Needle 'x' -TimeoutSec 1
if ($closed -ne $false) { throw "Wait-RpaWindowClosed returned $closed on enumeration failure (expected false)" }
Write-Host 'enum-fail OK: enumeration failure propagates / no false closed'