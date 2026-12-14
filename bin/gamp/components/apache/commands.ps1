# Commandes Apache.

Register-GampCommand -Name 'apache status' -ReadOnly `
    -Summary 'État d''Apache : version installée, service, port' `
    -Handler {
        param($p, $ctx)
        $i = Get-GampApacheInstalled
        $settings = Get-GampApacheSetting
        if (-not $i) { return [ordered]@{ installed = $false; port = $settings.HttpPort; portOwner = Get-GampPortOwner $settings.HttpPort } }
        [ordered]@{
            installed = $true
            version   = $i.Marker['version']
            branch    = $i.Paths.Branch
            fcgid     = $i.Marker['fcgid']
            path      = $i.Paths.Dir
            conf      = $i.Paths.Conf
            confReady = Test-Path -LiteralPath $i.Paths.Conf
            service   = Get-GampApacheServiceInfo $i.Paths $settings.Service
            processes = @(Get-GampApacheProcess $i.Paths $settings.Service).Count
            port      = $settings.HttpPort
            portOwner = Get-GampPortOwner $settings.HttpPort
            httpsPort = if (Test-GampHttpsActive) { $settings.HttpsPort } else { $null }
            url       = Get-GampSiteUrl $settings 'localhost'
        }
    }

Register-GampCommand -Name 'apache install' `
    -Summary 'Installe ou met à jour Apache et mod_fcgid' `
    -Description 'Télécharge la dernière version de la branche ([apache] branch), l''installe dans bin/apache/apache-<branche>, génère et teste la configuration. Mise à jour : l''Apache en place est arrêté le temps de l''échange puis redémarré ; retour à l''ancienne version si la configuration est refusée.' `
    -Parameters @(
        @{ Name = 'version'; Positional = $true; Description = 'latest, une branche (2.4) ou une version ; défaut : [apache] branch' }
        @{ Name = 'force'; Type = 'switch'; Description = 'Réinstalle même si la version est déjà en place' }
    ) `
    -Examples @('gamp apache install', 'gamp apache install --force') `
    -Handler {
        param($p, $ctx)
        Install-GampApache -Version $(if ($p.Contains('version')) { $p.version }) -Force:([bool] $p['force']) -Interactive:(Test-GampInteractive $ctx.Globals)
    } `
    -Format {
        param($d)
        switch ($d.action) {
            'unchanged' { "Apache $($d.version) est déjà à jour ($($d.path))." }
            'upgraded' { "Apache mis à jour : $($d.previous) -> $($d.version) (mod_fcgid $($d.fcgid))." }
            default { "Apache $($d.version) installé dans $($d.path) (mod_fcgid $($d.fcgid))." }
        }
        if ($d.Contains('service') -and $d.service -eq 'absent') { 'Démarrer : gamp apache service install (une fois, admin) puis gamp apache start ; ou gamp apache run' }
    }

Register-GampCommand -Name 'apache config' `
    -Summary 'Régénère la configuration d''Apache depuis gamp.ini et la teste' `
    -Description 'La configuration est testée (httpd -t) avant d''être mise en place ; si elle est refusée, rien n''est modifié. Si le service tourne, il est redémarré.' `
    -Parameters @(
        @{ Name = 'no-restart'; Type = 'switch'; Description = 'Ne pas redémarrer le service' }
    ) `
    -Handler {
        param($p, $ctx)
        $i = Get-GampApacheRequired
        $result = Update-GampApacheConfig $i.Paths
        $settings = Get-GampApacheSetting
        $info = Get-GampApacheServiceInfo $i.Paths $settings.Service
        $result.restarted = $false
        if ($info.ours -and (Get-GampApacheFirewallState $i.Paths $settings) -in 'missing', 'outdated', 'extra') {
            Add-GampWarning 'Pare-feu à mettre à jour pour [apache] allow : gamp apache service install (admin).'
        }
        if ($info.ours -and $info.state -eq 'running' -and -not $p['no-restart']) {
            Restart-Service -Name $settings.Service -ErrorAction Stop -WarningAction SilentlyContinue
            $result.restarted = $true
        }
        $result
    } `
    -Format { param($d) "Configuration à jour : $($d.conf)$(if ($d.restarted) { ' (Apache redémarré)' })" }

Register-GampCommand -Name 'apache test' -ReadOnly `
    -Summary 'Teste la configuration en place (httpd -t)' `
    -Handler {
        param($p, $ctx)
        $i = Get-GampApacheRequired
        if (-not (Test-Path -LiteralPath $i.Paths.Conf)) { throw (New-GampError not_found 'Configuration absente : gamp apache config') }
        $t = Test-GampApacheConfigFile $i.Paths $i.Paths.Conf
        if (-not $t.Ok) { throw (New-GampError config_invalid "Configuration refusée : $($t.Output)" ([ordered]@{ output = $t.Output })) }
        [ordered]@{ ok = $true; output = $t.Output }
    } `
    -Format { param($d) $d.output }

