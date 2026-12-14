# Serveur MCP (stdio) : gamp piloté par Claude Desktop et les autres clients MCP.
# Outils générés depuis le registre : un outil de lecture et un d'écriture par groupe du menu (php_read, php_write...),
# commandes au premier plan exclues. Chaque appel lance « gamp <commande> --json » dans un processus à part (même
# chemin que la ligne de commande ; rien d'autre que le protocole n'atteint stdout).
# Révision 2026-07-28 (sans poignée de main : server/discover, version dans _meta) et anciennes (initialize).

$script:GampMcpModernVersions = @('2026-07-28')
$script:GampMcpLegacyVersions = @('2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05')

$script:GampMcpInstructions = @'
gamp gère Apache, PHP, MariaDB et Mailpit sur ce poste Windows. Chaque outil prend `command` (une commande du groupe) et `arguments` (ses paramètres, par nom) ; le résultat est l'enveloppe JSON de gamp : { ok, command, data, warnings, error: { code, message, details } }.
- Outils *_read : sans effet sur le poste. Outils *_write : modifient l'installation ; décrire à l'utilisateur ce qui va changer.
- Commande admin : une fenêtre UAC s'affiche sur l'écran de l'utilisateur, qui doit l'accepter.
- Ne jamais modifier les fichiers générés (httpd.conf, php.ini, my.ini) : config_write (config set) puis régénérer (apache config, php config, mariadb config).
- SQL : db_read (query, compte en lecture seule garanti par le serveur) ; db_write (exec) pour écrire ; db drop avec dry-run d'abord.
- download_failed : demander à l'utilisateur de télécharger details.page et de placer le fichier dans details.cacheDir sous le nom details.fileName, puis relancer.
- Dépannage : gamp_write, command doctor.
'@

function Get-GampMcpVersion {
    $file = (Get-GampPath).Version
    if (Test-Path -LiteralPath $file) { (Get-Content -LiteralPath $file -Raw).Trim() } else { '0.0.0' }
}

# Outils : @{ Name; Group; Kind = read|write; Commands = @{ label = commande } ; Definition = objet MCP }.
function Get-GampMcpTool {
    foreach ($g in @(Get-GampMenuGroup | Where-Object Key -ne 'mcp')) {
        $items = @($g.Items | Where-Object { -not $_.Command.Foreground })
        foreach ($kind in 'read', 'write') {
            $selected = @($items | Where-Object { $_.Command.ReadOnly -eq ($kind -eq 'read') })
            if (-not $selected.Count) { continue }
            $base = if ($g.Key -eq 'general') { 'gamp' } else { $g.Key }
            $name = "${base}_$kind"
            $commands = [ordered]@{}
            foreach ($it in $selected) { $commands[$it.Label] = $it.Command }

            $lines = [Collections.Generic.List[string]]::new()
            $lines.Add($(if ($kind -eq 'read') { "$($g.Label) : lecture seule (rien n'est modifié)." } else { "$($g.Label) : modifie l'installation." }))
            $lines.Add('Commandes (`command`) et leurs `arguments` :')
            foreach ($label in $commands.Keys) {
                $c = $commands[$label]
                $admin = if ($c.RequiresAdmin) { ' [admin : fenêtre UAC]' } else { '' }
                $lines.Add("- $label : $($c.Summary)$admin")
                foreach ($p in $c.Parameters) {
                    $type = if ($p.Type -eq 'switch') { 'booléen' } elseif ($p.Variadic) { 'liste' } else { $p.Type }
                    $extra = @($(if ($p.Required) { 'obligatoire' }), $(if ($p.Values.Count) { "valeurs : $($p.Values -join ', ')" }), $(if ($null -ne $p.Default -and $p.Type -ne 'switch') { "défaut : $($p.Default)" })) | Where-Object { $_ }
                    $lines.Add("    - $($p.Name) ($type$(if ($extra) { ', ' + ($extra -join ', ') })) : $($p.Description)")
                }
            }
            $definition = [ordered]@{
                name        = $name
                title       = "gamp : $($g.Label) ($(if ($kind -eq 'read') { 'lecture' } else { 'modification' }))"
                description = $lines -join "`n"
                inputSchema = [ordered]@{
                    type                 = 'object'
                    properties           = [ordered]@{
                        command   = [ordered]@{ type = 'string'; enum = @($commands.Keys); description = 'Commande du groupe' }
                        arguments = [ordered]@{ type = 'object'; description = 'Paramètres de la commande par nom, ex : {"branch": "8.2", "force": true}'; additionalProperties = $true }
                    }
                    required             = @('command')
                    additionalProperties = $false
                }
                annotations = if ($kind -eq 'read') {
                    [ordered]@{ readOnlyHint = $true; destructiveHint = $false; idempotentHint = $true; openWorldHint = $false }
                } else {
                    [ordered]@{ readOnlyHint = $false; destructiveHint = $true; idempotentHint = $false; openWorldHint = $true }
                }
            }
            [pscustomobject]@{ Name = $name; Group = $g.Key; Kind = $kind; Commands = $commands; Definition = $definition }
        }
    }
}

