# gamp install : installation guidée (questions en console, options sinon), rejouable : ce qui est déjà en place est
# sauté (les mises à jour, c'est gamp upgrade). Une seule fenêtre UAC pour les étapes administrateur (services, HTTPS),
# plus une au début si le runtime Visual C++ manque (Apache, PHP et MariaDB en ont besoin pour s'installer).

function Read-GampYesNo {
    param([Parameter(Mandatory)][string] $Question, [bool] $Default = $true)
    $hint = if ($Default) { '[O/n]' } else { '[o/N]' }
    while ($true) {
        $a = (Read-Host "$Question $hint").Trim().ToLowerInvariant()
        if ($a -eq '') { return $Default }
        if ($a -in 'o', 'oui', 'y', 'yes') { return $true }
        if ($a -in 'n', 'non', 'no') { return $false }
    }
}

# Option donnée sur la ligne de commande (--x ou --x=valeur) : distingue « absente » de « false ».
function Test-GampOptionGiven {
    param([string[]] $Arguments, [Parameter(Mandatory)][string] $Name)
    [bool] @($Arguments | Where-Object { $_ -match "^--$([regex]::Escape($Name))(=|$)" }).Count
}

# Étapes administrateur, dans le processus élevé si besoin (une fenêtre UAC pour toutes).
function Invoke-GampAdminStep {
    param([Parameter(Mandatory)][string[]] $Flags, $Context)
    if (Test-GampAdmin) {
        $params = @{}
        foreach ($f in $Flags) { $params[$f] = $true }
        return Invoke-GampCommandHandler 'install system' $params $Context
    }
    if ($Context.Globals.NoElevate) { throw (New-GampError admin_required "Étapes administrateur ($($Flags -join ', ')) : relancer sans --no-elevate pour accepter la fenêtre UAC.") }
    $r = Invoke-GampElevated (@('install', 'system') + @($Flags | ForEach-Object { "--$_" }) + @('--json'))
    $env = $r.Envelope
    if (-not $env['ok']) {
        $e = $env['error']
        throw (New-GampError ([string] $e['code']) ([string] $e['message']) $e['details'])
    }
    foreach ($w in @($env['warnings'])) { if ($w) { Add-GampWarning $w } }
    $env['data']
}

