# ght.ps1 - gh (GitHub CLI) 1:1 mit PowerShell-Argument-Completer
#
# Einbindung in $profile:
#     . ~/tools/GH_Tools/ght.ps1
#
# Empfohlen (zeigt Beschreibung/Titel als Tooltip im Auswahlmenue):
#     Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
#
# Funktionsweise:
#   - `ght` reicht alle Argumente unveraendert an `gh` weiter.
#   - Befehle, Unterbefehle und Flags (inkl. Beschreibung) kommen direkt von
#     `gh __complete` -> immer exakt identisch zu gh, auch bei neuen Versionen.
#   - Wo gh keine Werte liefert (PR-Nummer, Run-ID, Secret-Name, ...), ergaenzt
#     dieser Completer die Werte dynamisch ueber gh (Titel im Tooltip).
#   - -R/--repo wird an alle Hilfsaufrufe weitergereicht.

function ght { & gh @args }

$global:GhtCache = @{}

# ---------------------------------------------------------------------------
# Hilfsfunktionen
# ---------------------------------------------------------------------------

# Fuehrt gh aus (stderr verworfen), cached die Zeilen kurz. Fehler -> leere Liste.
function global:Invoke-GhtGh {
    param([string[]]$GhArgs, [int]$Ttl = 20)
    $key = "$($PWD.Path)|$($GhArgs -join ' ')"
    $hit = $global:GhtCache[$key]
    if ($hit -and ((Get-Date) - $hit.Time).TotalSeconds -lt $Ttl) { return $hit.Data }
    $out = & gh @GhArgs 2>$null
    $data = if ($LASTEXITCODE -eq 0 -and $out) { @($out) } else { @() }
    $global:GhtCache[$key] = @{ Time = Get-Date; Data = $data }
    $data
}

function global:Invoke-GhtJson {
    param([string[]]$GhArgs)
    $lines = Invoke-GhtGh $GhArgs
    if (-not $lines) { return @() }
    try { @(($lines -join "`n") | ConvertFrom-Json) } catch { @() }
}

# Tooltip: einzeilig, gekuerzt, nie leer (CompletionResult verlangt Text).
function global:Format-GhtTip {
    param([string]$Text, [string]$Fallback)
    $t = ($Text -replace '\s+', ' ').Trim()
    if (-not $t) { $t = $Fallback }
    if ($t.Length -gt 200) { $t = $t.Substring(0, 197) + '...' }
    $t
}

# Quoting fuer Werte mit Sonderzeichen; '@me' muss in PowerShell gequotet werden.
function global:Format-GhtValue {
    param([string]$Value)
    if ($Value -match '[\s''"`$;,(){}|&<>#]|^@') { "'" + $Value.Replace("'", "''") + "'" } else { $Value }
}

function global:New-GhtResult {
    param([string]$Value, [string]$Tip, [string]$Prefix = '', [string]$Type = 'ParameterValue')
    $text = $Prefix + (Format-GhtValue $Value)
    [System.Management.Automation.CompletionResult]::new($text, $Value, $Type, (Format-GhtTip $Tip $Value))
}

# Native gh-Completion: liefert @{ Items = @(@{Value;Tip}); Directive = n }
function global:Invoke-GhtNative {
    param([string[]]$GhArgs)
    $out = & gh __complete @GhArgs 2>$null
    $items = @(); $directive = 0
    foreach ($line in @($out)) {
        if ($line -match '^:(\d+)$') { $directive = [int]$Matches[1]; continue }
        if (-not $line -or $line -like 'Completion ended*') { continue }
        $v, $d = $line -split "`t", 2
        $items += [pscustomobject]@{ Value = $v; Tip = $d }
    }
    @{ Items = $items; Directive = $directive }
}

# Flags eines Befehls aus `gh <cmd> --help`: Name (kurz+lang) -> @{Long; TakesValue}
function global:Get-GhtFlagInfo {
    param([string[]]$Path)
    $key = "flaginfo|$($Path -join ' ')"
    $hit = $global:GhtCache[$key]
    if ($hit -and ((Get-Date) - $hit.Time).TotalSeconds -lt 3600) { return $hit.Data }
    $map = @{ '-R' = @{ Long = '--repo'; TakesValue = $true }; '--repo' = @{ Long = '--repo'; TakesValue = $true } }
    $help = & gh @Path --help 2>$null
    foreach ($line in @($help)) {
        if ($line -match '^\s{2,}(?:(-\w),\s+)?(--[\w-]+)(?:\s+(\S+))?\s{2,}\S') {
            $fi = @{ Long = $Matches[2]; TakesValue = [bool]$Matches[3] }
            $map[$Matches[2]] = $fi
            if ($Matches[1]) { $map[$Matches[1]] = $fi }
        }
    }
    $global:GhtCache[$key] = @{ Time = Get-Date; Data = $map }
    $map
}