# Arguments MCP (par nom) -> ligne de commande : --nom=valeur, switch = --nom, liste (variadique) après --.
function ConvertTo-GampMcpArgument {
    param([Parameter(Mandatory)] $Command, [System.Collections.IDictionary] $Arguments = @{})
    $list = [Collections.Generic.List[string]]::new()
    foreach ($w in $Command.Words) { $list.Add($w) }
    $byName = @{}
    foreach ($p in $Command.Parameters) { $byName[$p.Name] = $p }
    $rest = @()
    foreach ($k in $Arguments.Keys) {
        $p = $byName[$k]
        if (-not $p) { throw (New-GampError unknown_option "Paramètre inconnu pour '$($Command.Name)' : $k (attendus : $(@($Command.Parameters.Name) -join ', '))") }
        $v = $Arguments[$k]
        if ($null -eq $v) { continue }
        if ($p.Type -eq 'switch') {
            if ($v -is [bool]) { if ($v) { $list.Add("--$k") } } else { $list.Add("--$k=$v") }
            continue
        }
        if ($p.Variadic) { $rest += @($v | ForEach-Object { "$_" }); continue }
        if ($v -is [System.Collections.IList] -and $v -isnot [string]) { throw (New-GampError invalid_argument "$k attend une seule valeur, pas une liste") }
        if ($v -is [bool]) { $v = if ($v) { 'true' } else { 'false' } }
        $list.Add("--$k=$v")
    }
    if ($rest.Count) { $list.Add('--'); foreach ($r in $rest) { $list.Add($r) } }
    $list.ToArray()
}

# Lance gamp dans un processus à part et attend la fin ; renvoie @{ ExitCode; Stdout; Stderr }.
function Invoke-GampChild {
    param([string[]] $Arguments)
    $psi = [Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
    foreach ($a in @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:GampHome 'gamp.ps1')) + $Arguments) { $psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $psi.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    $psi.WorkingDirectory = (Get-GampPath).Root
    $proc = [Diagnostics.Process]::Start($psi)
    $proc.StandardInput.Close()
    $out = $proc.StandardOutput.ReadToEndAsync()
    $err = $proc.StandardError.ReadToEndAsync()
    $proc.WaitForExit()
    $r = [pscustomobject]@{ ExitCode = $proc.ExitCode; Stdout = $out.Result; Stderr = $err.Result }
    $proc.Dispose()
    $r
}

function New-GampMcpToolResult {
    param([string] $Text, $Structured, [bool] $IsError)
    $result = [ordered]@{ resultType = 'complete'; content = @([ordered]@{ type = 'text'; text = $Text }); isError = $IsError }
    if ($null -ne $Structured) { $result.structuredContent = $Structured }
    $result
}

function Invoke-GampMcpToolCall {
    param([Parameter(Mandatory)] $Tools, $Params)
    $name = [string] $Params['name']
    $tool = $Tools | Where-Object Name -eq $name | Select-Object -First 1
    if (-not $tool) { throw [GampMcpError]::new(-32602, "Outil inconnu : $name") }
    $arguments = $Params['arguments']
    if ($null -eq $arguments) { $arguments = @{} }
    if ($arguments -isnot [System.Collections.IDictionary]) { throw [GampMcpError]::new(-32602, 'arguments doit être un objet') }
    $label = [string] $arguments['command']
    if (-not $label -or -not $tool.Commands.Contains($label)) {
        return New-GampMcpToolResult "command doit valoir : $(@($tool.Commands.Keys) -join ', ')" $null $true
    }
    $commandArgs = $arguments['arguments']
    if ($null -eq $commandArgs) { $commandArgs = @{} }
    if ($commandArgs -isnot [System.Collections.IDictionary]) { return New-GampMcpToolResult 'arguments doit être un objet (paramètres par nom).' $null $true }
    try { $cli = ConvertTo-GampMcpArgument $tool.Commands[$label] $commandArgs }
    catch { return New-GampMcpToolResult $_.Exception.Message $null $true }

    $run = Invoke-GampChild (@($cli) + '--json')
    $envelope = $null
    try { $envelope = ConvertFrom-Json $run.Stdout -AsHashtable } catch { }
    if (-not ($envelope -is [System.Collections.IDictionary]) -or -not $envelope.Contains('ok')) {
        return New-GampMcpToolResult "gamp n'a pas renvoyé de JSON (code $($run.ExitCode)).`n$($run.Stdout)`n$($run.Stderr)".Trim() $null $true
    }
    New-GampMcpToolResult (ConvertTo-Json $envelope -Depth 32 -Compress) $envelope (-not $envelope['ok'])
}

