# gamp doctor : vérifie l'installation et dit quoi faire. Rien n'est modifié sans --fix, qui ne fait que le sans-risque
# (php-cgi orphelins arrêtés, jonctions current refaites) et ne touche jamais un programme étranger.

function New-GampCheck {
    param([Parameter(Mandatory)][string] $Id, [Parameter(Mandatory)][ValidateSet('ok', 'warning', 'error')][string] $Status,
        [Parameter(Mandatory)][string] $Message, [string] $Fix, [scriptblock] $AutoFix, $AutoFixArg)
    # AutoFix est appelé avec AutoFixArg (pas de GetNewClosure : le bloc perdrait les fonctions de gamp)
    [pscustomobject]@{ id = $Id; status = $Status; message = $Message; fix = $Fix; autoFix = $AutoFix; autoFixArg = $AutoFixArg }
}

# Programme qui tient un port, s'il n'est pas un des processus donnés : $null sinon.
function Get-GampForeignPortOwner {
    param([Parameter(Mandatory)][int] $Port, [int[]] $Ours = @())
    $o = Get-GampPortOwner $Port
    if ($o -and $o.pid -notin $Ours) { $o } else { $null }
}

function Format-GampPortOwner { param($Owner) "$($Owner.name) (PID $($Owner.pid)$(if ($Owner.path) { ", $($Owner.path)" }))" }