# ---------------------------------------------------------------------------
# Provider: liefern Objekte mit Value und Tip
# ---------------------------------------------------------------------------

function global:Get-GhtProviderItems {
    param([string]$Name, [string]$Arg, $Ctx)
    $R = $Ctx.RepoArgs
    $rp = if ($Ctx.Repo) { $Ctx.Repo } else { '{owner}/{repo}' }
    $mk = { param($v, $t) [pscustomobject]@{ Value = "$v"; Tip = $t } }

    switch ($Name) {
        'pr' {
            Invoke-GhtJson (@('pr', 'list', '--state', $Arg, '--limit', '100', '--json', 'number,title,headRefName,author,state,isDraft') + $R) | ForEach-Object {
                $st = if ($_.state -ne 'OPEN') { "[$($_.state)] " } elseif ($_.isDraft) { '[DRAFT] ' } else { '' }
                & $mk $_.number "$st$($_.title)  [$($_.headRefName)] (@$($_.author.login))"
            }
        }
        'issue' {
            Invoke-GhtJson (@('issue', 'list', '--state', $Arg, '--limit', '100', '--json', 'number,title,state,labels') + $R) | ForEach-Object {
                $lb = if ($_.labels) { '  {' + (($_.labels | ForEach-Object name) -join ', ') + '}' } else { '' }
                $st = if ($_.state -ne 'OPEN') { "[$($_.state)] " } else { '' }
                & $mk $_.number "$st$($_.title)$lb"
            }
        }
        'run' {
            Invoke-GhtJson (@('run', 'list', '--limit', '40', '--json', 'databaseId,displayTitle,workflowName,headBranch,status,conclusion') + $R) |
                Where-Object { $Arg -ne 'active' -or $_.status -ne 'completed' } | ForEach-Object {
                    $res = if ($_.conclusion) { $_.conclusion } else { $_.status }
                    & $mk $_.databaseId "$($_.workflowName) - $($_.displayTitle)  [$($_.headBranch)] $res"
                }
        }
        'secret' {
            $extra = @()
            foreach ($f in '--env', '--org', '--user', '--app') { if ($Ctx.Flags[$f] -and $Ctx.Flags[$f] -isnot [bool]) { $extra += $f, $Ctx.Flags[$f] } }
            Invoke-GhtJson (@('secret', 'list', '--json', 'name,updatedAt') + $extra + $R) | ForEach-Object {
                & $mk $_.name "aktualisiert $($_.updatedAt)"
            }
        }
        'variable' {
            $extra = @()
            foreach ($f in '--env', '--org') { if ($Ctx.Flags[$f] -and $Ctx.Flags[$f] -isnot [bool]) { $extra += $f, $Ctx.Flags[$f] } }
            Invoke-GhtJson (@('variable', 'list', '--json', 'name,value') + $extra + $R) | ForEach-Object { & $mk $_.name $_.value }
        }
        'workflow' {
            Invoke-GhtJson (@('workflow', 'list', '--all', '--json', 'id,name,state,path') + $R) | ForEach-Object {
                $leaf = if ($_.path) { Split-Path $_.path -Leaf } else { "$($_.id)" }   # geloeschte Workflows: nur ID
                & $mk $leaf "$($_.name) ($($_.state), id $($_.id))"
            }
        }
        'release' {
            Invoke-GhtJson (@('release', 'list', '--limit', '50', '--json', 'tagName,name,isLatest,isDraft,isPrerelease') + $R) | ForEach-Object {
                $fl = @(if ($_.isLatest) { 'latest' }; if ($_.isDraft) { 'draft' }; if ($_.isPrerelease) { 'pre-release' }) -join ', '
                & $mk $_.tagName "$($_.name)$(if ($fl) { "  ($fl)" })"
            }
        }
        'label' {
            Invoke-GhtJson (@('label', 'list', '--limit', '100', '--json', 'name,description') + $R) | ForEach-Object { & $mk $_.name $_.description }
        }
        'cache' {
            Invoke-GhtJson (@('cache', 'list', '--limit', '50', '--json', 'id,key,ref,sizeInBytes') + $R) | ForEach-Object {
                & $mk $_.id "$($_.key)  [$($_.ref)]"
            }
        }
        'gist' {
            # gist list kennt keine JSON-Ausgabe; bei Pipe-Ausgabe ist sie tab-separiert
            Invoke-GhtGh @('gist', 'list', '--limit', '50') | ForEach-Object {
                $c = $_ -split "`t"
                if ($c.Count -ge 2) { & $mk $c[0] "$($c[1])  ($($c[2]), $($c[3]))" }
            }
        }
        'repo' {
            Invoke-GhtJson @('repo', 'list', '--limit', '100', '--json', 'nameWithOwner,description') | ForEach-Object { & $mk $_.nameWithOwner $_.description }
        }
        'codespace' {
            Invoke-GhtJson @('codespace', 'list', '--json', 'name,displayName,repository') | ForEach-Object { & $mk $_.name "$($_.displayName)  [$($_.repository)]" }
        }
        'branch' {
            if (-not $Ctx.Repo) {
                $local = & git branch --all --format='%(refname:short)' 2>$null
                foreach ($b in @($local)) { if ($b -and $b -notmatch 'HEAD') { & $mk ($b -replace '^origin/', '') $b } }
            }
            Invoke-GhtGh @('api', "repos/$rp/branches?per_page=100", '--jq', '.[].name') | ForEach-Object { & $mk $_ 'Branch' }
        }
        'user' {
            & $mk '@me' 'eigener Account'
            Invoke-GhtGh @('api', "repos/$rp/assignees?per_page=100", '--jq', '.[].login') | ForEach-Object { & $mk $_ 'Benutzer' }
        }
        'milestone' {
            Invoke-GhtGh @('api', "repos/$rp/milestones?per_page=100", '--jq', '.[].title') | ForEach-Object { & $mk $_ 'Milestone' }
        }
        'environment' {
            Invoke-GhtGh @('api', "repos/$rp/environments", '--jq', '.environments[].name') | ForEach-Object { & $mk $_ 'Environment' }
        }
    }
}