class GampMcpError : Exception {
    [int] $Code
    $Data
    GampMcpError([int] $code, [string] $message) : base($message) { $this.Code = $code }
    GampMcpError([int] $code, [string] $message, $data) : base($message) { $this.Code = $code; $this.Data = $data }
}

# Traite un message JSON-RPC ; renvoie la réponse, ou $null pour une notification.
function Invoke-GampMcpMessage {
    param([Parameter(Mandatory)] $State, [Parameter(Mandatory)][System.Collections.IDictionary] $Message)
    $isRequest = $Message.Contains('id')
    $id = $Message['id']
    $method = [string] $Message['method']
    $params = $Message['params']
    if ($null -eq $params) { $params = @{} }
    if (-not $isRequest) { return $null }   # notifications (initialized, cancelled...) : rien à répondre

    $serverInfo = [ordered]@{ name = 'gamp'; version = $State.Version }
    try {
        $meta = if ($params -is [System.Collections.IDictionary]) { $params['_meta'] } else { $null }
        $requested = if ($meta -is [System.Collections.IDictionary]) { $meta['io.modelcontextprotocol/protocolVersion'] } else { $null }
        $all = @($script:GampMcpModernVersions) + @($script:GampMcpLegacyVersions)
        if ($requested -and $requested -notin $all) {
            throw [GampMcpError]::new(-32022, 'Unsupported protocol version', [ordered]@{ supported = $all; requested = $requested })
        }
        $result = switch ($method) {
            'initialize' {
                # Ancienne poignée de main : la version demandée si on la connaît, sinon la plus récente des anciennes.
                $v = [string] $params['protocolVersion']
                [ordered]@{
                    protocolVersion = if ($v -in $script:GampMcpLegacyVersions) { $v } else { $script:GampMcpLegacyVersions[0] }
                    capabilities    = [ordered]@{ tools = [ordered]@{} }
                    serverInfo      = $serverInfo
                    instructions    = $script:GampMcpInstructions
                }
            }
            'server/discover' {
                [ordered]@{
                    resultType        = 'complete'
                    supportedVersions = $all
                    capabilities      = [ordered]@{ tools = [ordered]@{} }
                    instructions      = $script:GampMcpInstructions
                    ttlMs             = 3600000
                    cacheScope        = 'public'
                }
            }
            'ping' { [ordered]@{} }
            'tools/list' {
                [ordered]@{ resultType = 'complete'; tools = @($State.Tools | ForEach-Object Definition); ttlMs = 300000; cacheScope = 'public' }
            }
            'tools/call' { Invoke-GampMcpToolCall $State.Tools $params }
            default { throw [GampMcpError]::new(-32601, "Méthode inconnue : $method") }
        }
        if ($result -is [System.Collections.IDictionary] -and $method -ne 'initialize') {
            $result['_meta'] = [ordered]@{ 'io.modelcontextprotocol/serverInfo' = $serverInfo }
        }
        [ordered]@{ jsonrpc = '2.0'; id = $id; result = $result }
    } catch {
        $e = $_.Exception
        while ($e -and $e -isnot [GampMcpError] -and $e.InnerException) { $e = $e.InnerException }
        $err = if ($e -is [GampMcpError]) { [ordered]@{ code = $e.Code; message = $e.Message } } else { [ordered]@{ code = -32603; message = "$($_.Exception.Message)" } }
        if ($e -is [GampMcpError] -and $null -ne $e.Data) { $err.data = $e.Data }
        [ordered]@{ jsonrpc = '2.0'; id = $id; error = $err }
    }
}

