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

function Get-Unwrapped {
    # 括弧 / 単一要素パイプライン / CommandExpressionAst を剥いた実体を返す
    # (AST 上は if 条件もハッシュテーブル値も PipelineAst で包まれているため)
    param($Ast)
    $changed = $true
    while ($changed) {
        $changed = $false
        if ($null -eq $Ast) { break }
        if ($Ast -is [System.Management.Automation.Language.ParenExpressionAst]) {
            $Ast = $Ast.Expression; $changed = $true
        } elseif ($Ast -is [System.Management.Automation.Language.PipelineAst] -and $Ast.PipelineElements.Count -eq 1) {
            $Ast = $Ast.PipelineElements[0]; $changed = $true
        } elseif ($Ast -is [System.Management.Automation.Language.CommandExpressionAst]) {
            $Ast = $Ast.Expression; $changed = $true
        }
    }
    return $Ast
}

function Get-StaticCondition {
    # 条件式の静的評価: $true/$false/定数 → $true/$false、それ以外(不確定) → $null
    param($Condition)
    if ($null -eq $Condition) { return $null }
    $Condition = Get-Unwrapped $Condition
    if ($Condition -is [System.Management.Automation.Language.ConstantExpressionAst]) { return [bool]$Condition.Value }
    if ($Condition -is [System.Management.Automation.Language.VariableExpressionAst]) {
        $up = $Condition.VariablePath.UserPath
        if ($up -ieq 'true') { return $true }
        if ($up -ieq 'false') { return $false }
    }
    return $null
}

function Test-FunctionReachable {
    # dot-source 時にその関数宣言が実行されるか: 関数本体のネストは未実行(除外)、
    # if 分岐は節の条件が静的に確定している場合のみ到達性を判定する(不確定なら保守的に除外)。
    param([System.Management.Automation.Language.FunctionDefinitionAst]$Fn)
    $p = $Fn.Parent
    while ($null -ne $p) {
        # 関数本体のネストは dot-source 時に未実行
        if ($p -is [System.Management.Automation.Language.FunctionDefinitionAst]) { return $false }
        # 代入された scriptblock リテラルの中身は dot-source 時に実行されない
        if ($p -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) { return $false }
        # ループ: 条件が静的に真の場合のみ到達が保証される(不確定・偽は除外)
        if ($p -is [System.Management.Automation.Language.WhileStatementAst] -or
            $p -is [System.Management.Automation.Language.DoWhileStatementAst]) {
            if ((Get-StaticCondition $p.Condition) -ne $true) { return $false }
        }
        if ($p -is [System.Management.Automation.Language.ForStatementAst]) {
            $c = if ($null -ne $p.Condition) { Get-StaticCondition $p.Condition } else { $null }
            if ($c -ne $true) { return $false }
        }
        if ($p -is [System.Management.Automation.Language.IfStatementAst]) {
            # Clauses は Tuple[PipelineBaseAst, StatementBlockAst] の列(Condition/Body というプロパティは無い)。
            # 到達条件: 手前の節が「全て静的に偽」で、自分の節が「静的に真」であること。
            # 手前が真または不確定なら、この節は実行されない可能性があるため除外する。
            foreach ($cl in @($p.Clauses)) {
                $body = $cl.Item2
                $inBody = ($Fn.Extent.StartOffset -ge $body.Extent.StartOffset -and $Fn.Extent.EndOffset -le $body.Extent.EndOffset)
                $c = Get-StaticCondition $cl.Item1
                if ($inBody) {
                    if ($c -ne $true) { return $false }   # 自分の節が静的に真でなければ保証なし
                    break
                }
                if ((Get-StaticCondition $cl.Item1) -ne $false) { return $false }   # 手前が真/不確定
            }
        }
        $p = $p.Parent
    }
    return $true
}

