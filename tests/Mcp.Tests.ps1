# Serveur MCP : outils générés depuis le registre, arguments, puis échange stdio de bout en bout
# (ancienne poignée de main, révision 2026-07-28, erreurs du protocole et des outils).

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile -WithCommands) { . $f.FullName }
    $script:root = New-GampTestRoot -WithSpace
    $script:GampHome = Join-Path $root 'bin\gamp'

    # Envoie des messages (une ligne JSON chacun) à « gamp mcp » et renvoie les réponses, par id.
    function Invoke-McpSession {
        param([object[]] $Messages)
        $psi = [Diagnostics.ProcessStartInfo]::new([Environment]::ProcessPath)
        foreach ($a in @('-NoLogo', '-NoProfile', '-File', (Join-Path $root 'bin\gamp\gamp.ps1'), 'mcp')) { $psi.ArgumentList.Add($a) }
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
        $psi.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
        $p = [Diagnostics.Process]::Start($psi)
        $err = $p.StandardError.ReadToEndAsync()
        foreach ($m in $Messages) { $p.StandardInput.WriteLine($(if ($m -is [string]) { $m } else { ConvertTo-Json $m -Depth 20 -Compress })) }
        $p.StandardInput.Close()
        $out = $p.StandardOutput.ReadToEnd()
        $p.WaitForExit()
        $byId = @{}
        foreach ($l in ($out -split "`r?`n" | Where-Object { $_ })) {
            $r = ConvertFrom-Json $l -AsHashtable
            $byId["$($r['id'])"] = $r
        }
        [pscustomobject]@{ Responses = $byId; Lines = @($out -split "`r?`n" | Where-Object { $_ }); Stderr = $err.Result; ExitCode = $p.ExitCode }
    }
    $script:modernMeta = @{ 'io.modelcontextprotocol/protocolVersion' = '2026-07-28'; 'io.modelcontextprotocol/clientCapabilities' = @{} }
}

AfterAll {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Outils générés' {
    It 'lecture et écriture séparées, noms valides, chaque commande une seule fois' {
        $tools = @(Get-GampMcpTool)
        $tools.Name | ForEach-Object { $_ | Should -Match '^[a-z]+_(read|write)$' }
        @($tools.Name | Select-Object -Unique).Count | Should -Be $tools.Count
        foreach ($t in $tools) {
            foreach ($c in $t.Commands.Values) { $c.ReadOnly | Should -Be ($t.Kind -eq 'read') -Because "$($c.Name) dans $($t.Name)" }
            $t.Definition.annotations.readOnlyHint | Should -Be ($t.Kind -eq 'read')
        }
        $all = @($tools | ForEach-Object { $_.Commands.Values } | ForEach-Object Name)
        @($all | Select-Object -Unique).Count | Should -Be $all.Count
        $expected = @(Get-GampCommand | Where-Object { -not $_.Foreground -and $_.Name -ne 'help' -and $_.Words[0] -ne 'mcp' -and $_.Name -notin $script:GampMenuHidden } | ForEach-Object Name)
        ($all | Sort-Object) | Should -Be ($expected | Sort-Object)
    }

    It 'SQL : query en lecture, exec en écriture ; premier plan exclu' {
        $tools = @(Get-GampMcpTool)
        ($tools | Where-Object Name -eq 'db_read').Commands.Keys | Should -Contain 'query'
        ($tools | Where-Object Name -eq 'db_write').Commands.Keys | Should -Contain 'exec'
        ($tools | ForEach-Object { $_.Commands.Values } | Where-Object Foreground) | Should -BeNullOrEmpty
    }

    It 'arguments par nom : --nom=valeur, case cochée, liste après --' {
        ConvertTo-GampMcpArgument (Get-GampCommand 'php use') @{ branch = '8.2' } | Should -Be @('php', 'use', '--branch=8.2')
        ConvertTo-GampMcpArgument (Get-GampCommand 'db drop') ([ordered]@{ name = 'blog'; 'dry-run' = $true }) | Should -Be @('db', 'drop', '--name=blog', '--dry-run')
        ConvertTo-GampMcpArgument (Get-GampCommand 'db query') @{ sql = 'SELECT a=1 -- x' } | Should -Be @('db', 'query', '--sql=SELECT a=1 -- x')
        ConvertTo-GampMcpArgument (Get-GampCommand 'backup') @{ databases = @('blog', 'shop') } | Should -Be @('backup', '--', 'blog', 'shop')
        { ConvertTo-GampMcpArgument (Get-GampCommand 'php use') @{ version = '8.2' } } | Should -Throw '*inconnu*'
    }
}

