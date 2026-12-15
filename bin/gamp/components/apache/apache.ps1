# Apache : binaires seuls dans bin/apache/apache-<branche>, configuration générée dans bin/apache/conf,
# service Windows. httpd.exe est toujours lancé avec -f bin/apache/conf/httpd.conf : la conf du zip ne sert pas.
#
#   bin/apache/conf/httpd.conf   généré depuis gamp.ini
#   bin/apache/conf/gamp/*.conf  généré (PHP, sites, HTTPS)
#   bin/apache/conf/ssl/         certificat des sites (généré)
#   bin/apache/conf/user/*.conf  à l'utilisateur, jamais touché
#   bin/apache/vhosts/*.conf     à l'utilisateur, jamais touché

# Modules dont gamp a besoin ; [apache.modules] enabled en ajoute
$script:GampApacheBaseModules = @(
    'access_compat', 'alias', 'auth_basic', 'authn_core', 'authn_file', 'authz_core', 'authz_groupfile', 'authz_host',
    'authz_user', 'autoindex', 'dir', 'env', 'fcgid', 'filter', 'headers', 'log_config', 'mime', 'reqtimeout', 'setenvif',
    'socache_shmcb', 'ssl', 'version', 'vhost_alias'
)

# Fragments de configuration générés par les autres composants (PHP, sites...) : écrits dans conf/gamp/<nom>.conf.
# Generate reçoit (Paths, Settings) et renvoie le texte du fragment, ou $null pour ne rien écrire.
# Prepare (facultatif) est lancé une fois avant la génération, pour les fichiers dont la configuration dépend (certificat).
$script:GampApacheFragments = [ordered]@{}
$script:GampApachePrepare = [ordered]@{}

function Register-GampApacheFragment {
    param([Parameter(Mandatory)][string] $Name, [Parameter(Mandatory)][scriptblock] $Generate, [scriptblock] $Prepare)
    $script:GampApacheFragments[$Name] = $Generate
    if ($Prepare) { $script:GampApachePrepare[$Name] = $Prepare }
}

function Get-GampApachePath {
    param([string] $Branch = '2.4')
    $root = (Get-GampPath).Root
    $base = Join-Path $root 'bin\apache'
    $dir = Join-Path $base "apache-$Branch"
    [pscustomobject]@{
        Base        = $base
        Branch      = $Branch
        Dir         = $dir
        Httpd       = Join-Path $dir 'bin\httpd.exe'
        Modules     = Join-Path $dir 'modules'
        ConfDir     = Join-Path $base 'conf'
        Conf        = Join-Path $base 'conf\httpd.conf'
        GampConfDir = Join-Path $base 'conf\gamp'
        UserConfDir = Join-Path $base 'conf\user'
        VhostsDir   = Join-Path $base 'vhosts'
        SslDir      = Join-Path $base 'conf\ssl'
        Logs        = Join-Path $root 'logs'
        ErrorLog    = Join-Path $root 'logs\apache-error.log'
        Www         = Join-Path $root 'www'
    }
}

# Apache installé par gamp : @{ Paths; Marker } ou $null.
function Get-GampApacheInstalled {
    $base = Join-Path (Get-GampPath).Root 'bin\apache'
    if (-not (Test-Path -LiteralPath $base)) { return $null }
    $found = foreach ($d in Get-ChildItem -LiteralPath $base -Directory -Filter 'apache-*') {
        if ($d.Name -notmatch '^apache-(\d+\.\d+)$') { continue }
        $marker = Read-GampComponentMarker $d.FullName
        if ($marker) { [pscustomobject]@{ Paths = Get-GampApachePath $Matches[1]; Marker = $marker } }
    }
    @($found | Sort-Object { ConvertTo-GampVersionKey $_.Paths.Branch }) | Select-Object -Last 1
}

function Get-GampApacheRequired {
    $i = Get-GampApacheInstalled
    if (-not $i) { throw (New-GampError not_found 'Apache n''est pas installé par gamp : gamp apache install') }
    $i
}