function Get-GlobalFunctionNames {
    # ファイルが定義する global 関数の集合(実行せず AST で検査)。
    # 戻り値: @{ Names = 大小無視 HashSet; ParseErrors = 構文エラー数 }
    # 構文エラーがあると dot-source 自体が失敗するため、部分 AST から関数を収集しない(実装あり扱いにしない)。
    param([string]$Path)
    $names = New-Object System.Collections.Generic.HashSet[string] -ArgumentList ([System.StringComparer]::OrdinalIgnoreCase)
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    if ($errors -and $errors.Count -gt 0) {
        return @{ Names = $names; ParseErrors = $errors.Count }
    }
    foreach ($fn in $ast.FindAll({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
        if ($fn.Name -notlike 'global:*') { continue }
        # `function global:X` は AST 上 Name='global:X' / IsGlobal=false になるため、プレフィックス剥きで判定
        if (Test-FunctionReachable -Fn $fn) { [void]$names.Add(($fn.Name -replace '^global:', '')) }
    }
    return @{ Names = $names; ParseErrors = 0 }
}

function Test-Contracts {
    param([string]$AppsDir, [string]$FormsDir)
    $errs = @(); $warns = @()

    if (!(Test-Path -LiteralPath $AppsDir)) { throw "apps dir not found: $AppsDir" }
    # 列挙順を Name ソートで確定(ネガティブテストの横断参照検証が順序依存にならないように)
    $appDirs = @(Get-ChildItem -LiteralPath $AppsDir -Directory | Sort-Object Name)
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
                # Get-GlobalFunctionNames はハッシュテーブルで返すため Names(HashSet) は展開されない
                # (@() で包むと要素配列になり大小無視の Contains が失われる)
                $gr = Get-GlobalFunctionNames $f.FullName
                if ($gr.ParseErrors -gt 0) {
                    $errs += "action file has parse errors: $($f.FullName) ($($gr.ParseErrors)) - dot-source が失敗するため実装として扱わない"
                    continue
                }
                $fns = $gr.Names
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
    # ランタイムの Get-Command は大小を区別しないため、照合も大小無視で行う
    $referencedActions = New-Object System.Collections.Generic.HashSet[string] -ArgumentList ([System.StringComparer]::OrdinalIgnoreCase)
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
        # 参照集合は解決済みフルパスで管理(大小無視)。ランタイム(WpfBuilder)は Join-Path で解決するため
        # ./ 付きや大小のゆらぎを吸収し、未参照判定と比較できる。
        $referencedPaths = New-Object System.Collections.Generic.HashSet[string] -ArgumentList ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($j in Get-ChildItem -LiteralPath $FormsDir -Filter '*.json') {
            $def = Get-Content -LiteralPath $j.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            $hs = $def.form.handlersScript
            # 注意: コマンド引数位置の `[string]$hs` はキャストではなく文字列連結になるため、キャストを書かない
            if ($hs) { [void]$referencedPaths.Add([IO.Path]::GetFullPath((Join-Path $FormsDir $hs))) }
        }
        # コード側の参照も AST から抽出(生テキスト regex だとコメント内の文字列まで誤検出するため)。
        # 空ファイルは Get-Content -Raw が $null を返すため [string] で正規化してから判定する。
        foreach ($f in Get-ChildItem -LiteralPath $FormsDir -Filter '*.ps1') {
            $raw = [string](Get-Content -LiteralPath $f.FullName -Raw)
            if (-not $raw) { continue }
            $tokens = $null; $perrs = $null
            $fast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$perrs)
            foreach ($ht in $fast.FindAll({ param($a) $a -is [System.Management.Automation.Language.HashtableAst] }, $true)) {
                foreach ($kv in $ht.KeyValuePairs) {
                    # キーは識別子全体で完全一致(部分一致だと handlersScriptBackup 等が誤検出される)
                    $key = $kv.Item1.Extent.Text.Trim("'", '"')
                    if ($key -ieq 'handlersScript') {
                        # 値は PipelineAst で包まれているため剥いてから定数判定する(空指定はランタイムも読まないため除外)
                        $v = Get-Unwrapped $kv.Item2
                        if ($v -is [System.Management.Automation.Language.ConstantExpressionAst] -and ([string]$v.Value).Trim()) {
                            [void]$referencedPaths.Add([IO.Path]::GetFullPath((Join-Path $FormsDir $v.Value)))
                        }
                    }
                }
            }
            foreach ($asg in $fast.FindAll({ param($a) $a -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
                # 代入先の識別子(メンバー名/変数名)を取得して完全一致
                $ident = ''
                if ($asg.Left -is [System.Management.Automation.Language.MemberExpressionAst]) {
                    $ident = [string]$asg.Left.Member.Value
                } elseif ($asg.Left -is [System.Management.Automation.Language.VariableExpressionAst]) {
                    $ident = $asg.Left.VariablePath.UserPath
                }
                if ($ident -ieq 'handlersScript') {
                    $v = Get-Unwrapped $asg.Right
                    if ($v -is [System.Management.Automation.Language.ConstantExpressionAst] -and ([string]$v.Value).Trim()) {
                        [void]$referencedPaths.Add([IO.Path]::GetFullPath((Join-Path $FormsDir $v.Value)))
                    }
                }
            }
        }
        foreach ($rp in $referencedPaths) {
            if (!(Test-Path -LiteralPath $rp -PathType Leaf)) {
                $errs += "handlers script missing: $rp (参照はあるがファイルが存在しない)"
            }
        }
        foreach ($h in Get-ChildItem -LiteralPath $FormsDir -Filter '*.handlers.ps1') {
            if (-not $referencedPaths.Contains($h.FullName)) {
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
    # aref(参照する側)が zbad(wfx を定義する側)より先に処理される配置 →
    # 「job 解決を収集中に行う」回帰が起きたら j5 が誤エラーになり、このテストが検出できる
    $ok = Join-Path $tmp 'aref'; New-Item -ItemType Directory -Path (Join-Path $ok 'scripts\actions') -Force | Out-Null
    '{"title":"OK","workflows":[{"id":"wf1","name":"w","steps":[{"action":"DoThing"},{"action":"BlockThing"},{"action":"dothing"},{"action":"ProbeLit"},{"action":"WhileFn"},{"action":"ElsifFn"},{"action":"Broken"}]}],"jobs":[{"name":"j1","title":"T1","workflowId":"wf1"},{"name":"j5","workflowId":"wfx"}]}' |
        Set-Content -LiteralPath (Join-Path $ok 'app.json') -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $ok 'scripts\actions\DoThing.ps1') -Value 'function global:DoThing { }' -Encoding UTF8
    # 定数 $true の if ブロック内の定義は dot-source 時に確実に定義される → 実装として認めるべき(誤拒否ガード)
    Set-Content -LiteralPath (Join-Path $ok 'scripts\actions\BlockThing.ps1') -Value 'if ($true) { function global:BlockThing { } }' -Encoding UTF8
    # step action の大小違いは同一実装(Get-Command は大小を区別しない) → 誤検出してはいけない
    Set-Content -LiteralPath (Join-Path $ok 'scripts\actions\CaseFn.ps1') -Value 'function global:CaseFn { }' -Encoding UTF8
    # 決して実行されないブロック内の定義 → 実装なし扱い(検出されるべき)
    Set-Content -LiteralPath (Join-Path $ok 'scripts\actions\ProbeLit.ps1') -Value '$unused = { function global:ProbeLit { } }' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $ok 'scripts\actions\WhileFn.ps1') -Value 'while ($false) { function global:WhileFn { } }' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $ok 'scripts\actions\ElsifFn.ps1') -Value 'if ($flag) { } elseif ($true) { function global:ElsifFn { } }' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $ok 'app_extra.json') -Value '{}' -Encoding UTF8
    # 構文エラーのある action ファイル → 実装として扱わない(明示エラー)
    Set-Content -LiteralPath (Join-Path $ok 'scripts\actions\Broken.ps1') -Value 'function global:Broken {' -Encoding UTF8

    $zbad = Join-Path $tmp 'zbad'; New-Item -ItemType Directory -Path (Join-Path $zbad 'scripts\actions') -Force | Out-Null
    '{"name":"badname","title":"BAD","workflows":[{"id":"wf1","name":"w","steps":[{"order":2,"action":"Missing"},{"order":1,"action":"Missing"}]},{"id":"wf1","name":"w2","steps":[{"order":1,"action":"Missing"}]},{"id":"wfx","name":"x","steps":[{"action":"NestedThing"}]}],"jobs":[{"name":"j1","title":"T1","workflowId":"nope"},{"name":"j2","title":"J2","script":"scripts\\nope.ps1"},{"name":"j3"}]}' |
        Set-Content -LiteralPath (Join-Path $zbad 'app.json') -Encoding UTF8
    # 別 app と同名の global 関数(dot-source の後勝ちで aref 側の定義が置き換わる)
    Set-Content -LiteralPath (Join-Path $zbad 'scripts\actions\DoThing.ps1') -Value 'function global:DoThing { }' -Encoding UTF8
    # 関数の中に書かれた global 関数(dot-source 時点では未定義 → 実装無し扱いになるべき)
    Set-Content -LiteralPath (Join-Path $zbad 'scripts\actions\NestedFn.ps1') -Value 'function wrapper { function global:NestedThing { } }' -Encoding UTF8

    $n = Test-Contracts -AppsDir $tmp
    $all = ($n.Errors -join ' | ')
    foreach ($expect in @('app name mismatch', 'defined in multiple apps', 'steps not ordered',
                          "action 'Missing'", "workflowId 'nope' not found",
                          'script not found or not a file', 'neither workflowId nor script',
                          'duplicate job title', 'duplicate global action', "action 'NestedThing'",
                          "action 'ProbeLit'", "action 'WhileFn'", "action 'ElsifFn'",
                          'action file has parse errors')) {
        if ($all -notmatch [regex]::Escape($expect)) { throw ("negative test: expected finding not raised: " + $expect) }
    }
    # 正常系(誤拒否ガード): name 省略・order 省略・if($true) 内の定義・大小違いの step action はエラーにならない
    $okErrs = ($n.Errors | Where-Object { $_ -match 'aref' }) -join ' | '
    if ($okErrs -match 'mismatch|not ordered') { throw ("negative test: false positive on aref: " + $okErrs) }
    if ($okErrs -match "action 'BlockThing'") { throw ("negative test: if(`$true) block function wrongly rejected: " + $okErrs) }
    # -match は大小無視のため、重複定義エラーの "action 'DoThing'" に誤マッチしないよう step エラー形式で判定する
    if ($okErrs -match ([regex]::Escape("action 'dothing' (app"))) { throw ("negative test: case-insensitive action wrongly rejected: " + $okErrs) }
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
    # ./ 付き参照(正規化して解決されるべき = 未参照誤警告が出てはいけない)
    '{"form":{"handlersScript":"./good.handlers.ps1"}}' | Set-Content -LiteralPath (Join-Path $fd 'main.json') -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $fd 'good.handlers.ps1') -Value '# good' -Encoding UTF8
    '{"form":{"handlersScript":"missing.handlers.ps1"}}' | Set-Content -LiteralPath (Join-Path $fd 'other.json') -Encoding UTF8
    # コード側参照: ハッシュテーブル実体(main.handlers.ps1 と同じ形)から AST で抽出される
    Set-Content -LiteralPath (Join-Path $fd 'builder.ps1') -Value '$spec = @{ form = @{ handlersScript = ''ghost.handlers.ps1'' } }' -Encoding UTF8
    # コメント内の handlersScript は参照ではない(誤検出ガード)
    Set-Content -LiteralPath (Join-Path $fd 'commented.ps1') -Value "# handlersScript = 'removed.handlers.ps1'" -Encoding UTF8
    # 空ファイル(0バイト)でもクラッシュしない
    [IO.File]::WriteAllText((Join-Path $fd 'empty.handlers.ps1'), '')
    # dead handler: 参照は無いが自分の名前をコメントに含む(内容 grep 方式なら誤って「参照あり」になる)
    Set-Content -LiteralPath (Join-Path $fd 'dead.handlers.ps1') -Value '# dead.handlers.ps1 - 未参照' -Encoding UTF8

    $f2 = Test-Contracts -AppsDir (Join-Path $root 'apps') -FormsDir $fd
    $fa = ($f2.Errors -join ' | ')
    foreach ($expect in @('handlers script missing', 'missing.handlers.ps1', 'ghost.handlers.ps1')) {
        if ($fa -notmatch [regex]::Escape($expect)) { throw ("negative test (forms): expected finding not raised: " + $expect) }
    }
    # コメント内参照は誤検出しない
    if ($fa -match [regex]::Escape('removed.handlers.ps1')) { throw ("negative test (forms): comment-only reference wrongly flagged: " + $fa) }
    $dw = ($f2.Warnings -join ' | ')
    if ($dw -notmatch [regex]::Escape('handler not referenced: dead.handlers.ps1')) {
        throw ("negative test (forms): dead handler not flagged: " + $dw)
    }
    # ./ 付き参照は正規化されて解決される → 未参照誤警告が出ない
    if ($dw -match [regex]::Escape('good.handlers.ps1')) { throw ("negative test (forms): ./ reference wrongly flagged unreferenced: " + $dw) }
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
