# check-contracts.ps1 - spec↔code 束縛チェッカー (AEL 不採用時に決めた「契約チェッカー代替」の本体)
# 読み取り専用・DB 不要。apps/*/app.json の宣言とコード実装のズレを検出する。
# 仕様根拠(ランタイムの実挙動に合わせる):
#   - name 省略時はディレクトリ名補完 (new-application-guide.md / AppLoader.psm1:26)
#   - workflow は全 app 共通スコープでマージ、同 ID は後勝ち上書き (AppLoader.psm1:69-80)
#   - step order 省略時は配列位置(1始まり) (AppLoader.psm1:113-116)
#   - action は dot-source 後の Get-Command で解決 → global 関数定義が必要
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent

function Get-GlobalFunctionNames {
    # ファイルが定義する global 関数名の集合(実行せず AST で検査)
    param([string]$Path)
    $names = New-Object System.Collections.Generic.HashSet[string]
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    # dot-source 時点で定義済みになるのはファイル直下の宣言だけ(関数内・if 等のブロック内は実行されるまで未定義)
    # → ルートの named block (Begin/Process/End) に直置きの宣言だけを採用する
    $top = @()
    foreach ($blk in @($ast.BeginBlock, $ast.ProcessBlock, $ast.EndBlock)) {
        if ($null -ne $blk) { $top += @($blk.Statements) }
    }
    foreach ($st in $top) {
        if ($st -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { continue }
        # `function global:X` のみ(AppLoader が dot-source → WorkflowRunner は Get-Command でグローバル解決)
        # AST の Name は環境により 'global:X' / 'X' の両形式があり得るため、Extent で global 判定してから剥く
        if ($st.Extent.Text -match '(?i)^\s*function\s+global\s*:') {
            [void]$names.Add(($st.Name -replace '^global:', ''))
        }
    }
    return $names
}

function Test-Contracts {
    param([string]$AppsDir, [string]$FormsDir)
    $errs = @(); $warns = @()

    if (!(Test-Path -LiteralPath $AppsDir)) { throw "apps dir not found: $AppsDir" }
    $appDirs = @(Get-ChildItem -LiteralPath $AppsDir -Directory)
    if ($appDirs.Count -eq 0) { throw "no apps under: $AppsDir" }

    $titles = @{}
    $mergedTables = @{}
    $globalWf = @{}      # workflowId -> 定義 app (全 app 共通スコープ・同 ID はマージで後勝ち上書き)
    $appData = @()       # pass 2 用 (Name, App)
    $actionFiles = @()   # @{File=...; Functions=HashSet(global 関数名)}
    $fnOwners = @{}      # global 関数名 -> 定義ファイル(dot-source は後勝ち上書き)

    # pass 1: 全 app をパースし、横断スコープ(グローバル workflow/tables/titles)を構築
    foreach ($dir in $appDirs) {
        $json = Join-Path $dir.FullName 'app.json'
        if (!(Test-Path -LiteralPath $json)) { $errs += "app.json missing: $($dir.Name)"; continue }
        $app = Get-Content -LiteralPath $json -Raw -Encoding UTF8 | ConvertFrom-Json

        # name 省略時はディレクトリ名補完(ガイド/ランタイム規約)。明示された不一致のみエラー。
        $name = $dir.Name
        if ($app.PSObject.Properties['name'] -and $app.name) {
            if ([string]$app.name -ne $dir.Name) { $errs += "app name mismatch: app.json '$($app.name)' vs dir '$($dir.Name)'" }
            $name = [string]$app.name
        }

        if ($app.PSObject.Properties['tables']) {
            foreach ($t in @($app.tables.PSObject.Properties)) { $mergedTables[$t.Name] = $name }
        }

        $workflows = @(); if ($app.PSObject.Properties['workflows']) { $workflows = @($app.workflows) }
        foreach ($wf in $workflows) {
            if (-not $wf.id) { $errs += "app '$($name)': workflow without id"; continue }
            if ($globalWf.ContainsKey([string]$wf.id)) {
                $errs += "workflow id '$($wf.id)' defined in multiple apps ('$($globalWf[[string]$wf.id])' and '$($name)') - マージで後勝ち上書きされる"
            } else {
                $globalWf[[string]$wf.id] = $name
            }
            # order 省略時は配列位置(1始まり)。明示された [2,1] の並列崩れは引き続きエラー。
            $orders = @(); $i = 0
            foreach ($st in @($wf.steps)) {
                $i++
                if ($st.PSObject.Properties['order'] -and $st.order) { $orders += [int]$st.order } else { $orders += $i }
                if (-not $st.action) { $errs += "workflow '$($wf.id)' (app '$($name)'): step $i has no action" }
            }
            if (($orders -join ',') -ne ((1..$orders.Count) -join ',')) {
                $errs += "workflow '$($wf.id)' (app '$($name)'): steps not ordered 1..N ($($orders -join ','))"
            }
        }

        $actDir = Join-Path $dir.FullName 'scripts\actions'
        if (Test-Path -LiteralPath $actDir) {
            foreach ($f in Get-ChildItem -LiteralPath $actDir -Filter '*.ps1') {
                # @() で包まないと HashSet の展開で空集合が $null になる
                $fns = @(Get-GlobalFunctionNames $f.FullName)
                foreach ($fn in $fns) {
                    if ($fnOwners.ContainsKey($fn) -and $fnOwners[$fn] -ne $f.FullName) {
                        $errs += "duplicate global action '$fn' ($($fnOwners[$fn]) / $($f.FullName)) - dot-source が後勝ちで上書きする"
                    }
                    $fnOwners[$fn] = $f.FullName
                }
                $actionFiles += @{ File = $f.FullName; Functions = $fns }
            }
        }

        $appData += @{ Name = $name; Dir = $dir.FullName; App = $app }
    }

    # pass 1.5: jobs。全 app の workflow 収集後に解決する(先行 app が後続 app の workflow を参照できる: Get-MergedWorkflows)
    foreach ($d in $appData) {
        $jobs = @(); if ($d.App.PSObject.Properties['jobs']) { $jobs = @($d.App.jobs) }
        foreach ($j in $jobs) {
            $hasWf = $j.PSObject.Properties['workflowId'] -and $j.workflowId
            $hasScript = $j.PSObject.Properties['script'] -and $j.script
            if (-not $hasWf -and -not $hasScript) {
                $errs += "job '$($j.name)' (app '$($d.Name)'): neither workflowId nor script (UI がスキップする)"
                continue
            }
            if ($hasWf -and !$globalWf.ContainsKey([string]$j.workflowId)) {
                $errs += "job '$($j.name)' (app '$($d.Name)'): workflowId '$($j.workflowId)' not found in any app"
            }
            if ($hasScript -and !(Test-Path -LiteralPath (Join-Path $d.Dir $j.script) -PathType Leaf)) {
                $errs += "job '$($j.name)' (app '$($d.Name)'): script not found or not a file: $($j.script)"
            }
            $title = if ($j.PSObject.Properties['title'] -and $j.title) { [string]$j.title } else { [string]$j.name }
            if ($titles.ContainsKey($title)) {
                $errs += "duplicate job title '$title' (UI コンボで後勝ち上書き): app '$($titles[$title])' vs '$($d.Name)'"
            }
            $titles[$title] = $d.Name
        }
    }

    # pass 2: 宣言された step action の実装を検査
    # ランタイムは dot-source 後 Get-Command で解決するため、global 関数定義まで見る
    # (ファイル名一致だけでは `function global:Unrelated` しか無い実装を通してしまう)
    $referencedActions = New-Object System.Collections.Generic.HashSet[string]
    foreach ($d in $appData) {
        $workflows = @(); if ($d.App.PSObject.Properties['workflows']) { $workflows = @($d.App.workflows) }
        foreach ($wf in $workflows) {
            foreach ($st in @($wf.steps)) {
                if (-not $st.action) { continue }
                $an = [string]$st.action
                [void]$referencedActions.Add($an)
                $impl = $actionFiles | Where-Object { $_.Functions.Contains($an) } | Select-Object -First 1
                if (-not $impl) {
                    $errs += "action '$an' (app '$($d.Name)' workflow '$($wf.id)'): 実装がない (scripts/actions/<Action>.ps1 に function global:$an が必要)"
                }
            }
        }
    }
    $actionNames = @{}; foreach ($af in $actionFiles) { foreach ($fn in $af.Functions) { $actionNames[$fn] = $af.File } }
    foreach ($fn in $actionNames.Keys) {
        if (-not $referencedActions.Contains($fn)) { $warns += "orphan action: $fn (workflow から未参照)" }
    }

    # lookup 先テーブル(全 app 合体)
    foreach ($d in $appData) {
        if (-not $d.App.PSObject.Properties['tables']) { continue }
        foreach ($t in @($d.App.tables.PSObject.Properties)) {
            foreach ($f in @($t.Value.fields)) {
                if ($f.type -eq 'lookup' -and $f.table -and !$mergedTables.ContainsKey([string]$f.table)) {
                    $errs += "lookup target missing: table '$($f.table)' (app '$($d.Name)' table '$($t.Name)')"
                }
            }
        }
    }

    # forms ↔ handlers。FormsDir を指定したのに存在しない場合は省略せず例外(検査漏れ防止)。
    if ($PSBoundParameters.ContainsKey('FormsDir')) {
        if (!(Test-Path -LiteralPath $FormsDir)) { throw "forms dir not found: $FormsDir" }
        $referencedHandlers = New-Object System.Collections.Generic.HashSet[string]
        foreach ($j in Get-ChildItem -LiteralPath $FormsDir -Filter '*.json') {
            $def = Get-Content -LiteralPath $j.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            $hs = $def.form.handlersScript
            if ($hs) { [void]$referencedHandlers.Add([string]$hs) }
        }
        # コード側の参照も検査対象: handlersScript = '<file>' の抽出(削除済み参照先を検出)
        foreach ($f in Get-ChildItem -LiteralPath $FormsDir -Filter '*.ps1') {
            $raw = Get-Content -LiteralPath $f.FullName -Raw
            foreach ($m in [regex]::Matches($raw, "handlersScript\s*=\s*'([^']+\.ps1)'")) {
                [void]$referencedHandlers.Add($m.Groups[1].Value)
            }
        }
        foreach ($hn in $referencedHandlers) {
            if (!(Test-Path -LiteralPath (Join-Path $FormsDir $hn) -PathType Leaf)) {
                $errs += "handlers script missing: $hn (参照はあるがファイルが存在しない)"
            }
        }
        foreach ($h in Get-ChildItem -LiteralPath $FormsDir -Filter '*.handlers.ps1') {
            if (-not $referencedHandlers.Contains($h.Name)) {
                $warns += "handler not referenced: $($h.Name) (json/forms の handlersScript から参照されていない)"
            }
        }
    }

    return @{ Errors = $errs; Warnings = $warns }
}

# --- 本番: 実際の repo 構成 ---
$r = Test-Contracts -AppsDir (Join-Path $root 'apps') -FormsDir (Join-Path $root 'framework\forms')
foreach ($w in $r.Warnings) { Write-Host ("WARN: " + $w) }
foreach ($e in $r.Errors) { Write-Host ("ERR: " + $e) }
if ($r.Errors.Count -gt 0) { throw ("contract drift: " + $r.Errors.Count + " error(s)") }
Write-Output ("contracts OK: " + $r.Warnings.Count + " warning(s)")

# --- ネガティブテスト 1: 意図的にズレた app を検出できること(検出力実証) ---
$tmp = Join-Path $env:TEMP ("contract-neg-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
try {
    $ok = Join-Path $tmp 'okapp'; New-Item -ItemType Directory -Path (Join-Path $ok 'scripts\actions') -Force | Out-Null
    '{"title":"OK","workflows":[{"id":"wf1","name":"w","steps":[{"action":"DoThing"}]}],"jobs":[{"name":"j1","title":"T1","workflowId":"wf1"},{"name":"j5","workflowId":"wfx"}]}' |
        Set-Content -LiteralPath (Join-Path $ok 'app.json') -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $ok 'scripts\actions\DoThing.ps1') -Value 'function global:DoThing { }' -Encoding UTF8

    $bad = Join-Path $tmp 'badapp'; New-Item -ItemType Directory -Path (Join-Path $bad 'scripts\actions') -Force | Out-Null
    '{"name":"badname","title":"BAD","workflows":[{"id":"wf1","name":"w","steps":[{"order":2,"action":"Missing"},{"order":1,"action":"Missing"}]},{"id":"wf1","name":"w2","steps":[{"order":1,"action":"Missing"}]},{"id":"wfx","name":"x","steps":[{"action":"NestedThing"}]}],"jobs":[{"name":"j1","title":"T1","workflowId":"nope"},{"name":"j2","title":"J2","script":"scripts\\nope.ps1"},{"name":"j3"}]}' |
        Set-Content -LiteralPath (Join-Path $bad 'app.json') -Encoding UTF8
    # 別 app と同名の global 関数(dot-source の後勝ちで okapp 側の定義が置き換わる)
    Set-Content -LiteralPath (Join-Path $bad 'scripts\actions\DoThing.ps1') -Value 'function global:DoThing { }' -Encoding UTF8
    # 関数の中に書かれた global 関数(dot-source 時点では未定義 → 実装無し扱いになるべき)
    Set-Content -LiteralPath (Join-Path $bad 'scripts\actions\NestedFn.ps1') -Value 'function wrapper { function global:NestedThing { } }' -Encoding UTF8

    $n = Test-Contracts -AppsDir $tmp
    $all = ($n.Errors -join ' | ')
    foreach ($expect in @('app name mismatch', 'defined in multiple apps', 'steps not ordered',
                          "action 'Missing'", "workflowId 'nope' not found",
                          'script not found or not a file', 'neither workflowId nor script',
                          'duplicate job title', 'duplicate global action', "action 'NestedThing'")) {
        if ($all -notmatch [regex]::Escape($expect)) { throw ("negative test: expected finding not raised: " + $expect) }
    }
    # 正常系(誤拒否ガード): name 省略・order 省略はエラーにならない
    $okErrs = ($n.Errors | Where-Object { $_ -match 'okapp' }) -join ' | '
    if ($okErrs -match 'mismatch|not ordered') { throw ("negative test: false positive on okapp: " + $okErrs) }
    # 他 app の workflow を参照する job は正当(共通スコープ解決) → 誤検出しない
    if ($all -match [regex]::Escape("job 'j5'")) { throw 'negative test: cross-app workflowId reference wrongly rejected (j5)' }
    Write-Output ("negative test (apps): " + $n.Errors.Count + " findings detected as designed")
} finally {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
}

# --- ネガティブテスト 2: forms 検査(参照先欠落/自己参照のみの dead handler/不在ディレクトリ) ---
$tmp2 = Join-Path $env:TEMP ("contract-forms-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
try {
    $fd = Join-Path $tmp2 'forms'; New-Item -ItemType Directory -Path $fd -Force | Out-Null
    '{"form":{"handlersScript":"good.handlers.ps1"}}' | Set-Content -LiteralPath (Join-Path $fd 'main.json') -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $fd 'good.handlers.ps1') -Value '# good' -Encoding UTF8
    '{"form":{"handlersScript":"missing.handlers.ps1"}}' | Set-Content -LiteralPath (Join-Path $fd 'other.json') -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $fd 'builder.ps1') -Value "handlersScript = 'ghost.handlers.ps1'" -Encoding UTF8
    # dead handler: 参照は無いが自分の名前をコメントに含む(内容 grep 方式なら誤って「参照あり」になる)
    Set-Content -LiteralPath (Join-Path $fd 'dead.handlers.ps1') -Value '# dead.handlers.ps1 - 未参照' -Encoding UTF8

    $f2 = Test-Contracts -AppsDir (Join-Path $root 'apps') -FormsDir $fd
    $fa = ($f2.Errors -join ' | ')
    foreach ($expect in @('handlers script missing: missing.handlers.ps1', 'handlers script missing: ghost.handlers.ps1')) {
        if ($fa -notmatch [regex]::Escape($expect)) { throw ("negative test (forms): expected finding not raised: " + $expect) }
    }
    $dw = ($f2.Warnings -join ' | ')
    if ($dw -notmatch [regex]::Escape('handler not referenced: dead.handlers.ps1')) {
        throw ("negative test (forms): dead handler not flagged: " + $dw)
    }
    Write-Output ("negative test (forms): " + $f2.Errors.Count + " errors / " + $f2.Warnings.Count + " warnings as designed")

    # FormsDir 指定済みで不在 → 例外(省略時のみ検査省略)
    $threw = $false
    try { Test-Contracts -AppsDir (Join-Path $root 'apps') -FormsDir (Join-Path $tmp2 'nope') | Out-Null } catch { $threw = $true }
    if (-not $threw) { throw 'negative test (forms): missing FormsDir did not throw' }
    Write-Output 'negative test (forms): missing FormsDir throws as designed'
} finally {
    if (Test-Path -LiteralPath $tmp2) { Remove-Item -LiteralPath $tmp2 -Recurse -Force }
}

Write-Output 'CONTRACT CHECK: ALL PASS'