Describe 'gamp mcp (stdio)' {
    It 'ancienne poignée de main, liste et appel d''outil' {
        $s = Invoke-McpSession @(
            @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{ protocolVersion = '2025-06-18'; capabilities = @{}; clientInfo = @{ name = 'test'; version = '1' } } }
            @{ jsonrpc = '2.0'; method = 'notifications/initialized' }
            @{ jsonrpc = '2.0'; id = 2; method = 'tools/list'; params = @{} }
            @{ jsonrpc = '2.0'; id = 3; method = 'tools/call'; params = @{ name = 'gamp_read'; arguments = @{ command = 'version' } } }
            @{ jsonrpc = '2.0'; id = 4; method = 'ping' }
        )
        $s.ExitCode | Should -Be 0
        $s.Lines.Count | Should -Be 4   # la notification n'a pas de réponse ; rien d'autre sur stdout
        $s.Responses['1'].result.protocolVersion | Should -Be '2025-06-18'
        $s.Responses['1'].result.serverInfo.name | Should -Be 'gamp'
        $s.Responses['2'].result.tools.name | Should -Contain 'php_write'
        $call = $s.Responses['3'].result
        $call.isError | Should -BeFalse
        $call.structuredContent.data.root | Should -Be $root
        (ConvertFrom-Json $call.content[0].text -AsHashtable).ok | Should -BeTrue
        $s.Responses['4'].result | Should -Not -BeNullOrEmpty
    }

    It 'révision 2026-07-28 : server/discover, version dans _meta' {
        $s = Invoke-McpSession @(
            @{ jsonrpc = '2.0'; id = 'd'; method = 'server/discover'; params = @{ _meta = $modernMeta } }
            @{ jsonrpc = '2.0'; id = 'l'; method = 'tools/list'; params = @{ _meta = $modernMeta } }
            @{ jsonrpc = '2.0'; id = 'v'; method = 'tools/list'; params = @{ _meta = @{ 'io.modelcontextprotocol/protocolVersion' = '1900-01-01' } } }
        )
        $d = $s.Responses['d'].result
        $d.supportedVersions | Should -Contain '2026-07-28'
        $d.capabilities.Contains('tools') | Should -BeTrue
        $d._meta['io.modelcontextprotocol/serverInfo'].name | Should -Be 'gamp'
        $s.Responses['l'].result.ttlMs | Should -BeGreaterThan 0
        $s.Responses['v'].error.code | Should -Be -32022
        $s.Responses['v'].error.data.requested | Should -Be '1900-01-01'
    }

    It 'erreurs : protocole (méthode, outil inconnus, JSON illisible) et outil (isError)' {
        $s = Invoke-McpSession @(
            @{ jsonrpc = '2.0'; id = 1; method = 'nope' }
            @{ jsonrpc = '2.0'; id = 2; method = 'tools/call'; params = @{ name = 'nope_read'; arguments = @{} } }
            @{ jsonrpc = '2.0'; id = 3; method = 'tools/call'; params = @{ name = 'php_write'; arguments = @{ command = 'use'; arguments = @{ branch = '9.9' } } } }
            @{ jsonrpc = '2.0'; id = 4; method = 'tools/call'; params = @{ name = 'php_read'; arguments = @{ command = 'use' } } }
            'pas du json'
        )
        $s.Responses['1'].error.code | Should -Be -32601
        $s.Responses['2'].error.code | Should -Be -32602
        $s.Responses['3'].result.isError | Should -BeTrue
        $s.Responses['3'].result.structuredContent.error.code | Should -Be 'not_found'
        $s.Responses['4'].result.isError | Should -BeTrue
        $s.Responses[''].error.code | Should -Be -32700
    }
}

Describe 'mcp install / remove (configuration de Claude Desktop)' {
    BeforeAll {
        $script:cfgDir = Join-Path $root 'claude'
        New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
    }

    It 'ajoute gamp sans toucher au reste, rejouable, puis le retire' {
        $file = Join-Path $cfgDir 'claude_desktop_config.json'
        $original = '{"mcpServers":{"autre":{"command":"x","args":["un"]}},"preferences":{"quand":"2026-12-09T10:00:00Z","vide":[],"rien":null,"n":1.5,"texte":"accentué"}}'
        [IO.File]::WriteAllText($file, $original)

        $r = Invoke-GampCommandHandler 'mcp install' @{ config = $file }
        $r.changed | Should -BeTrue
        Test-Path -LiteralPath $r.backup | Should -BeTrue
        $c = ConvertFrom-Json ([IO.File]::ReadAllText($file)) -AsHashtable -DateKind String
        $c.mcpServers.gamp.command | Should -Be 'pwsh'
        $c.mcpServers.gamp.args[4] | Should -Be (Join-Path $root 'bin\gamp\gamp.ps1')
        $c.mcpServers.autre.args | Should -Be @('un')
        $c.preferences.quand | Should -Be '2026-12-09T10:00:00Z'
        $c.preferences.texte | Should -Be 'accentué'
        $c.preferences.Contains('rien') | Should -BeTrue

        (Invoke-GampCommandHandler 'mcp install' @{ config = $file }).changed | Should -BeFalse

        $r = Invoke-GampCommandHandler 'mcp remove' @{ config = $file }
        $r.changed | Should -BeTrue
        $c = ConvertFrom-Json ([IO.File]::ReadAllText($file)) -AsHashtable -DateKind String
        $c.mcpServers.Contains('gamp') | Should -BeFalse
        (ConvertTo-Json $c -Depth 20 -Compress) | Should -Be (ConvertTo-Json (ConvertFrom-Json $original -AsHashtable -DateKind String) -Depth 20 -Compress)
        (Invoke-GampCommandHandler 'mcp remove' @{ config = $file }).changed | Should -BeFalse
    }

    It 'crée le fichier absent, refuse un JSON illisible sans y toucher' {
        $new = Join-Path $cfgDir 'neuf.json'
        $r = Invoke-GampCommandHandler 'mcp install' @{ config = $new }
        $r.backup | Should -BeNullOrEmpty
        (ConvertFrom-Json ([IO.File]::ReadAllText($new)) -AsHashtable).mcpServers.Contains('gamp') | Should -BeTrue

        $bad = Join-Path $cfgDir 'casse.json'
        [IO.File]::WriteAllText($bad, '{ "mcpServers": ')
        { Invoke-GampCommandHandler 'mcp install' @{ config = $bad } } | Should -Throw -ExpectedMessage '*JSON illisible*'
        [IO.File]::ReadAllText($bad) | Should -Be '{ "mcpServers": '
    }

    It 'groupe Claude Desktop dans le menu, absent des outils MCP' {
        (Get-GampMenuGroup | Where-Object Key -eq 'mcp').Label | Should -Be 'Claude Desktop'
        @(Get-GampMcpTool | Where-Object Group -eq 'mcp').Count | Should -Be 0
    }
}