function Get-GampApacheSetting {
    $cfg = Get-GampConfig
    [string[]] $allow = ConvertTo-GampList (Get-GampSetting 'apache' 'allow' 'local' -Config $cfg)
    foreach ($a in $allow) {
        if ($a -ne 'local' -and $a -notmatch '^[0-9a-fA-F:.]+(/\d{1,3})?$') {
            throw (New-GampError config_invalid "[apache] allow : '$a' n'est ni local ni une adresse IP ou un réseau (ex : 192.168.0.0/16).")
        }
    }
    $service = Get-GampSetting 'apache' 'service' 'gamp-apache' -Config $cfg
    if ($service -notmatch '^[A-Za-z0-9_.-]+$') { throw (New-GampError config_invalid "[apache] service : nom invalide '$service'.") }
    $port = Get-GampIntSetting 'apache' 'http_port' 80 -Config $cfg
    $httpsPort = Get-GampIntSetting 'apache' 'https_port' 443 -Config $cfg
    if ($httpsPort -eq $port) { throw (New-GampError config_invalid "[apache] http_port et https_port doivent être différents ($port).") }
    [pscustomobject]@{
        Branch    = Get-GampSetting 'apache' 'branch' 'latest' -Config $cfg
        HttpPort  = $port
        HttpsPort = $httpsPort
        Allow    = $allow
        Service  = $service
        Modules  = [string[]] (ConvertTo-GampList (Get-GampSetting @('apache', 'modules') 'enabled' '' -Config $cfg))
    }
}

# Modules à charger (base + utilisateur, sans doublon) ; erreur si un module n'existe pas dans cette version d'Apache.
function Get-GampApacheModuleList {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings)
    $list = [System.Collections.Generic.List[string]]::new()
    foreach ($m in @($script:GampApacheBaseModules) + @($Settings.Modules)) {
        $name = $m.ToLowerInvariant() -replace '^mod_', '' -replace '\.so$', '' -replace '_module$', ''
        if (-not $list.Contains($name)) { $list.Add($name) }
    }
    $missing = @($list | Where-Object { -not (Test-Path -LiteralPath (Join-Path $Paths.Modules "mod_$_.so")) })
    if ($missing.Count) {
        throw (New-GampError config_invalid "Module Apache introuvable dans $($Paths.Modules) : $($missing -join ', '). Vérifier [apache.modules] enabled." ([ordered]@{ missing = $missing }))
    }
    , $list.ToArray()
}

# Lignes Listen d'un port : boucle locale seulement si [apache] allow = local (ni réseau, ni alerte du pare-feu).
function Get-GampApacheListen {
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)][int] $Port, [string] $Protocol)
    $suffix = if ($Protocol) { " $Protocol" } else { '' }
    if (@($Settings.Allow | Where-Object { $_ -ne 'local' }).Count) { "Listen $Port$suffix" }
    else { "Listen 127.0.0.1:$Port$suffix", "Listen [::1]:$Port$suffix" }
}