# Boucle stdio : un message JSON par ligne ; stdout réservé au protocole, journal sur stderr.
function Start-GampMcpServer {
    [Console]::InputEncoding = [Text.UTF8Encoding]::new($false)
    $state = [pscustomobject]@{ Tools = @(Get-GampMcpTool); Version = Get-GampMcpVersion }
    [Console]::Error.WriteLine("gamp mcp $($state.Version) : $($state.Tools.Count) outils, en attente sur stdin")
    while ($null -ne ($line = [Console]::In.ReadLine())) {
        if (-not $line.Trim()) { continue }
        $response = $null
        try {
            $message = ConvertFrom-Json $line -AsHashtable -Depth 64
            if ($message -isnot [System.Collections.IDictionary]) { throw 'objet attendu' }
            $response = Invoke-GampMcpMessage $state $message
        } catch {
            $response = [ordered]@{ jsonrpc = '2.0'; id = $null; error = [ordered]@{ code = -32700; message = "Message illisible : $($_.Exception.Message)" } }
        }
        if ($null -ne $response) {
            [Console]::Out.WriteLine((ConvertTo-Json $response -Depth 64 -Compress -EscapeHandling EscapeNonAscii))
            [Console]::Out.Flush()
        }
    }
}

# --- Branchement à Claude Desktop : entrée mcpServers.gamp de claude_desktop_config.json ---

# Fichiers de configuration possibles de Claude Desktop (dossier existant) : installeur classique, Microsoft Store.
function Get-GampClaudeDesktopConfigCandidate {
    $dirs = @(
        Join-Path $env:APPDATA 'Claude'
        Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Packages') -Directory -Filter 'Claude_*' -ErrorAction Ignore | ForEach-Object { Join-Path $_.FullName 'LocalCache\Roaming\Claude' }
        Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Claude-Data') -Directory -Filter 'claude_*' -ErrorAction Ignore | ForEach-Object FullName
    )
    @($dirs | Where-Object { Test-Path -LiteralPath $_ -PathType Container } | ForEach-Object { Join-Path $_ 'claude_desktop_config.json' })
}

# Fichier à modifier : --config, sinon le seul fichier existant (ou le seul dossier de Claude Desktop).
function Resolve-GampClaudeDesktopConfig {
    param([string] $Path)
    if ($Path) {
        $full = [IO.Path]::GetFullPath($Path)
        if (-not (Test-Path -LiteralPath (Split-Path $full) -PathType Container)) { throw (New-GampError not_found "Dossier introuvable : $(Split-Path $full)" ([ordered]@{ path = $full })) }
        return $full
    }
    $candidates = @(Get-GampClaudeDesktopConfigCandidate)
    $files = @($candidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
    $pick = @(if ($files.Count) { $files } else { $candidates })
    if (-not $pick.Count) { throw (New-GampError not_found 'Claude Desktop introuvable (ni installeur classique, ni Microsoft Store). Donner le fichier avec --config.') }
    if ($pick.Count -gt 1) { throw (New-GampError usage "Plusieurs configurations de Claude Desktop : $($pick -join ' ; '). Choisir avec --config." ([ordered]@{ candidates = $pick })) }
    $pick[0]
}

# Entrée du serveur gamp : pwsh (un client Node ne lance pas un .cmd sans shell) et le gamp.ps1 de cette installation.
function Get-GampMcpServerEntry {
    [ordered]@{ command = 'pwsh'; args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:GampHome 'gamp.ps1'), 'mcp') }
}

# Lit le fichier JSON (absent ou vide = objet vide) ; dates gardées en texte pour réécrire le fichier à l'identique.
function Read-GampClaudeDesktopConfig {
    param([Parameter(Mandatory)][string] $File)
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return [ordered]@{} }
    $raw = [IO.File]::ReadAllText($File)
    if (-not $raw.Trim()) { return [ordered]@{} }
    $o = try { ConvertFrom-Json $raw -AsHashtable -DateKind String -Depth 1000 } catch { $null }
    if ($o -isnot [Collections.IDictionary]) { throw (New-GampError config_invalid "JSON illisible, fichier laissé tel quel : $File" ([ordered]@{ path = $File })) }
    $o
}