Register-GampCommand -Name 'apache start' `
    -Summary 'Démarre le service Apache' `
    -Description 'La configuration est régénérée (sites de www/, certificat HTTPS) et testée avant le démarrage.' `
    -Handler {
        param($p, $ctx)
        $i = Get-GampApacheRequired
        $settings = Get-GampApacheSetting
        Assert-GampApacheServiceOurs (Get-GampApacheServiceInfo $i.Paths $settings.Service)
        if ((Get-GampApacheServiceInfo $i.Paths $settings.Service).state -ne 'running') { [void] (Update-GampApacheConfig $i.Paths) }
        [ordered]@{ service = $settings.Service; result = Start-GampApacheService $i.Paths $settings }
    } `
    -Format { param($d) if ($d.result -eq 'already') { "Apache tourne déjà ($($d.service))." } else { "Apache démarré ($($d.service))." } }

Register-GampCommand -Name 'apache stop' `
    -Summary 'Arrête le service Apache' `
    -Handler {
        param($p, $ctx)
        $i = Get-GampApacheRequired
        $settings = Get-GampApacheSetting
        [ordered]@{ service = $settings.Service; result = Stop-GampApacheService $i.Paths $settings }
    } `
    -Format { param($d) switch ($d.result) { 'already' { 'Apache est déjà arrêté.' } 'absent' { "Pas de service $($d.service)." } default { 'Apache arrêté.' } } }

Register-GampCommand -Name 'apache restart' `
    -Summary 'Redémarre le service Apache après avoir régénéré et testé la configuration' `
    -Description 'La configuration est régénérée (sites de www/, certificat HTTPS) ; si elle est refusée, Apache n''est pas redémarré.' `
    -Handler {
        param($p, $ctx)
        $i = Get-GampApacheRequired
        $settings = Get-GampApacheSetting
        $info = Get-GampApacheServiceInfo $i.Paths $settings.Service
        Assert-GampApacheServiceOurs $info
        [void] (Update-GampApacheConfig $i.Paths)
        if ($info.state -eq 'running') { Restart-Service -Name $settings.Service -ErrorAction Stop -WarningAction SilentlyContinue; $r = 'restarted' }
        else { $r = Start-GampApacheService $i.Paths $settings }
        [ordered]@{ service = $settings.Service; result = $r }
    } `
    -Format { param($d) "Apache redémarré ($($d.service))." }

Register-GampCommand -Name 'apache run' -Foreground `
    -Summary 'Lance Apache dans cette console, sans service (Ctrl+C pour arrêter)' `
    -Handler {
        param($p, $ctx)
        $i = Get-GampApacheRequired
        $settings = Get-GampApacheSetting
        if (@(Get-GampApacheProcess $i.Paths $settings.Service).Count) { throw (New-GampError error 'Apache tourne déjà (service ou autre console) : gamp apache status') }
        [void] (Update-GampApacheConfig $i.Paths)
        Assert-GampApachePortFree $i.Paths $settings
        $url = Get-GampSiteUrl $settings 'localhost'
        if (-not $ctx.Globals.Json) { Write-GampStderr "Apache écoute sur $url (Ctrl+C pour arrêter ; journal : $($i.Paths.ErrorLog))" }
        & $i.Paths.Httpd -f $i.Paths.Conf
        $code = $LASTEXITCODE
        if ($code -ne 0) {
            throw (New-GampError error "Apache s'est arrêté avec le code $code." ([ordered]@{ exitCode = $code; errorLog = Get-GampLogTail $i.Paths.ErrorLog }))
        }
        [ordered]@{ exitCode = $code }
    } `
    -Format { param($d) 'Apache arrêté.' }