# php-cgi de gamp dont le parent (httpd) n'existe plus : laissés par un Apache arrêté brutalement.
function Get-GampPhpCgiOrphan {
    $base = Get-GampPhpBase
    $all = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    $ids = @{}
    foreach ($p in $all) { $ids[[int] $p.ProcessId] = $p }
    @($all | Where-Object {
            $_.Name -eq 'php-cgi.exe' -and $_.ExecutablePath -and $_.ExecutablePath.StartsWith($base + '\', [StringComparison]::OrdinalIgnoreCase) -and
            -not ($ids.ContainsKey([int] $_.ParentProcessId) -and $ids[[int] $_.ParentProcessId].Name -eq 'httpd.exe')
        })
}

function Get-GampDoctorCheck {
    $checks = [System.Collections.Generic.List[object]]::new()
    $add = { param($c) $checks.Add($c) }

    # Socle
    try { [void] (Get-GampConfig); & $add (New-GampCheck 'config' ok 'gamp.ini lisible.') }
    catch { & $add (New-GampCheck 'config' error "gamp.ini : $($_.Exception.Message)" 'corriger gamp.ini (gamp config path)'); return $checks.ToArray() }
    $vc = Get-GampVcRedistInfo
    if ($vc.installed) { & $add (New-GampCheck 'vcredist' ok "Runtime Visual C++ $($vc.version).") }
    else { & $add (New-GampCheck 'vcredist' error 'Runtime Visual C++ absent : Apache, PHP et MariaDB ne démarrent pas.' 'gamp vcredist install') }

    # Apache
    $apache = Get-GampApacheInstalled
    if (-not $apache) { & $add (New-GampCheck 'apache' warning 'Apache n''est pas installé.' 'gamp install') }
    else {
        $settings = Get-GampApacheSetting
        if (-not (Test-Path -LiteralPath $apache.Paths.Conf)) { & $add (New-GampCheck 'apache.config' error 'Configuration d''Apache absente.' 'gamp apache config') }
        elseif ($vc.installed) {
            $t = Test-GampApacheConfigFile $apache.Paths $apache.Paths.Conf
            if ($t.Ok -and (Test-GampApacheConfigCurrent) -eq $false) {
                & $add (New-GampCheck 'apache.config' warning 'Configuration d''Apache valide mais pas à jour (gamp.ini modifié ou nouvelle version de gamp).' 'gamp apache restart')
            }
            elseif ($t.Ok) { & $add (New-GampCheck 'apache.config' ok 'Configuration d''Apache valide et à jour (httpd -t).') }
            else { & $add (New-GampCheck 'apache.config' error "Configuration d'Apache refusée : $($t.Output)" 'gamp apache config') }
        }
        $info = Get-GampApacheServiceInfo $apache.Paths $settings.Service
        $procs = @(Get-GampApacheProcess $apache.Paths $settings.Service)
        if ($info.state -eq 'absent') { & $add (New-GampCheck 'apache.service' warning "Pas de service $($info.name) : Apache ne démarre pas avec Windows." 'gamp apache service install') }
        elseif (-not $info.ours) { & $add (New-GampCheck 'apache.service' error "Le service $($info.name) existe mais lance un autre Apache : gamp n'y touche pas." 'changer [apache] service, ou supprimer ce service') }
        elseif ($info.state -eq 'running') { & $add (New-GampCheck 'apache.service' ok "Service $($info.name) en marche.") }
        elseif ($procs.Count) { & $add (New-GampCheck 'apache.service' ok 'Apache tourne dans une console (gamp apache run).') }
        else { & $add (New-GampCheck 'apache.service' warning "Service $($info.name) arrêté." 'gamp start') }
        $ours = @($procs | ForEach-Object Id)
        $ports = [ordered]@{ http_port = $settings.HttpPort }
        if (Test-GampHttpsActive) { $ports.https_port = $settings.HttpsPort }
        foreach ($k in $ports.Keys) {
            $o = Get-GampForeignPortOwner $ports[$k] $ours
            if ($o) { & $add (New-GampCheck "apache.$k" error "Port $($ports[$k]) pris par $(Format-GampPortOwner $o) : Apache ne peut pas démarrer." "arrêter ce programme, ou changer [apache] $k") }
            else { & $add (New-GampCheck "apache.$k" ok "Port $($ports[$k]) libre pour Apache.") }
        }
    }

    # PHP
    $installed = @(Get-GampPhpInstalled)
    if (-not $installed.Count) { & $add (New-GampCheck 'php' warning 'PHP n''est pas installé.' 'gamp php install') }
    else {
        foreach ($i in $installed) {
            if (Test-Path -LiteralPath $i.Paths.Ini) { & $add (New-GampCheck "php.$($i.Paths.Branch)" ok "PHP $($i.Marker['version']) : php.ini présent.") }
            else { & $add (New-GampCheck "php.$($i.Paths.Branch)" error "PHP $($i.Paths.Branch) : php.ini absent." "gamp php config $($i.Paths.Branch)") }
        }
        $default = Get-GampPhpDefault
        $link = Get-Item -LiteralPath (Join-Path (Get-GampPhpBase) 'current') -Force -ErrorAction SilentlyContinue
        if ($link -and $link.LinkType -eq 'Junction' -and $link.Target -eq $default.Paths.Dir) { & $add (New-GampCheck 'php.current' ok "bin/php/current -> PHP $($default.Paths.Branch).") }
        elseif ($link -and $link.LinkType -ne 'Junction') { & $add (New-GampCheck 'php.current' error 'bin/php/current est un vrai dossier, pas la jonction de gamp.' 'le déplacer ailleurs') }
        else { & $add (New-GampCheck 'php.current' warning "bin/php/current ne pointe pas vers la branche par défaut ($($default.Paths.Branch))." 'gamp doctor --fix' { [void] (Sync-GampPhp -NoApache) }) }
    }
    $orphans = @(Get-GampPhpCgiOrphan)
    if ($orphans.Count) {
        $list = @($orphans | ForEach-Object ProcessId)
        & $add (New-GampCheck 'php.orphans' warning "$($list.Count) php-cgi sans Apache (arrêt brutal d'Apache ?) : PID $($list -join ', ')." 'gamp doctor --fix' { param($ids) $ids | ForEach-Object { Stop-Process -Id $_ -Force -ErrorAction SilentlyContinue } } $list)
    }

    # MariaDB
    $mdbSettings = Get-GampMariaDbSetting
    $mdb = Get-GampMariaDbActive $mdbSettings
    if ($mdb) {
        $link = Get-Item -LiteralPath $mdb.Paths.Current -Force -ErrorAction SilentlyContinue
        if ($link -and $link.LinkType -eq 'Junction' -and $link.Target -eq $mdb.Paths.Dir) { & $add (New-GampCheck 'mariadb.current' ok "bin/mariadb/current -> MariaDB $($mdb.Paths.Branch).") }
        else {
            & $add (New-GampCheck 'mariadb.current' warning "bin/mariadb/current ne pointe pas vers la branche active ($($mdb.Paths.Branch))." 'gamp doctor --fix' { param($dir) Set-GampMariaDbCurrent $dir } $mdb.Paths.Dir)
        }
        $info = Get-GampMariaDbServiceInfo $mdbSettings
        $serving = Test-GampMariaDbServing $mdb.Paths
        if ($info.state -eq 'absent') { & $add (New-GampCheck 'mariadb.service' warning "Pas de service $($info.name) : MariaDB ne démarre pas avec Windows." 'gamp mariadb service install') }
        elseif (-not $info.ours) { & $add (New-GampCheck 'mariadb.service' error "Le service $($info.name) existe mais lance un autre MariaDB : gamp n'y touche pas." 'changer [mariadb] service, ou supprimer ce service') }
        elseif ($serving) { & $add (New-GampCheck 'mariadb.service' ok "MariaDB $($mdb.Marker['version']) répond (compte $($mdbSettings.User)).") }
        elseif ($info.state -eq 'running') { & $add (New-GampCheck 'mariadb.service' error "Service $($info.name) en marche mais MariaDB ne répond pas avec le compte de gamp." 'gamp log mariadb ; vérifier [mariadb] password') }
        else { & $add (New-GampCheck 'mariadb.service' warning "Service $($info.name) arrêté." 'gamp start') }
        if (-not $serving) {
            $o = Get-GampForeignPortOwner $mdbSettings.Port @(Get-GampMariaDbProcess $mdbSettings | ForEach-Object Id)
            if ($o) { & $add (New-GampCheck 'mariadb.port' error "Port $($mdbSettings.Port) pris par $(Format-GampPortOwner $o) (autre MySQL ou MariaDB ?)." 'arrêter ce programme, ou changer [mariadb] port') }
        }
    }

    # HTTPS
    $ca = Get-GampHttpsCa
    if (-not $ca) { & $add (New-GampCheck 'https' ok 'HTTPS local inactif (facultatif : gamp https install).') }
    else {
        if (Test-GampHttpsCaTrusted $ca) { & $add (New-GampCheck 'https.ca' ok "CA locale reconnue par Windows (jusqu'au $($ca.NotAfter.ToString('yyyy-MM-dd'))).") }
        else { & $add (New-GampCheck 'https.ca' error 'CA locale non reconnue par Windows : les navigateurs refusent les sites en HTTPS.' 'gamp https install') }
        if ($apache) {
            $names = @(Get-GampSite $apache.Paths.Www -Quiet | Where-Object Host | ForEach-Object Host)
            if (Test-GampHttpsCertificateCurrent $ca (Join-Path $apache.Paths.SslDir 'localhost.crt') $names) { & $add (New-GampCheck 'https.certificate' ok "Certificat des sites à jour ($($names.Count + 1) noms).") }
            else { & $add (New-GampCheck 'https.certificate' warning 'Certificat des sites à refaire (dossier ajouté dans www/, ou expiration proche).' 'gamp apache restart') }
        }
    }

    # Mailpit
    $mailpit = Get-GampMailpitInstalled
    if ($mailpit -and -not @(Get-GampMailpitProcess $mailpit.Paths).Count) {
        $ms = Get-GampMailpitSetting
        foreach ($k in 'smtp_port', 'http_port') {
            $port = if ($k -eq 'smtp_port') { $ms.SmtpPort } else { $ms.HttpPort }
            $o = Get-GampPortOwner $port
            if ($o) { & $add (New-GampCheck "mailpit.$k" warning "Port $port pris par $(Format-GampPortOwner $o) : gamp mailpit run échouera." "arrêter ce programme, ou changer [mailpit] $k") }
        }
    }

    # PATH
    $path = Get-GampPathStatus
    $missing = @($path.entries | Where-Object { -not $_.inPath })
    if ($missing.Count) { & $add (New-GampCheck 'path' warning "Absent du PATH de l'utilisateur : $(@($missing.path) -join ', ')." 'gamp path install') }
    else { & $add (New-GampCheck 'path' ok 'gamp, php et mariadb dans le PATH de l''utilisateur.') }
    foreach ($exe in 'php.exe', 'mariadb.exe') {
        $t = $path.tools[$exe]
        if ($t.found -and -not $t.gamp) { & $add (New-GampCheck "path.$exe" warning "Une console trouve $($t.found) avant celui de gamp." 'retirer ce dossier du PATH (souvent celui du système)') }
    }
    $checks.ToArray()
}

Register-GampCommand -Name 'doctor' `
    -Summary 'Vérifie l''installation (ports, services, configuration, HTTPS, PATH) et dit quoi faire' `
    -Description 'Sans option, rien n''est modifié. --fix fait seulement ce qui est sans risque : php-cgi orphelins arrêtés, jonctions current refaites ; un programme étranger n''est jamais touché.' `
    -Parameters @(@{ Name = 'fix'; Type = 'switch'; Description = 'Corriger ce qui peut l''être sans risque' }) `
    -Handler {
        param($p, $ctx)
        $checks = @(Get-GampDoctorCheck)
        $fixed = @()
        if ($p.fix) {
            foreach ($c in @($checks | Where-Object { $_.autoFix -and $_.status -ne 'ok' })) {
                try { & $c.autoFix $c.autoFixArg; $fixed += $c.id } catch { Add-GampWarning "$($c.id) : correction impossible ($($_.Exception.Message))." }
            }
            if ($fixed.Count) { $checks = @(Get-GampDoctorCheck) }
        }
        [ordered]@{
            ok       = -not @($checks | Where-Object status -EQ 'error').Count
            errors   = @($checks | Where-Object status -EQ 'error').Count
            warnings = @($checks | Where-Object status -EQ 'warning').Count
            fixed    = $fixed
            checks   = @($checks | ForEach-Object { [ordered]@{ id = $_.id; status = $_.status; message = $_.message; fix = $_.fix; autoFix = [bool] $_.autoFix } })
        }
    } `
    -Format {
        param($d)
        $tag = @{ ok = 'OK       '; warning = 'ATTENTION'; error = 'KO       ' }
        foreach ($c in $d.checks) { "$($tag[$c.status]) $($c.message)$(if ($c.status -ne 'ok' -and $c.fix) { "  -> $($c.fix)" })" }
        ''
        if (@($d.fixed).Count) { "Corrigé : $($d.fixed -join ', ')" }
        "$($d.errors) erreur(s), $($d.warnings) avertissement(s)."
    }