# Écrit le fichier après une copie datée de l'ancien (s'il existe) ; renvoie le chemin de la copie.
function Write-GampClaudeDesktopConfig {
    param([Parameter(Mandatory)][string] $File, [Parameter(Mandatory)] $Config)
    $json = ConvertTo-Json $Config -Depth 100 -WarningAction Stop
    $backup = $null
    if (Test-Path -LiteralPath $File -PathType Leaf) {
        $backup = "$File.bak-gamp-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item -LiteralPath $File -Destination $backup
    }
    [IO.File]::WriteAllText($File, $json + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
    $backup
}

$script:GampMcpRestartHint = 'Quitter complètement Claude Desktop (icône près de l''horloge > Quitter) puis le relancer pour prendre en compte le changement.'

Register-GampCommand -Name 'mcp install' `
    -Summary 'Branche gamp à Claude Desktop (serveur MCP gamp dans sa configuration)' `
    -Description 'Ajoute ou met à jour l''entrée mcpServers.gamp de claude_desktop_config.json avec le chemin de cette installation de gamp ; le reste du fichier est gardé, l''ancien fichier copié en .bak-gamp-<date>. Rejouable (corrige le chemin si gamp a été déplacé). Claude Desktop doit être relancé ensuite.' `
    -Parameters @(
        @{ Name = 'config'; Description = 'Fichier claude_desktop_config.json (défaut : trouvé automatiquement)' }
    ) `
    -Examples @('gamp mcp install') `
    -Handler {
        param($p, $ctx)
        $file = Resolve-GampClaudeDesktopConfig $p['config']
        $config = Read-GampClaudeDesktopConfig $file
        if (-not $config.Contains('mcpServers') -or $config['mcpServers'] -isnot [Collections.IDictionary]) { $config['mcpServers'] = [ordered]@{} }
        $entry = Get-GampMcpServerEntry
        $current = $config['mcpServers']['gamp']
        $changed = $null -eq $current -or (ConvertTo-Json $current -Depth 20 -Compress) -ne (ConvertTo-Json $entry -Depth 20 -Compress)
        $backup = $null
        if ($changed) {
            $config['mcpServers']['gamp'] = $entry
            $backup = Write-GampClaudeDesktopConfig $file $config
            Add-GampWarning $script:GampMcpRestartHint
        }
        [ordered]@{ path = $file; changed = $changed; backup = $backup; server = $entry }
    } `
    -Format {
        param($d)
        if (-not $d.changed) { return "gamp est déjà branché à Claude Desktop : $($d.path)" }
        "gamp branché à Claude Desktop : $($d.path)"
        if ($d.backup) { "Copie de l'ancien fichier : $($d.backup)" }
    }

Register-GampCommand -Name 'mcp remove' `
    -Summary 'Débranche gamp de Claude Desktop (retire le serveur MCP gamp de sa configuration)' `
    -Description 'Retire l''entrée mcpServers.gamp de claude_desktop_config.json ; le reste du fichier est gardé, l''ancien fichier copié en .bak-gamp-<date>.' `
    -Parameters @(
        @{ Name = 'config'; Description = 'Fichier claude_desktop_config.json (défaut : trouvé automatiquement)' }
    ) `
    -Examples @('gamp mcp remove') `
    -Handler {
        param($p, $ctx)
        $file = Resolve-GampClaudeDesktopConfig $p['config']
        $config = Read-GampClaudeDesktopConfig $file
        $servers = $config['mcpServers']
        $changed = $servers -is [Collections.IDictionary] -and $servers.Contains('gamp')
        $backup = $null
        if ($changed) {
            $servers.Remove('gamp')
            $backup = Write-GampClaudeDesktopConfig $file $config
            Add-GampWarning $script:GampMcpRestartHint
        }
        [ordered]@{ path = $file; changed = $changed; backup = $backup }
    } `
    -Format {
        param($d)
        if (-not $d.changed) { return "gamp n'est pas branché à Claude Desktop : $($d.path)" }
        "gamp débranché de Claude Desktop : $($d.path)"
        "Copie de l'ancien fichier : $($d.backup)"
    }

Register-GampCommand -Name 'mcp' -Foreground `
    -Summary 'Serveur MCP (stdio) pour Claude Desktop et les autres clients MCP' `
    -Description 'Lancé par le client MCP, pas à la main : lit les requêtes sur stdin, répond sur stdout. Outils par groupe, lecture et écriture séparées (php_read, php_write, db_read...). Brancher à Claude Desktop : gamp mcp install, ou à la main (Paramètres > Développeur > Modifier la configuration) :"mcpServers": { "gamp": { "command": "pwsh", "args": ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "<racine de gamp>\\bin\\gamp\\gamp.ps1", "mcp"] } } (pwsh plutôt que gamp.cmd : un client Node ne lance pas un .cmd sans shell).' `
    -Examples @('gamp mcp') `
    -Handler {
        param($p, $ctx)
        Start-GampMcpServer
        $null
    }