Register-GampCommand -Name 'apache service install' -RequiresAdmin `
    -Summary 'Crée le service Windows d''Apache (démarrage automatique)' `
    -Description 'Les utilisateurs du poste reçoivent le droit de démarrer et d''arrêter ce service : gamp apache start/stop/restart ne demandent plus les droits administrateur.' `
    -Handler {
        param($p, $ctx)
        $i = Get-GampApacheRequired
        $settings = Get-GampApacheSetting
        $info = Get-GampApacheServiceInfo $i.Paths $settings.Service
        if ($info.state -ne 'absent' -and -not $info.ours) { Assert-GampApacheServiceOurs $info }
        if (-not (Test-Path -LiteralPath $i.Paths.Conf)) { [void] (Update-GampApacheConfig $i.Paths) }
        $created = $false
        if ($info.state -eq 'absent') {
            $r = Invoke-GampNative $i.Paths.Httpd @('-k', 'install', '-n', $settings.Service, '-f', $i.Paths.Conf)
            if ($r.ExitCode -ne 0 -or -not (Get-GampService $settings.Service)) {
                throw (New-GampError error "Création du service refusée : $(($r.Stdout + $r.Stderr).Trim())")
            }
            Set-Service -Name $settings.Service -DisplayName "gamp Apache $($i.Paths.Branch)" -Description "Apache de gamp ($((Get-GampPath).Root))"
            $created = $true
        }
        [ordered]@{ service = $settings.Service; created = $created; rightsGranted = Grant-GampServiceControl $settings.Service; firewall = Sync-GampApacheFirewall $i.Paths $settings }
    } `
    -Format {
        param($d)
        if ($d.created) { "Service $($d.service) créé. Démarrer : gamp apache start" } else { "Service $($d.service) déjà présent (droits vérifiés)." }
        switch ($d.firewall) { 'created' { 'Pare-feu : Apache ouvert aux adresses de [apache] allow (réseaux privés).' } 'updated' { 'Pare-feu : règle mise à jour.' } 'removed' { 'Pare-feu : règle retirée ([apache] allow = local).' } }
    }

Register-GampCommand -Name 'apache service remove' -RequiresAdmin `
    -Summary 'Arrête et supprime le service Windows d''Apache' `
    -Handler {
        param($p, $ctx)
        $i = Get-GampApacheRequired
        $settings = Get-GampApacheSetting
        $info = Get-GampApacheServiceInfo $i.Paths $settings.Service
        if ($info.state -eq 'absent') { return [ordered]@{ service = $settings.Service; removed = $false } }
        Assert-GampApacheServiceOurs $info
        if ($info.state -ne 'stopped') { Stop-Service -Name $settings.Service -ErrorAction Stop -WarningAction SilentlyContinue }
        $r = Invoke-GampNative 'sc.exe' @('delete', $settings.Service)
        if ($r.ExitCode -ne 0) { throw (New-GampError error "Suppression du service refusée : $(($r.Stdout + $r.Stderr).Trim())") }
        [void] (Sync-GampApacheFirewall $i.Paths $settings -Remove)
        [ordered]@{ service = $settings.Service; removed = $true }
    } `
    -Format { param($d) if ($d.removed) { "Service $($d.service) supprimé." } else { "Pas de service $($d.service)." } }
