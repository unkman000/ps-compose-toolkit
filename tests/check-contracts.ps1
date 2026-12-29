# check-contracts.ps1 - spec↔code 束縛チェッカー (AEL 不採用時に決めた「契約チェッカー代替」の本体)
# 読み取り専用・DB 不要。apps/*/app.json の宣言とコード実装のズレを検出する:
#   1. app 名 ≡ ディレクトリ名 / workflow id 重複 / steps 並列 1..N / step action 必須
#   2. 各 step の action に実装が存在する(ランタイム同様の横方向解決: scripts/actions/<Action>.ps1)
#   3. job は workflowId または script を持つ(無いと UI がサイレントスキップ) / workflowId 解決 / script ファイル存在
#   4. job title のアプリ横断ユニーク(コンボは後勝ち上書きでジョブを隠す)
#   5. tables: lookup 先テーブルが全 app 合体で存在
#   6. forms/*.json の handlersScript 存在 / *.handlers.ps1 は json または forms コードから参照される
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent

function Test-Contracts {
    param([string]$AppsDir, [string]$FormsDir)
    $errs = @(); $warns = @()

    if (!(Test-Path -LiteralPath $AppsDir)) { throw "apps dir not found: $AppsDir" }
    $appDirs = @(Get-ChildItem -LiteralPath $AppsDir -Directory)
    if ($appDirs.Count -eq 0) { throw "no apps under: $AppsDir" }

    $titles = @{}
    $actions = @{}          # ActionName -> implementing file
    $referencedActions = New-Object System.Collections.Generic.HashSet[string]
    $mergedTables = @{}

    foreach ($dir in $appDirs) {
        $json = Join-Path $dir.FullName 'app.json'
        if (!(Test-Path -LiteralPath $json)) { $errs += "app.json missing: $($dir.Name)"; continue }
        $app = Get-Content -LiteralPath $json -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($app.name -ne $dir.Name) { $errs += "app name mismatch: app.json '$($app.name)' vs dir '$($dir.Name)'" }

        if ($app.PSObject.Properties['tables']) {
            foreach ($t in @($app.tables.PSObject.Properties)) { $mergedTables[$t.Name] = $dir.Name }
        }

        $wfIds = @()
        $workflows = @(); if ($app.PSObject.Properties['workflows']) { $workflows = @($app.workflows) }
        foreach ($wf in $workflows) {
            if (-not $wf.id) { $errs += "app '$($app.name)': workflow without id"; continue }
            if ($wfIds -contains $wf.id) { $errs += "app '$($app.name)': duplicate workflow id '$($wf.id)'" }
            $wfIds += $wf.id
            $orders = @(@($wf.steps) | ForEach-Object { [int]$_.order })
            # 宣言順が 1..N そのものであること(Sort では並列崩れ [2,1] を見逃す)
            if (($orders -join ',') -ne ((1..$orders.Count) -join ',')) {
                $errs += "workflow '$($wf.id)' (app '$($app.name)'): steps not ordered 1..N ($($orders -join ','))"
            }
            foreach ($st in @($wf.steps)) {
                if (-not $st.action) { $errs += "workflow '$($wf.id)' (app '$($app.name)'): step $($st.order) has no action"; continue }
                [void]$referencedActions.Add([string]$st.action)
            }
        }

        $jobs = @(); if ($app.PSObject.Properties['jobs']) { $jobs = @($app.jobs) }
        foreach ($j in $jobs) {
            $hasWf = $j.PSObject.Properties['workflowId'] -and $j.workflowId
            $hasScript = $j.PSObject.Properties['script'] -and $j.script
            if (-not $hasWf -and -not $hasScript) {
                $errs += "job '$($j.name)' (app '$($app.name)'): neither workflowId nor script (UI がスキップする)"
                continue
            }
            if ($hasWf -and ($wfIds -notcontains [string]$j.workflowId)) {
                $errs += "job '$($j.name)' (app '$($app.name)'): workflowId '$($j.workflowId)' not in workflows"
            }
            if ($hasScript -and !(Test-Path -LiteralPath (Join-Path $dir.FullName $j.script))) {
                $errs += "job '$($j.name)' (app '$($app.name)'): script not found: $($j.script)"
            }
            $title = if ($j.PSObject.Properties['title'] -and $j.title) { [string]$j.title } else { [string]$j.name }
            if ($titles.ContainsKey($title)) {
                $errs += "duplicate job title '$title' (UI コンボで後勝ち上書き): app '$($titles[$title])' vs '$($app.name)'"
            }
            $titles[$title] = $app.name
        }

        $actDir = Join-Path $dir.FullName 'scripts\actions'
        if (Test-Path -LiteralPath $actDir) {
            foreach ($f in Get-ChildItem -LiteralPath $actDir -Filter '*.ps1') {
                $actions[[IO.Path]::GetFileNameWithoutExtension($f.Name)] = $f.FullName
            }
        }
    }

    # 宣言された action の実装存在(横方向解決)
    foreach ($dir in $appDirs) {
        $json = Join-Path $dir.FullName 'app.json'
        if (!(Test-Path -LiteralPath $json)) { continue }
        $app = Get-Content -LiteralPath $json -Raw -Encoding UTF8 | ConvertFrom-Json
        $workflows = @(); if ($app.PSObject.Properties['workflows']) { $workflows = @($app.workflows) }
        foreach ($wf in $workflows) {
            foreach ($st in @($wf.steps)) {
                if ($st.action -and !$actions.ContainsKey([string]$st.action)) {
                    $errs += "action '$($st.action)' (app '$($app.name)' workflow '$($wf.id)'): 実装がない (scripts/actions/<Action>.ps1)"
                }
            }
        }
    }
    foreach ($a in $actions.Keys) {
        if (-not $referencedActions.Contains($a)) { $warns += "orphan action: $a (workflow から未参照)" }
    }

    # lookup 先テーブル
    foreach ($dir in $appDirs) {
        $json = Join-Path $dir.FullName 'app.json'
        if (!(Test-Path -LiteralPath $json)) { continue }
        $app = Get-Content -LiteralPath $json -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $app.PSObject.Properties['tables']) { continue }
        foreach ($t in @($app.tables.PSObject.Properties)) {
            foreach ($f in @($t.Value.fields)) {
                if ($f.type -eq 'lookup' -and $f.table -and !$mergedTables.ContainsKey([string]$f.table)) {
                    $errs += "lookup target missing: table '$($f.table)' (app '$($app.name)' table '$($t.Name)')"
                }
            }
        }
    }

    # forms ↔ handlers (省略可: ネガティブテストは apps のみを対象にする)
    if ($FormsDir -and (Test-Path -LiteralPath $FormsDir)) {
        foreach ($j in Get-ChildItem -LiteralPath $FormsDir -Filter '*.json') {
            $def = Get-Content -LiteralPath $j.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            $hs = $def.form.handlersScript
            if ($hs -and !(Test-Path -LiteralPath (Join-Path $FormsDir $hs))) {
                $errs += "handlers script missing: $hs (referenced by $($j.Name))"
            }
        }
        # 参照元は json + forms コード(handlers 同士の参照もあるため、自分自身だけ除外)
        $scope = @(Get-ChildItem -LiteralPath $FormsDir -Include '*.json', '*.ps1' -Recurse | Where-Object { $_.FullName -ne $h.FullName })
        foreach ($h in Get-ChildItem -LiteralPath $FormsDir -Filter '*.handlers.ps1') {
            $hit = $scope | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match [regex]::Escape($h.Name) } | Select-Object -First 1
            if (-not $hit) { $warns += "handler not referenced: $($h.Name) (json/forms コードから見つからない)" }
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

# --- ネガティブテスト: 意図的にズレた app を検出できること(検出力実証) ---
$tmp = Join-Path $env:TEMP ("contract-neg-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
try {
    $ok = Join-Path $tmp 'okapp'; New-Item -ItemType Directory -Path (Join-Path $ok 'scripts\actions') -Force | Out-Null
    '{"name":"okapp","title":"OK","workflows":[{"id":"wf1","name":"w","steps":[{"order":1,"action":"DoThing"}]}],"jobs":[{"name":"j1","title":"T1","workflowId":"wf1"}]}' |
        Set-Content -LiteralPath (Join-Path $ok 'app.json') -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $ok 'scripts\actions\DoThing.ps1') -Value 'function global:DoThing { }' -Encoding UTF8

    $bad = Join-Path $tmp 'badapp'; New-Item -ItemType Directory -Path $bad -Force | Out-Null
    '{"name":"badname","title":"BAD","workflows":[{"id":"wf1","name":"w","steps":[{"order":2,"action":"Missing"},{"order":1,"action":"Missing"}]},{"id":"wf1","name":"w2","steps":[{"order":1,"action":"Missing"}]}],"jobs":[{"name":"j1","title":"T1","workflowId":"nope"},{"name":"j2","title":"J2","script":"scripts\\nope.ps1"},{"name":"j3"}]}' |
        Set-Content -LiteralPath (Join-Path $bad 'app.json') -Encoding UTF8

    $n = Test-Contracts -AppsDir $tmp
    $all = ($n.Errors -join ' | ')
    foreach ($expect in @('app name mismatch', 'duplicate workflow id', 'steps not ordered',
                          "action 'Missing'", "workflowId 'nope' not in workflows",
                          'script not found', 'neither workflowId nor script',
                          'duplicate job title')) {
        if ($all -notmatch [regex]::Escape($expect)) { throw ("negative test: expected finding not raised: " + $expect) }
    }
    Write-Output ("negative test: " + $n.Errors.Count + " findings detected as designed")
} finally {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
}

Write-Output 'CONTRACT CHECK: ALL PASS'