# Contenu des fichiers générés : @{ 'httpd.conf' = texte }. GampConfDir : dossier inclus pour les .conf générés
# (dossier de préparation pendant le test, dossier définitif ensuite).
function New-GampApacheConfig {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings, [Parameter(Mandatory)][string[]] $Modules, [Parameter(Mandatory)][string] $GampConfDir)
    $q = { param($p) '"' + (ConvertTo-GampSlashPath $p) + '"' }
    # Journal par tube direct (||, sans shell) vers rotatelogs : 15 fichiers de 5 Mo au plus
    $pipe = { param($file) '"||\"' + (ConvertTo-GampSlashPath (Join-Path $Paths.Dir 'bin\rotatelogs.exe')) + '\" -n 15 \"' + (ConvertTo-GampSlashPath $file) + '\" 5M"' }
    $listen = Get-GampApacheListen $Settings $Settings.HttpPort
    $require = foreach ($a in $Settings.Allow) { if ($a -eq 'local') { '    Require local' } else { "    Require ip $a" } }
    $lines = @(
        '# Généré par gamp : ne pas modifier, ce fichier est réécrit par "gamp apache config".'
        '# Réglages : gamp.ini, sections [apache] et [apache.modules].'
        '# Directives personnelles : bin/apache/conf/user/*.conf ; hôtes virtuels : bin/apache/vhosts/*.conf'
        ''
        "Define GAMP_ROOT $(& $q (Get-GampPath).Root)"
        "ServerRoot $(& $q $Paths.Dir)"
        @($listen)
        "ServerName localhost:$($Settings.HttpPort)"
        'ServerAdmin admin@localhost'
        "PidFile $(& $q (Join-Path $Paths.Logs 'httpd.pid'))"
        'ThreadsPerChild 150'
        ''
        @($Modules | ForEach-Object { "LoadModule ${_}_module modules/mod_$_.so" })
        ''
        '<Directory />'
        '    AllowOverride None'
        '    Require all denied'
        '</Directory>'
        ''
        "DocumentRoot $(& $q $Paths.Www)"
        "<Directory $(& $q $Paths.Www)>"
        '    Options Indexes FollowSymLinks'
        '    AllowOverride All'
        @($require)
        '</Directory>'
        'DirectoryIndex index.html index.php'
        '<Files ".ht*">'
        '    Require all denied'
        '</Files>'
        ''
        'LogLevel warn'
        'LogFormat "%h %l %u %t \"%r\" %>s %b \"%{Referer}i\" \"%{User-Agent}i\"" combined'
        "ErrorLog $(& $pipe $Paths.ErrorLog)"
        "CustomLog $(& $pipe (Join-Path $Paths.Logs 'apache-access.log')) combined"
        ''
        'TypesConfig conf/mime.types'
        'RequestHeader unset Proxy early'
        ''
        "IncludeOptional $(& $q (Join-Path $GampConfDir '*.conf'))"
        "IncludeOptional $(& $q (Join-Path $Paths.UserConfDir '*.conf'))"
        "IncludeOptional $(& $q (Join-Path $Paths.VhostsDir '*.conf'))"
    )
    $files = [ordered]@{ 'httpd.conf' = (($lines | ForEach-Object { $_ }) -join "`r`n") + "`r`n" }
    foreach ($name in $script:GampApacheFragments.Keys) {
        $text = & $script:GampApacheFragments[$name] $Paths $Settings
        if ($text) { $files["gamp\$name.conf"] = (($text -split "`r?`n") -join "`r`n").TrimEnd() + "`r`n" }
    }
    $files
}

# Écrit les fichiers générés dans ConfDir ; les .conf de gamp/ qui ne sont plus générés sont supprimés (dossier de gamp).
function Write-GampApacheConfigFile {
    param([Parameter(Mandatory)][System.Collections.IDictionary] $Files, [Parameter(Mandatory)][string] $ConfDir)
    $gampDir = Join-Path $ConfDir 'gamp'
    if (-not (Test-Path -LiteralPath $gampDir)) { New-Item -ItemType Directory -Path $gampDir -Force | Out-Null }
    foreach ($k in $Files.Keys) { [IO.File]::WriteAllText((Join-Path $ConfDir $k), $Files[$k], [Text.UTF8Encoding]::new($false)) }
    foreach ($f in Get-ChildItem -LiteralPath $gampDir -Filter '*.conf' -File) {
        if (-not $Files.Contains("gamp\$($f.Name)")) { Remove-Item -LiteralPath $f.FullName -Force }
    }
}

function Test-GampApacheConfigFile {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)][string] $Conf)
    $r = Invoke-GampNative $Paths.Httpd @('-t', '-f', $Conf)
    if (Test-GampMissingDllExit $r.ExitCode) { throw (New-GampVcRedistRequired) }
    [pscustomobject]@{ Ok = $r.ExitCode -eq 0; Output = (($r.Stdout + $r.Stderr).Trim()) }
}