# Positionsargumente: "<befehl> <unterbefehl>" -> Provider je Positionsindex ('name:arg')
$global:GhtPositional = @{}
& {
    $add = { param($cmd, $subs, $prov) foreach ($s in $subs) { $global:GhtPositional["$cmd $s"] = @($prov) } }
    & $add 'pr' 'checkout', 'checks', 'close', 'edit', 'merge', 'ready', 'update-branch', 'review' 'pr:open'
    & $add 'pr' 'view', 'diff', 'comment', 'lock', 'unlock', 'revert' 'pr:all'
    & $add 'pr' 'reopen' 'pr:closed'
    & $add 'issue' 'close', 'pin' 'issue:open'
    & $add 'issue' 'reopen' 'issue:closed'
    & $add 'issue' 'view', 'comment', 'edit', 'delete', 'develop', 'lock', 'unlock', 'unpin' 'issue:all'
    $global:GhtPositional['issue transfer'] = @('issue:all', 'repo')
    & $add 'run' 'watch', 'cancel' 'run:active'
    & $add 'run' 'view', 'rerun', 'delete', 'download' 'run:all'
    & $add 'secret' 'set', 'delete' 'secret'
    & $add 'variable' 'get', 'set', 'delete' 'variable'
    & $add 'workflow' 'run', 'view', 'enable', 'disable' 'workflow'
    & $add 'release' 'view', 'delete', 'download', 'edit', 'upload', 'delete-asset' 'release'
    & $add 'label' 'delete', 'edit' 'label'
    & $add 'gist' 'view', 'edit', 'delete', 'rename', 'clone' 'gist'
    & $add 'cache' 'delete' 'cache'
    & $add 'repo' 'view', 'clone', 'fork', 'edit', 'delete', 'archive', 'unarchive', 'rename' 'repo'
}

# Flag-Werte: lange Flagnamen -> Provider
$global:GhtFlagProviders = @{
    '--repo' = 'repo'
    '--base' = 'branch'; '--head' = 'branch'; '--branch' = 'branch'
    '--assignee' = 'user'; '--author' = 'user'; '--add-assignee' = 'user'; '--remove-assignee' = 'user'
    '--label' = 'label'; '--add-label' = 'label'; '--remove-label' = 'label'
    '--milestone' = 'milestone'
    '--workflow' = 'workflow'
    '--env' = 'environment'
    '--codespace' = 'codespace'
}

# ---------------------------------------------------------------------------
# Haupt-Completion
# ---------------------------------------------------------------------------