Register-GampCommand -Name 'install system' -RequiresAdmin `
    -Summary 'Étapes administrateur de gamp install : services Apache et MariaDB, HTTPS local' `
    -Description 'Appelée par gamp install (une seule fenêtre UAC) ; utilisable seule.' `
    -Parameters @(
        @{ Name = 'vcredist'; Type = 'switch'; Description = 'Runtime Visual C++' }
        @{ Name = 'apache-service'; Type = 'switch'; Description = 'Service Windows d''Apache' }
        @{ Name = 'mariadb-service'; Type = 'switch'; Description = 'Service Windows de MariaDB' }
        @{ Name = 'https'; Type = 'switch'; Description = 'CA locale reconnue par Windows' }
    ) `
    -Handler {
        param($p, $ctx)
        $map = [ordered]@{ vcredist = 'vcredist install'; 'apache-service' = 'apache service install'; 'mariadb-service' = 'mariadb service install'; https = 'https install' }
        $actions = [ordered]@{}
        foreach ($k in $map.Keys) { if ($p[$k]) { $actions[$k] = @{ Block = { param($n) [void] (Invoke-GampCommandHandler $n -Context $ctx); 'done' }; Arg = $map[$k] } } }
        if (-not $actions.Count) { throw (New-GampError missing_argument 'Aucune étape demandée (--vcredist, --apache-service, --mariadb-service, --https).') }
        Invoke-GampEachComponent $actions 'Étape administrateur'
    } `
    -Format { param($d) foreach ($k in $d.Keys) { "${k} : fait" } }

Register-GampCommand -Name 'install' `
    -Summary 'Installation guidée : Apache, PHP, MariaDB, Mailpit, services, HTTPS, PATH, Claude Desktop' `
    -Description 'En console, pose les questions qui ne sont pas données en option. Sans console (--json, script, IA), seules les options comptent : Apache et la dernière branche de PHP par défaut. Rejouable : ce qui est déjà installé est sauté (mises à jour : gamp upgrade).' `
    -Parameters @(
        @{ Name = 'php'; Description = 'Branches de PHP séparées par des virgules (défaut : latest)' }
        @{ Name = 'mariadb'; Type = 'switch'; Description = 'Installer MariaDB (dernière LTS)' }
        @{ Name = 'mailpit'; Type = 'switch'; Description = 'Installer Mailpit' }
        @{ Name = 'services'; Type = 'switch'; Description = 'Services Windows d''Apache et MariaDB, puis démarrage (admin)' }
        @{ Name = 'https'; Type = 'switch'; Description = 'HTTPS local (admin)' }
        @{ Name = 'path'; Type = 'switch'; Description = 'Ajouter gamp, php et mariadb au PATH de l''utilisateur' }
        @{ Name = 'claude'; Type = 'switch'; Description = 'Brancher gamp à Claude Desktop (serveur MCP)' }
    ) `
    -Examples @('gamp install', 'gamp install --php 8.6,8.2 --mariadb --mailpit --services --https --path --claude --json') `
    -Handler {
        param($p, $ctx)
        $interactive = Test-GampInteractive $ctx.Globals
        $say = { param($m) if (-not $ctx.Globals.Json) { Write-GampStderr $m } }
        $ask = {
            param($name, $question)
            if (Test-GampOptionGiven $ctx.Arguments $name) { return [bool] $p[$name] }
            if ($interactive) { return Read-GampYesNo $question }
            $false
        }
        $phpSpec = if ($p.Contains('php')) { $p.php } elseif ($interactive) { $a = (Read-Host 'Branches de PHP, séparées par des virgules [latest]').Trim(); if ($a) { $a } else { 'latest' } } else { 'latest' }
        $wantMariaDb = & $ask 'mariadb' 'Installer MariaDB ?'
        $wantMailpit = & $ask 'mailpit' 'Installer Mailpit (capture des mails) ?'
        $wantServices = & $ask 'services' 'Créer les services Windows (démarrage avec Windows, une fenêtre UAC) ?'
        $wantHttps = & $ask 'https' 'Activer le HTTPS local (même fenêtre UAC) ?'
        $wantPath = & $ask 'path' 'Ajouter gamp, php et mariadb au PATH ?'
        # Question posée seulement si Claude Desktop est installé
        $wantClaude = if ((Test-GampOptionGiven $ctx.Arguments 'claude') -or @(Get-GampClaudeDesktopConfigCandidate).Count) { & $ask 'claude' 'Brancher gamp à Claude Desktop ?' } else { $false }

        $done = [ordered]@{}
        if (-not (Get-GampVcRedistInfo).installed) {
            & $say 'Runtime Visual C++ absent : installation (fenêtre UAC)...'
            $done.vcredist = (Invoke-GampAdminStep @('vcredist') $ctx).vcredist
        }
        & $say 'Apache...'
        $done.apache = if (Get-GampApacheInstalled) { 'present' } else { (Install-GampApache -Interactive:$interactive).action }

        $done.php = [ordered]@{}
        foreach ($spec in (ConvertTo-GampList $phpSpec)) {
            $rel = Resolve-GampRelease 'php' $spec
            & $say "PHP $($rel.branch)..."
            $done.php[$rel.branch] = if (Get-GampPhpInstalled | Where-Object { $_.Paths.Branch -eq $rel.branch }) { 'present' } else { (Install-GampPhp -Version $rel.branch -Interactive:$interactive).action }
        }
        if ($wantMariaDb) {
            & $say 'MariaDB...'
            $done.mariadb = if (Get-GampMariaDbActive) { 'present' } else { (Install-GampMariaDb -Interactive:$interactive).action }
        }
        if ($wantMailpit) {
            & $say 'Mailpit...'
            $done.mailpit = if (Get-GampMailpitInstalled) { 'present' } else { (Install-GampMailpit -Interactive:$interactive).action }
        }

        # Étapes administrateur : seulement ce qui manque, une seule fenêtre UAC
        $flags = @()
        if ($wantServices) {
            $a = Get-GampApacheInstalled
            if ((Get-GampApacheServiceInfo $a.Paths (Get-GampApacheSetting).Service).state -eq 'absent') { $flags += 'apache-service' }
            if ((Get-GampMariaDbActive) -and (Get-GampMariaDbServiceInfo (Get-GampMariaDbSetting)).state -eq 'absent') { $flags += 'mariadb-service' }
        }
        if ($wantHttps) {
            $ca = Get-GampHttpsCa
            if (-not $ca -or -not (Test-GampHttpsCaTrusted $ca)) { $flags += 'https' }
        }
        if ($flags.Count) {
            & $say "Étapes administrateur ($($flags -join ', ')) : fenêtre UAC..."
            $done.system = Invoke-GampAdminStep $flags $ctx
        }
        if ($wantPath) { $done.path = (Invoke-GampCommandHandler 'path install' -Context $ctx).changed }
        if ($wantClaude) { $done.claude = (Invoke-GampCommandHandler 'mcp install' -Context $ctx).changed }
        if ($wantServices) {
            & $say 'Démarrage...'
            $done.start = Invoke-GampServiceAction 'start' $ctx
        }
        [ordered]@{ steps = $done; status = Invoke-GampCommandHandler 'status' -Context $ctx }
    } `
    -Format {
        param($d)
        ''
        Format-GampText $d.steps
        ''
        & (Get-GampCommand 'status').Format $d.status
        ''
        'Vérifier : gamp doctor'
    }