# Génère la configuration, la teste avec httpd -t dans un dossier de préparation, puis la met en place.
# En cas d'erreur, la configuration en place n'est pas modifiée.
function Update-GampApacheConfig {
    param([Parameter(Mandatory)] $Paths)
    $settings = Get-GampApacheSetting
    $modules = Get-GampApacheModuleList $Paths $settings
    foreach ($d in $Paths.ConfDir, $Paths.GampConfDir, $Paths.UserConfDir, $Paths.VhostsDir, $Paths.Logs, $Paths.Www) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
    foreach ($name in $script:GampApachePrepare.Keys) { & $script:GampApachePrepare[$name] $Paths $settings }
    $staging = Join-Path $Paths.ConfDir '.staging'
    if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
    New-Item -ItemType Directory -Path (Join-Path $staging 'gamp') -Force | Out-Null
    try {
        Write-GampApacheConfigFile (New-GampApacheConfig $Paths $settings $modules (Join-Path $staging 'gamp')) $staging
        $test = Test-GampApacheConfigFile $Paths (Join-Path $staging 'httpd.conf')
        if (-not $test.Ok) {
            throw (New-GampError config_invalid "Configuration Apache refusée par httpd -t, rien n'a été modifié : $($test.Output)" ([ordered]@{ output = $test.Output }))
        }
    } finally {
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-GampApacheConfigFile (New-GampApacheConfig $Paths $settings $modules $Paths.GampConfDir) $Paths.ConfDir
    [ordered]@{ conf = $Paths.Conf; modules = $modules; port = $settings.HttpPort; test = $test.Output }
}

# La configuration en place est-elle celle que gamp générerait aujourd'hui (gamp.ini, version de gamp) ?
# $null si Apache n'est pas installé ou jamais configuré. Rien n'est écrit (pas de Prepare : certificat, home.json).
function Test-GampApacheConfigCurrent {
    $i = Get-GampApacheInstalled
    if (-not $i -or -not (Test-Path -LiteralPath $i.Paths.Conf)) { return $null }
    $settings = Get-GampApacheSetting
    $files = New-GampApacheConfig $i.Paths $settings (Get-GampApacheModuleList $i.Paths $settings) $i.Paths.GampConfDir
    foreach ($k in $files.Keys) {
        $f = Join-Path $i.Paths.ConfDir $k
        if (-not (Test-Path -LiteralPath $f) -or [IO.File]::ReadAllText($f) -cne $files[$k]) { return $false }
    }
    $extra = @(Get-ChildItem -LiteralPath $i.Paths.GampConfDir -Filter '*.conf' -File -ErrorAction SilentlyContinue | Where-Object { -not $files.Contains("gamp\$($_.Name)") })
    -not $extra.Count
}

function New-GampVcRedistRequired {
    New-GampError vcredist_required 'Apache ne démarre pas : runtime Microsoft Visual C++ absent ou trop ancien. Installer avec : gamp vcredist install'
}

# Processus httpd lancés depuis ce dossier d'Apache
# Sans droits admin, le chemin d'un httpd lancé par le service (LocalSystem) est illisible : on le retrouve par le PID du service et ses enfants.
function Get-GampApacheProcess {
    param([Parameter(Mandatory)] $Paths, [string] $Service)
    $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'httpd.exe'" -ErrorAction SilentlyContinue)
    $ids = @($procs | Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($Paths.Dir + '\', [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object ProcessId)
    if ($Service -and (Get-GampApacheServiceInfo $Paths $Service).ours) {
        $root = (Get-CimInstance Win32_Service -Filter "Name = '$($Service -replace "'", "\'")'" -ErrorAction SilentlyContinue).ProcessId
        if ($root) { $ids += $root; $ids += @($procs | Where-Object ParentProcessId -eq $root | ForEach-Object ProcessId) }
    }
    @($ids | Sort-Object -Unique | ForEach-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
}

# Pare-feu : quand [apache] allow ouvre au réseau, règle entrante pour le httpd.exe de gamp (réseaux privés, ports
# d'Apache, adresses d'allow seulement), groupe « gamp ». Un service ne déclenche pas la question du pare-feu : sans
# règle, le réseau serait bloqué sans rien dire. Réglage voulu gardé dans la description pour savoir si elle est à jour.
function Get-GampApacheFirewallName { param([Parameter(Mandatory)] $Settings) $Settings.Service }

function Get-GampApacheFirewallWanted {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings)
    $remote = @($Settings.Allow | Where-Object { $_ -ne 'local' })
    if (-not $remote.Count) { return $null }
    [ordered]@{ program = $Paths.Httpd; ports = @("$($Settings.HttpPort)", "$($Settings.HttpsPort)"); remote = $remote }
}

# État : none (rien de voulu, aucune règle), current, missing, outdated, extra (règle sans objet).
function Get-GampApacheFirewallState {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings)
    $wanted = Get-GampApacheFirewallWanted $Paths $Settings
    $rule = Get-NetFirewallRule -Name (Get-GampApacheFirewallName $Settings) -ErrorAction SilentlyContinue
    if (-not $wanted) { return $(if ($rule) { 'extra' } else { 'none' }) }
    if (-not $rule) { return 'missing' }
    if ($rule.Description -ceq "gamp: $(ConvertTo-Json $wanted -Compress)") { 'current' } else { 'outdated' }
}

# Crée, met à jour ou retire la règle (admin) ; Remove : retirée dans tous les cas.
function Sync-GampApacheFirewall {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings, [switch] $Remove)
    $name = Get-GampApacheFirewallName $Settings
    $state = Get-GampApacheFirewallState $Paths $Settings
    if ($Remove -or $state -eq 'extra') {
        if ($state -in 'none', 'missing') { return 'none' }
        Remove-NetFirewallRule -Name $name -ErrorAction Stop
        return 'removed'
    }
    if ($state -in 'none', 'current') { return $state }
    if ($state -eq 'outdated') { Remove-NetFirewallRule -Name $name -ErrorAction Stop }
    $wanted = Get-GampApacheFirewallWanted $Paths $Settings
    New-NetFirewallRule -Name $name -DisplayName "gamp Apache ($((Get-GampPath).Root))" -Group 'gamp' -Description "gamp: $(ConvertTo-Json $wanted -Compress)" `
        -Direction Inbound -Action Allow -Profile Private -Protocol TCP -LocalPort $wanted.ports -RemoteAddress $wanted.remote -Program $wanted.program -ErrorAction Stop | Out-Null
    if ($state -eq 'outdated') { 'updated' } else { 'created' }
}

# Service Windows d'Apache : @{ name; state = absent|running|stopped|...; ours }
function Get-GampApacheServiceInfo {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)][string] $Name)
    $svc = Get-GampService $Name
    if (-not $svc) { return [ordered]@{ name = $Name; state = 'absent'; ours = $false } }
    $image = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$Name" -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
    [ordered]@{ name = $Name; state = $svc.Status.ToString().ToLowerInvariant(); ours = [bool] ($image -and $image.Contains($Paths.Httpd)) }
}

function Assert-GampApacheServiceOurs {
    param($Info)
    if ($Info.state -eq 'absent') { throw (New-GampError not_found "Service $($Info.name) absent : gamp apache service install (ou gamp apache run sans service)") }
    if (-not $Info.ours) { throw (New-GampError error "Le service $($Info.name) n'a pas été installé par gamp pour cet Apache : gamp n'y touche pas. Changer [apache] service ou le supprimer à la main.") }
}

# Les ports d'Apache (HTTP, et HTTPS s'il est actif) doivent être libres, ou déjà pris par cet Apache.
function Assert-GampApachePortFree {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings)
    $ports = [ordered]@{ http_port = $Settings.HttpPort }
    if (Test-GampHttpsActive) { $ports.https_port = $Settings.HttpsPort }
    $ours = @(Get-GampApacheProcess $Paths $Settings.Service | ForEach-Object Id)
    foreach ($k in $ports.Keys) {
        $owner = Get-GampPortOwner $ports[$k]
        if ($owner -and $owner.pid -notin $ours) {
            throw (New-GampError port_in_use "Le port $($ports[$k]) est déjà utilisé par $($owner.name) (PID $($owner.pid), $($owner.path)). Arrêter ce programme ou changer [apache] $k." $owner)
        }
    }
}

function Get-GampLogTail {
    param([string] $Path, [int] $Lines = 10)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    @(Get-Content -LiteralPath $Path -Tail $Lines)
}

function Start-GampApacheService {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings)
    $info = Get-GampApacheServiceInfo $Paths $Settings.Service
    Assert-GampApacheServiceOurs $info
    if ($info.state -eq 'running') { return 'already' }
    Assert-GampApachePortFree $Paths $Settings
    try { Start-Service -Name $Settings.Service -ErrorAction Stop -WarningAction SilentlyContinue }
    catch {
        throw (New-GampError error "Le service $($Settings.Service) n'a pas démarré : $($_.Exception.Message)" ([ordered]@{ errorLog = Get-GampLogTail $Paths.ErrorLog }))
    }
    'started'
}

function Stop-GampApacheService {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings)
    $info = Get-GampApacheServiceInfo $Paths $Settings.Service
    if ($info.state -eq 'absent') { return 'absent' }
    Assert-GampApacheServiceOurs $info
    if ($info.state -eq 'stopped') { return 'already' }
    Stop-Service -Name $Settings.Service -ErrorAction Stop -WarningAction SilentlyContinue
    'stopped'
}

# Installe ou met à jour Apache (+ mod_fcgid) dans bin/apache/apache-<branche> ; la configuration est régénérée et testée.
function Install-GampApache {
    param([string] $Version, [switch] $Force, [switch] $Interactive)
    $settings = Get-GampApacheSetting
    $spec = if ($Version) { $Version } else { $settings.Branch }
    $httpdRel = Resolve-GampRelease 'apache' $spec
    $fcgidRel = Resolve-GampRelease 'mod_fcgid'
    $paths = Get-GampApachePath $httpdRel.branch

    $marker = Read-GampComponentMarker $paths.Dir
    if ((Test-Path -LiteralPath $paths.Dir) -and -not $marker) {
        throw (New-GampError error "$($paths.Dir) existe mais n'a pas été installé par gamp : gamp n'y touche pas." ([ordered]@{ path = $paths.Dir }))
    }
    $previous = if ($marker) { [string] $marker['version'] } else { $null }
    if ($previous -eq $httpdRel.version -and [string] $marker['fcgid'] -eq $fcgidRel.version -and -not $Force) {
        return [ordered]@{ action = 'unchanged'; version = $previous; path = $paths.Dir }
    }

    $httpdZip = Save-GampDownload $httpdRel -Interactive:$Interactive
    $fcgidZip = Save-GampDownload $fcgidRel -Interactive:$Interactive

    # Préparation à côté : l'Apache en place continue de tourner pendant ce temps
    $new = Join-Path $paths.Base ".apache-$($paths.Branch).new"
    if (Test-Path -LiteralPath $new) { Remove-Item -LiteralPath $new -Recurse -Force }
    Expand-GampZip $httpdZip.path $new -SubFolder 'Apache24'
    $fcgidTmp = "$new.fcgid"
    try {
        Expand-GampZip $fcgidZip.path $fcgidTmp
        Copy-Item -LiteralPath (Join-Path $fcgidTmp 'mod_fcgid.so') -Destination (Join-Path $new 'modules')
    } finally { Remove-Item -LiteralPath $fcgidTmp -Recurse -Force -ErrorAction SilentlyContinue }
    $check = Invoke-GampNative (Join-Path $new 'bin\httpd.exe') @('-v')
    if (Test-GampMissingDllExit $check.ExitCode) { Remove-Item -LiteralPath $new -Recurse -Force; throw (New-GampVcRedistRequired) }
    Write-GampComponentMarker $new ([ordered]@{
            component   = 'apache'
            version     = $httpdRel.version
            branch      = $httpdRel.branch
            fcgid       = $fcgidRel.version
            files       = @($httpdRel.fileName, $fcgidRel.fileName)
            installedAt = (Get-Date).ToString('s')
        })

    # Arrêt de l'Apache en place (service ou processus) le temps de l'échange
    $service = Get-GampApacheServiceInfo $paths $settings.Service
    $wasRunning = $service.ours -and $service.state -eq 'running'
    if ($wasRunning) { Stop-Service -Name $settings.Service -ErrorAction Stop -WarningAction SilentlyContinue }
    if (@(Get-GampApacheProcess $paths $settings.Service).Count) {
        Remove-Item -LiteralPath $new -Recurse -Force
        throw (New-GampError error "Apache tourne hors service depuis $($paths.Dir) (gamp apache run ?) : l'arrêter avant la mise à jour.")
    }
    $switch = Switch-GampComponentDir $paths.Dir $new
    try {
        $config = Update-GampApacheConfig $paths
    } catch {
        Undo-GampComponentSwitch $switch
        if ($wasRunning) { Start-Service -Name $settings.Service -ErrorAction SilentlyContinue }
        throw
    }
    Complete-GampComponentSwitch $switch
    if ($wasRunning) { [void] (Start-GampApacheService $paths $settings) }

    [ordered]@{
        action   = if (-not $previous) { 'installed' } elseif ($previous -eq $httpdRel.version) { 'reinstalled' } else { 'upgraded' }
        version  = $httpdRel.version
        previous = $previous
        fcgid    = $fcgidRel.version
        path     = $paths.Dir
        conf     = $config.conf
        service  = (Get-GampApacheServiceInfo $paths $settings.Service).state
    }
}

# Après un changement d'un autre composant (PHP...) : régénère la configuration d'Apache s'il est installé,
# puis le redémarre s'il tourne en service. Renvoie absent | updated | restarted.
function Sync-GampApache {
    $i = Get-GampApacheInstalled
    if (-not $i) { return 'absent' }
    [void] (Update-GampApacheConfig $i.Paths)
    $settings = Get-GampApacheSetting
    $info = Get-GampApacheServiceInfo $i.Paths $settings.Service
    if ($info.ours -and $info.state -eq 'running') {
        Restart-Service -Name $settings.Service -ErrorAction Stop -WarningAction SilentlyContinue
        return 'restarted'
    }
    if (@(Get-GampApacheProcess $i.Paths $settings.Service).Count) {
        Add-GampWarning 'Apache tourne dans une console (gamp apache run) : le relancer pour appliquer le changement.'
    }
    'updated'
}

# Arrête le service Apache s'il tourne (le temps de remplacer des fichiers qu'il utilise) ; renvoie de quoi le relancer.
function Suspend-GampApache {
    $i = Get-GampApacheInstalled
    if (-not $i) { return $null }
    $settings = Get-GampApacheSetting
    $info = Get-GampApacheServiceInfo $i.Paths $settings.Service
    if (-not ($info.ours -and $info.state -eq 'running')) { return $null }
    Stop-Service -Name $settings.Service -ErrorAction Stop -WarningAction SilentlyContinue
    [pscustomobject]@{ Paths = $i.Paths; Settings = $settings }
}

function Resume-GampApache {
    param($Suspended)
    if ($Suspended) { [void] (Start-GampApacheService $Suspended.Paths $Suspended.Settings) }
}