function global:Get-GhtCompletion {
    param($Word, $Ast, $Cursor)

    # Zeile bis zum Cursor in Tokens zerlegen
    $text = $Ast.Extent.Text
    $rel = $Cursor - $Ast.Extent.StartOffset
    if ($rel -lt $text.Length) { $text = $text.Substring(0, $rel) }
    $toks = @([regex]::Matches($text, '"[^"]*"|''[^'']*''|\S+') | ForEach-Object { $_.Value -replace '^["'']|["'']$', '' })
    # Der AST-Extent endet vor abschliessenden Leerzeichen -> Cursor hinter dem Extent = neues leeres Wort
    $newWord = ($Cursor -gt $Ast.Extent.EndOffset) -or ($text -match '\s$')
    if (-not $newWord -and $toks.Count -gt 0) { $toks = @($toks | Select-Object -SkipLast 1) }
    $prior = @($toks | Select-Object -Skip 1)   # ohne "ght"

    $toResults = {
        param($items, $prefix, $type)
        foreach ($i in $items) {
            $v = $i.Value
            if ($prefix -and $v.StartsWith($prefix)) { $v = $v.Substring($prefix.Length) }
            New-GhtResult $v $i.Tip $prefix $type
        }
    }

    # 1) Flagnamen -> nur nativ
    if ($Word -like '-*' -and $Word -notlike '*=*') {
        $n = Invoke-GhtNative (@($prior) + @($Word))
        return & $toResults $n.Items '' 'ParameterName'
    }

    # 2) Befehlspfad (max. 2 fuehrende Nicht-Flags)
    $path = @()
    foreach ($t in $prior) { if ($t -like '-*' -or $path.Count -ge 2) { break }; $path += $t }
    if ($path.Count -lt 2) {
        $n = Invoke-GhtNative (@($prior) + @($Word))
        return & $toResults $n.Items '' 'ParameterValue'
    }

    # 3) Tokens nach dem Pfad auswerten: Flags, Flag-Werte, Positionsargumente
    $info = Get-GhtFlagInfo $path
    $rest = @($prior | Select-Object -Skip $path.Count)
    $flags = @{}; $positional = @(); $pending = $null
    for ($k = 0; $k -lt $rest.Count; $k++) {
        $t = $rest[$k]
        if ($t -eq '--') { $positional += @($rest | Select-Object -Skip ($k + 1)); break }
        if ($t -like '--*=*') {
            $nm, $val = $t -split '=', 2
            $long = if ($info[$nm]) { $info[$nm].Long } else { $nm }
            $flags[$long] = $val
        } elseif ($t -like '-*') {
            $fi = $info[$t]
            if ($fi -and $fi.TakesValue) {
                if ($k + 1 -lt $rest.Count) { $flags[$fi.Long] = $rest[$k + 1]; $k++ } else { $pending = $fi }
            } else {
                $flags[$(if ($fi) { $fi.Long } else { $t })] = $true
            }
        } else { $positional += $t }
    }
    $repo = if ($flags['--repo'] -and $flags['--repo'] -isnot [bool]) { [string]$flags['--repo'] } else { $null }
    $ctx = @{ Repo = $repo; RepoArgs = $(if ($repo) { @('-R', $repo) } else { @() }); Flags = $flags }

    # Flag-Wert-Kontext bestimmen
    $flagLong = $null; $prefix = ''; $valueWord = $Word
    if ($pending) { $flagLong = $pending.Long }
    elseif ($Word -match '^(-{1,2}[\w-]+)=(.*)$') {
        $fi = $info[$Matches[1]]
        $flagLong = if ($fi) { $fi.Long } else { $Matches[1] }
        $prefix = "$($Matches[1])="; $valueWord = $Matches[2]
    }

    $wild = [WildcardPattern]::Escape($valueWord) + '*'

    if ($flagLong) {
        $n = Invoke-GhtNative (@($prior) + @($Word))
        if ($n.Items.Count) { return & $toResults $n.Items $prefix 'ParameterValue' }
        $prov = $global:GhtFlagProviders[$flagLong]
        if (-not $prov) { return }
        $items = Get-GhtProviderItems $prov '' $ctx
    } else {
        $n = Invoke-GhtNative (@($prior) + @($Word))
        if ($n.Items.Count) { return & $toResults $n.Items '' 'ParameterValue' }
        $spec = $global:GhtPositional["$($path[0]) $($path[1])"]
        if (-not $spec -or $positional.Count -ge $spec.Count -or -not $spec[$positional.Count]) { return }
        $name, $arg = $spec[$positional.Count] -split ':', 2
        $items = Get-GhtProviderItems $name $arg $ctx
        $prefix = ''
    }

    $items = @($items | Where-Object { $_.Value -like $wild } | Group-Object Value | ForEach-Object { $_.Group[0] })
    foreach ($i in $items) { New-GhtResult $i.Value $i.Tip $prefix }
}

Register-ArgumentCompleter -Native -CommandName ght -ScriptBlock {
    param($wordToComplete, $commandAst, $cursorPosition)
    try { Get-GhtCompletion $wordToComplete $commandAst $cursorPosition } catch { }
}
