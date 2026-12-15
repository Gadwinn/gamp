# Migration 0001 : ancienne installation à base de .bat (Apache24 avec mod_php, dossiers php8.x, MariaDB dans
# bin/mariadb/mariadb-*, services Apache2.4 / MySQL, PATH système) vers gamp. Manuelle : gamp migrate.
#
# Ce qui est repris : branche PHP active, extensions et directives modifiées de son php.ini, ports et accès d'Apache,
# HTTPS, branche MariaDB qui porte les bases (adoptée sur place, mise au dernier correctif de sa branche), son port
# et ses réglages, compte de connexion.
# Ce qui est remplacé : Apache et PHP (builds NTS pour fcgid, installés à côté), services, ancien certificat
# localhost, PATH système (-> PATH utilisateur).
# Avant tout changement : copie des configurations, des services, du PATH et des données MariaDB dans le dossier des
# sauvegardes (migration-0001-<date>). Les anciens dossiers restent jusqu'à gamp migrate --cleanup.

$script:GampLegacyFiles = @(
    'bin\server-start.bat', 'bin\server-stop.bat', 'bin\server-restart.bat', 'bin\server-restart-quiet.lnk',
    'bin\Ninite VC Redist x64 2015 Installer.exe',
    'bin\apache\_Télécharger Apache.url', 'bin\apache\apache-ca-install.ps1', 'bin\apache\apache-install.bat',
    'bin\apache\apache-refresh-env.bat', 'bin\apache\apache-reload.bat', 'bin\apache\apache-restart.bat',
    'bin\apache\apache-restart-quiet.lnk', 'bin\apache\apache-start.bat', 'bin\apache\apache-stop.bat',
    'bin\php\_Télécharger PHP.url', 'bin\php\php-change-version.bat', 'bin\php\php-change-temporary-version.txt',
    'bin\php\php-download-version.bat', 'bin\php\php-gen-cmd.bat', 'bin\php\php-init-ini.bat', 'bin\php\php-init-ini.ps1',
    'bin\php\php-install-extension.bat', 'bin\php\refresh-current-env.bat', 'bin\php\refresh-current-env.txt',
    'bin\mariadb\_Télécharger MariaDB.url', 'bin\mariadb\mariadb-install.bat', 'bin\mariadb\mariadb-restart.bat',
    'bin\mariadb\mariadb-start.bat', 'bin\mariadb\mariadb-stop.bat'
)
# Directives de my.ini réglées par gamp (non reprises)
$script:GampLegacyMyIniSkip = @('datadir', 'basedir', 'port', 'bind-address', 'log-error', 'socket', 'plugin-dir', 'plugin_dir')

# ---------------------------------------------------------------------------------------------------------------
# Lecture de l'ancienne installation
# ---------------------------------------------------------------------------------------------------------------

# Lignes actives (clé = valeur) d'un fichier ini (php.ini, my.ini) : @{ Section; Key; Value } ; commentaires de fin retirés.
function Read-GampLegacyIni {
    param([Parameter(Mandatory)][string] $Path)
    $section = ''
    foreach ($line in [IO.File]::ReadAllLines($Path)) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith(';') -or $t.StartsWith('#')) { continue }
        if ($t -match '^\[(.+)\]$') { $section = $Matches[1].Trim().ToLowerInvariant(); continue }
        if ($t -notmatch '^([A-Za-z_][\w.\-]*)\s*=\s*(.*)$') { continue }
        $key = $Matches[1]
        $v = $Matches[2].Trim()
        if (-not $v.StartsWith('"')) { $v = ($v -replace '\s+;.*$', '').Trim() }
        [pscustomobject]@{ Section = $section; Key = $key; Value = (ConvertFrom-GampIniValue $v) }
    }
}

function Test-GampPathUnder {
    param([string] $Path, [Parameter(Mandatory)][string] $Dir)
    if (-not $Path) { return $false }
    $p = $Path.Trim('"', ' ').Replace('/', '\')
    $d = $Dir.TrimEnd('\') + '\'
    $p.StartsWith($d, [StringComparison]::OrdinalIgnoreCase) -or $p.Equals($Dir.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)
}

# Valeur d'ini qui désigne un fichier de l'ancienne installation : racine remplacée par {root} ; $null si elle vise
# un dossier qui disparaît (anciens Apache, PHP, MariaDB).
function ConvertTo-GampLegacyValue {
    param([string] $Value, [Parameter(Mandatory)][string] $Root)
    $slash = $Value.Replace('\', '/')
    $rootSlash = $Root.Replace('\', '/').TrimEnd('/')
    if ($slash.StartsWith($rootSlash + '/', [StringComparison]::OrdinalIgnoreCase)) {
        $rel = $slash.Substring($rootSlash.Length + 1)
        if ($rel -match '^(?i)bin/(apache/Apache24|php/php\d|mariadb/)') { return $null }
        return '{root}/' + $rel
    }
    $Value
}

function Get-GampLegacyApache {
    param([Parameter(Mandatory)][string] $Root)
    $dir = Join-Path $Root 'bin\apache\Apache24'
    $conf = Join-Path $dir 'conf\httpd.conf'
    if (-not (Test-Path -LiteralPath $conf)) { return $null }
    $files = @($conf) + @(Get-ChildItem -LiteralPath (Join-Path $dir 'conf\extra\conf.d') -Filter '*.conf' -ErrorAction Ignore | Sort-Object Name | ForEach-Object FullName)
    $httpPort = $null; $httpsPort = $null; $https = $false; $php = $null; $certFile = $null
    $allow = [Collections.Generic.List[string]]::new()
    foreach ($f in $files) {
        $lines = @([IO.File]::ReadAllLines($f) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
        $ssl = [bool] ($lines | Where-Object { $_ -match '^SSLEngine\s+on$' })
        if ($ssl) { $https = $true }
        foreach ($l in $lines) {
            if ($l -match '^Listen\s+(?:\S+:)?(\d+)') {
                if ($ssl) { if (-not $httpsPort) { $httpsPort = [int] $Matches[1] } } elseif (-not $httpPort) { $httpPort = [int] $Matches[1] }
            }
            elseif ($l -match '^Define\s+PHP_VERSION\s+"?(\d+\.\d+)"?') { $php = $Matches[1] }
            elseif ($l -match '^Require\s+local$') { if ('local' -notin $allow) { $allow.Add('local') } }
            elseif ($l -match '^Require\s+ip\s+(.+)$') { foreach ($ip in ($Matches[1] -split '\s+')) { if ($ip -notin $allow) { $allow.Add($ip) } } }
            elseif ($l -match '^SSLCertificateFile\s+"?([^"]+)"?') { $certFile = $Matches[1].Replace('${INSTALL_DIR}', $Root).Replace('${SRVROOT}', $dir).Replace('/', '\') }
        }
    }
    $thumb = $null
    if ($certFile -and (Test-Path -LiteralPath $certFile)) {
        try { $thumb = [Security.Cryptography.X509Certificates.X509Certificate2]::new($certFile).Thumbprint } catch { }
    }
    [pscustomobject]@{
        Dir = $dir; HttpPort = $httpPort; HttpsPort = $httpsPort; Https = $https; Php = $php
        Allow = @(if ($allow.Count) { $allow } else { 'local' }); CertThumbprint = $thumb
    }
}

function Get-GampLegacyPhp {
    param([Parameter(Mandatory)][string] $Root, [string] $Branch)
    $base = Join-Path $Root 'bin\php'
    $dirs = @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction Ignore | Where-Object { $_.Name -match '^php\d+\.\d+(\.\d+)?$' -and -not (Read-GampComponentMarker $_.FullName) })
    if (-not $dirs.Count) { return $null }
    $branchOf = { param($d) ($d.Name -replace '^php', '') -replace '^(\d+\.\d+).*$', '$1' }
    $dir = if ($Branch) { $dirs | Where-Object { (& $branchOf $_) -eq $Branch } | Select-Object -First 1 }
    if (-not $dir) { $dir = $dirs | Sort-Object { ConvertTo-GampVersionKey (& $branchOf $_) } | Select-Object -Last 1 }
    $ini = Join-Path $dir.FullName 'php.ini'
    $extensions = [Collections.Generic.List[string]]::new()
    $directives = [ordered]@{}
    if (Test-Path -LiteralPath $ini) {
        $template = @('php.ini-development', 'php.ini-production') | ForEach-Object { Join-Path $dir.FullName $_ } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        $ref = @{}
        if ($template) { foreach ($e in Read-GampLegacyIni $template) { $ref[$e.Key] = $e.Value } }
        foreach ($e in Read-GampLegacyIni $ini) {
            if ($e.Key -in 'extension', 'zend_extension') {
                $name = ([IO.Path]::GetFileNameWithoutExtension($e.Value.Replace('/', '\'))).ToLowerInvariant() -replace '^php_', ''
                if ($name -eq 'gd2') { $name = 'gd' }
                if ($name -and $name -notin $extensions) { $extensions.Add($name) }
                continue
            }
            if ($e.Key -eq 'extension_dir') { continue }
            if ($ref.ContainsKey($e.Key) -and $ref[$e.Key] -ceq $e.Value) { if ($directives.Contains($e.Key)) { $directives.Remove($e.Key) }; continue }
            $v = ConvertTo-GampLegacyValue $e.Value $Root
            if ($null -ne $v) { $directives[$e.Key] = $v }
        }
    }
    [pscustomobject]@{ Dir = $dir.FullName; Branch = (& $branchOf $dir); Ini = $ini; Extensions = $extensions.ToArray(); Directives = $directives }
}

# Services Windows qui lancent l'ancienne installation (Apache24, mariadb-*), pas ceux de gamp.
function Get-GampLegacyService {
    param([Parameter(Mandatory)][string] $Root)
    foreach ($s in @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)) {
        if (-not $s.PathName) { continue }
        $exe = if ($s.PathName -match '^"([^"]+)"') { $Matches[1] } else { ($s.PathName -split '\s+')[0] }
        $kind = if (Test-GampPathUnder $exe (Join-Path $Root 'bin\apache\Apache24')) { 'apache' }
                elseif ((Test-GampPathUnder $exe (Join-Path $Root 'bin\mariadb')) -and -not (Test-GampPathUnder $exe (Join-Path $Root 'bin\mariadb\current'))) { 'mariadb' }
        if (-not $kind) { continue }
        [pscustomobject]@{ Name = $s.Name; Kind = $kind; Exe = $exe; PathName = $s.PathName; StartName = $s.StartName; StartMode = $s.StartMode; State = $s.State; DisplayName = $s.DisplayName }
    }
}

# Comptes MariaDB : [client] de l'ancien my.ini, puis %APPDATA%\MariaDB\my.cnf. Renvoie @{ User; Password; Source }.
function Get-GampLegacyMariaDbCredential {
    param([string[]] $Files)
    foreach ($f in $Files) {
        if (-not $f -or -not (Test-Path -LiteralPath $f)) { continue }
        $client = @(Read-GampLegacyIni $f | Where-Object Section -in 'client', 'mysql', 'client-server')
        $pw = $client | Where-Object Key -eq 'password' | Select-Object -Last 1
        if ($pw) {
            $user = $client | Where-Object Key -eq 'user' | Select-Object -Last 1
            return [pscustomobject]@{ User = $(if ($user) { $user.Value } else { 'root' }); Password = $pw.Value; Source = $f }
        }
    }
    $null
}

function Get-GampLegacyMariaDb {
    param([Parameter(Mandatory)][string] $Root, $Services)
    $base = Join-Path $Root 'bin\mariadb'
    $dirs = @(Get-ChildItem -LiteralPath $base -Directory -Filter 'mariadb-*' -ErrorAction Ignore)
    # Reprise d'une migration interrompue : dossier déjà adopté
    $dir = $dirs | Where-Object { $m = Read-GampComponentMarker $_.FullName; $m -and ([string] $m['version']).StartsWith('adopted') } | Select-Object -First 1
    $adopted = [bool] $dir
    $service = @($Services | Where-Object Kind -eq 'mariadb') | Select-Object -First 1
    if (-not $dir -and $service) { $dir = Get-Item -LiteralPath (Split-Path (Split-Path $service.Exe)) }
    if (-not $dir) {
        # Dossier qui porte des bases (hors bases système) ; plusieurs : celui qui en a le plus
        $dir = $dirs | Where-Object { -not (Read-GampComponentMarker $_.FullName) -and (Test-Path -LiteralPath (Join-Path $_.FullName 'data\mysql')) } |
            Sort-Object { @(Get-ChildItem -LiteralPath (Join-Path $_.FullName 'data') -Directory | Where-Object Name -notin ($script:GampMariaDbSystemDb + 'test')).Count } |
            Select-Object -Last 1
    }
    if (-not $dir) { return $null }
    $server = @('mariadbd.exe', 'mysqld.exe') | ForEach-Object { Join-Path $dir.FullName "bin\$_" } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    $version = $null
    if ($server) {
        $r = Invoke-GampNative $server @('--version')
        if ("$($r.Stdout)" -match 'Ver\s+(\d+\.\d+\.\d+)') { $version = $Matches[1] }
    }
    $branch = if ($version) { $version -replace '^(\d+\.\d+).*$', '$1' } elseif ($dir.Name -match '^mariadb-(\d+\.\d+)') { $Matches[1] } else { $null }
    $ini = $null
    if ($service -and $service.PathName -match '--defaults-file=([^"]+)') { $ini = $Matches[1].Trim() }
    if (-not $ini) { $ini = @('data\my.ini', 'my.ini') | ForEach-Object { Join-Path $dir.FullName $_ } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1 }
    $port = 3306
    $directives = [ordered]@{}
    if ($ini -and (Test-Path -LiteralPath $ini) -and -not $adopted) {
        foreach ($e in Read-GampLegacyIni $ini | Where-Object Section -in 'mysqld', 'mariadb', 'server') {
            if ($e.Key -eq 'port') { $port = [int] $e.Value; continue }
            if ($e.Key -in $script:GampLegacyMyIniSkip) { continue }
            $v = ConvertTo-GampLegacyValue $e.Value $Root
            if ($null -ne $v) { $directives[$e.Key] = $v }
        }
    }
    $databases = @(Get-ChildItem -LiteralPath (Join-Path $dir.FullName 'data') -Directory -ErrorAction Ignore | Where-Object Name -notin $script:GampMariaDbSystemDb | ForEach-Object Name)
    [pscustomobject]@{
        Dir = $dir.FullName; Branch = $branch; Version = $version; Adopted = $adopted
        Target = if ($branch) { Join-Path $base "mariadb-$branch" } else { $null }
        Ini = $ini; Port = $port; Directives = $directives; Databases = $databases
        Credential = Get-GampLegacyMariaDbCredential @($ini, (Join-Path $env:APPDATA 'MariaDB\my.cnf'))
    }
}

# Tout ce que la migration reprend ou remplace ; Found = $false si la racine n'a rien d'une ancienne installation.
function Get-GampLegacyInstall {
    $root = (Get-GampPath).Root
    $services = @(Get-GampLegacyService $root)
    $apache = Get-GampLegacyApache $root
    $php = Get-GampLegacyPhp $root $(if ($apache) { $apache.Php })
    $mariadb = Get-GampLegacyMariaDb $root $services
    $files = @($script:GampLegacyFiles | Where-Object { Test-Path -LiteralPath (Join-Path $root $_) })
    $dirs = [Collections.Generic.List[string]]::new()
    if ($apache) { $dirs.Add($apache.Dir) }
    foreach ($d in Get-ChildItem -LiteralPath (Join-Path $root 'bin\php') -Directory -ErrorAction Ignore) {
        if ($d.Name -match '^php\d+\.\d+(\.\d+)?$' -and -not (Read-GampComponentMarker $d.FullName)) { $dirs.Add($d.FullName) }
    }
    foreach ($d in Get-ChildItem -LiteralPath (Join-Path $root 'bin\mariadb') -Directory -Filter 'mariadb-*' -ErrorAction Ignore) {
        if ($mariadb -and ($d.FullName -eq $mariadb.Dir -or $d.FullName -eq $mariadb.Target)) { continue }
        if (-not (Read-GampComponentMarker $d.FullName)) { $dirs.Add($d.FullName) }
    }
    $machinePath = @(Split-GampPathValue ([Environment]::GetEnvironmentVariable('Path', 'Machine')) | Where-Object { Test-GampPathUnder $_ $root })
    [pscustomobject]@{
        Root = $root; Found = [bool] ($apache -or $files.Count -or $services.Count -or ($mariadb -and $mariadb.Adopted))
        Apache = $apache; Php = $php; MariaDb = $mariadb; Services = $services
        Files = $files; Dirs = $dirs.ToArray(); MachinePath = $machinePath
    }
}

# ---------------------------------------------------------------------------------------------------------------
# Plan
# ---------------------------------------------------------------------------------------------------------------

# Réglages de gamp.ini déduits de l'ancienne installation : @{ Section(string[]); Key; Value }.
function Get-GampLegacySetting {
    param([Parameter(Mandatory)] $Legacy)
    $out = [Collections.Generic.List[object]]::new()
    $add = { param([string[]] $s, $k, $v) $out.Add([pscustomobject]@{ Section = $s; Key = $k; Value = [string] $v }) }
    $a = $Legacy.Apache
    if ($a) {
        if ($a.HttpPort -and $a.HttpPort -ne 80) { & $add @('apache') 'http_port' $a.HttpPort }
        if ($a.HttpsPort -and $a.HttpsPort -ne 443) { & $add @('apache') 'https_port' $a.HttpsPort }
        if (($a.Allow -join ',') -ne 'local') { & $add @('apache') 'allow' ($a.Allow -join ', ') }
    }
    $p = $Legacy.Php
    if ($p) {
        & $add @('php') 'default' $p.Branch
        if ($p.Extensions.Count) { & $add @('php', 'extensions') 'enabled' ($p.Extensions -join ', ') }
        foreach ($k in $p.Directives.Keys) { & $add @('php', 'ini') $k $p.Directives[$k] }
    }
    $m = $Legacy.MariaDb
    if ($m -and $m.Branch) {
        & $add @('mariadb') 'default' $m.Branch
        if ($m.Port -ne 3306) { & $add @('mariadb') 'port' $m.Port }
        foreach ($k in $m.Directives.Keys) { & $add @('mariadb', 'ini') $k $m.Directives[$k] }
    }
    $out.ToArray()
}

# Écrit les réglages dans gamp.ini sans remplacer une option déjà active ; renvoie celles écrites ("section key").
function Set-GampLegacySetting {
    param([object[]] $Settings)
    [void] (Initialize-GampUserIni)
    $file = (Get-GampPath).UserIni
    $lines = [Collections.Generic.List[string]]::new([string[]] (Read-GampTextLine $file))
    $written = [Collections.Generic.List[string]]::new()
    foreach ($s in $Settings) {
        $active = @(Read-GampIniLine $lines.ToArray() | Where-Object { $_.Type -eq 'option' -and $_.Key -ceq $s.Key -and (Test-GampIniSameSection $_.Section $s.Section) })
        if ($active.Count) { continue }
        [void] (Set-GampIniValue $lines $s.Section $s.Key $s.Value)
        $written.Add("[$(Format-GampIniSectionName $s.Section)] $($s.Key)")
    }
    if ($written.Count) { Write-GampTextLine $file $lines.ToArray() }
    $written.ToArray()
}

function Test-GampIniOptionActive {
    param([string[]] $Section, [string] $Key)
    $file = (Get-GampPath).UserIni
    if (-not (Test-Path -LiteralPath $file)) { return $false }
    [bool] @(Read-GampIniLine (Read-GampTextLine $file) | Where-Object { $_.Type -eq 'option' -and $_.Key -ceq $Key -and (Test-GampIniSameSection $_.Section $Section) }).Count
}

# Plan lisible (dry-run) : étapes dans l'ordre, et ce qui manque pour pouvoir lancer la migration.
function Get-GampLegacyPlan {
    param([Parameter(Mandatory)] $Legacy, [string] $Password)
    $steps = [Collections.Generic.List[string]]::new()
    $blockers = [Collections.Generic.List[string]]::new()
    $apacheSettings = Get-GampApacheSetting
    $mariaSettings = Get-GampMariaDbSetting
    $steps.Add("Copie de sécurité dans $(Join-Path (Get-GampBackupSetting).Dir 'migration-0001-<date>') : configurations d'Apache, php.ini, my.ini, services, PATH système$(if ($Legacy.MariaDb) { ', données de MariaDB' }).")
    $settings = @(Get-GampLegacySetting $Legacy)
    if ($settings.Count) { $steps.Add("gamp.ini : " + (($settings | ForEach-Object { "[$(Format-GampIniSectionName $_.Section)] $($_.Key) = $($_.Value)" }) -join ' ; ') + ' (une option déjà présente dans gamp.ini est gardée).') }
    if (-not (Get-GampApacheInstalled)) { $steps.Add('Installation d''Apache (dernière version) avec mod_fcgid.') }
    if ($Legacy.Php) {
        $steps.Add("Installation de PHP $($Legacy.Php.Branch) (build NTS pour fcgid), extensions : $($Legacy.Php.Extensions -join ', ').")
    }
    foreach ($s in $Legacy.Services) { $steps.Add("Service $($s.Name) ($($s.Kind), $($s.State)) arrêté puis supprimé.") }
    $m = $Legacy.MariaDb
    if ($m) {
        if (-not $m.Branch) { $blockers.Add("Branche de MariaDB introuvable dans $($m.Dir).") }
        else {
            if ($m.Dir -ne $m.Target) {
                if (Test-Path -LiteralPath $m.Target) { $blockers.Add("$($m.Target) existe déjà : impossible d'y renommer $($m.Dir).") }
                else { $steps.Add("$($m.Dir) renommé en $($m.Target).") }
            }
            $steps.Add("MariaDB $($m.Branch) ($(if ($m.Version) { $m.Version } else { 'version inconnue' })) repris par gamp avec ses données ($($m.Databases.Count) bases) puis mis au dernier correctif de la $($m.Branch) (mariadb-upgrade) ; compte gamp_ro créé.")
            $cred = if ($Password) { 'donné par --mariadb-password' } elseif (Test-GampIniOptionActive @('mariadb') 'password') { 'déjà dans gamp.ini' } elseif ($m.Credential) { "trouvé dans $($m.Credential.Source)" } else { $null }
            if ($cred) { $steps.Add("Mot de passe de MariaDB ($cred) écrit dans [mariadb] password.") }
            else { $blockers.Add('Mot de passe du compte root de MariaDB inconnu : le donner avec --mariadb-password (ou le saisir quand gamp migrate le demande en console).') }
        }
    }
    $steps.Add("Services de gamp : $($apacheSettings.Service)$(if ($m) { ", $($mariaSettings.Service)" }) (démarrage automatique, droits de démarrage pour les utilisateurs), puis démarrés.")
    # Adresses autorisées après migration : celles de gamp.ini si l'option y est déjà, sinon celles de l'ancien Apache
    $allow = if (-not $Legacy.Apache -or (Test-GampIniOptionActive @('apache') 'allow')) { $apacheSettings.Allow } else { $Legacy.Apache.Allow }
    $remote = @($allow | Where-Object { $_ -ne 'local' })
    if ($remote.Count) { $steps.Add("Pare-feu : règle entrante $($apacheSettings.Service) pour Apache (réseaux privés, ports $($apacheSettings.HttpPort) et $($apacheSettings.HttpsPort), adresses $($remote -join ', ')).") }
    if ($Legacy.Apache -and $Legacy.Apache.Https) { $steps.Add('HTTPS local : CA de gamp reconnue par Windows (gamp https install).') }
    if ($Legacy.Apache -and $Legacy.Apache.CertThumbprint -and @($Legacy.Services | Where-Object Kind -eq 'apache').Count) {
        $steps.Add("Ancien certificat localhost ($($Legacy.Apache.CertThumbprint)) retiré des autorités de confiance de Windows.")
    }
    if ($Legacy.MachinePath.Count) { $steps.Add("PATH système : retrait de $($Legacy.MachinePath -join ', ') ; gamp, php et mariadb ajoutés au PATH de l'utilisateur.") }
    else { $steps.Add('gamp, php et mariadb ajoutés au PATH de l''utilisateur.') }
    if ($Legacy.Files.Count) { $steps.Add("Anciens scripts supprimés ($($Legacy.Files.Count)) : $($Legacy.Files -join ', ').") }
    if ($Legacy.Dirs.Count) { $steps.Add("Gardés jusqu'à gamp migrate --cleanup : $($Legacy.Dirs -join ', ').") }
    foreach ($s in $Legacy.Services) {
        if ($s.Kind -eq 'mariadb' -and $s.Name -ne $mariaSettings.Service) {
            $steps.Add("Le service MariaDB s'appelle désormais $($mariaSettings.Service) (et non $($s.Name)) : un script de sauvegarde qui teste l'ancien nom doit passer à gamp backup --max-age 24h.")
        }
    }
    [pscustomobject]@{ Steps = $steps.ToArray(); Blockers = $blockers.ToArray(); Settings = $settings }
}

# ---------------------------------------------------------------------------------------------------------------
# Exécution
# ---------------------------------------------------------------------------------------------------------------

# Copie de sécurité (hors données MariaDB, copiées par l'étape administrateur une fois le service arrêté).
function Save-GampLegacyBackup {
    param([Parameter(Mandatory)] $Legacy, [Parameter(Mandatory)][string] $Dir)
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    if ($Legacy.Apache) { Copy-Item -LiteralPath (Join-Path $Legacy.Apache.Dir 'conf') -Destination (Join-Path $Dir 'apache-conf') -Recurse -Force }
    $phpDir = Join-Path $Dir 'php'
    foreach ($d in Get-ChildItem -LiteralPath (Join-Path $Legacy.Root 'bin\php') -Directory -ErrorAction Ignore | Where-Object Name -Match '^php\d') {
        $ini = Join-Path $d.FullName 'php.ini'
        if (Test-Path -LiteralPath $ini) { New-Item -ItemType Directory -Path $phpDir -Force | Out-Null; Copy-Item -LiteralPath $ini -Destination (Join-Path $phpDir "$($d.Name).ini") }
    }
    if ($Legacy.MariaDb -and $Legacy.MariaDb.Ini -and (Test-Path -LiteralPath $Legacy.MariaDb.Ini)) { Copy-Item -LiteralPath $Legacy.MariaDb.Ini -Destination (Join-Path $Dir 'my.ini') }
    if (Test-Path -LiteralPath (Get-GampPath).UserIni) { Copy-Item -LiteralPath (Get-GampPath).UserIni -Destination (Join-Path $Dir 'gamp.ini') }
    [IO.File]::WriteAllText((Join-Path $Dir 'path-machine.txt'), [string] [Environment]::GetEnvironmentVariable('Path', 'Machine'), [Text.UTF8Encoding]::new($false))
    if ($Legacy.Services.Count) {
        $json = ConvertTo-Json @($Legacy.Services | Select-Object Name, Kind, PathName, StartName, StartMode, State, DisplayName) -Depth 4
        [IO.File]::WriteAllText((Join-Path $Dir 'services.json'), $json, [Text.UTF8Encoding]::new($false))
        # Recréer les anciens services à la main si besoin (en administrateur)
        $cmd = @('@echo off', 'rem Recrée les services de l''ancienne installation (à lancer en administrateur).')
        foreach ($s in $Legacy.Services) {
            $start = if ($s.StartMode -eq 'Auto') { 'auto' } else { 'demand' }
            $cmd += "sc create `"$($s.Name)`" binPath= `"$($s.PathName.Replace('"', '\"'))`" start= $start DisplayName= `"$($s.DisplayName)`""
        }
        [IO.File]::WriteAllText((Join-Path $Dir 'restaurer-services.cmd'), ($cmd -join "`r`n") + "`r`n", [Text.ASCIIEncoding]::new())
    }
}

# Étapes administrateur (services, MariaDB, HTTPS, ancien certificat, PATH système), dans l'ordre.
function Invoke-GampLegacySystem {
    param([Parameter(Mandatory)][string] $BackupDir, $Context)
    $legacy = Get-GampLegacyInstall
    $done = [ordered]@{}
    # 1. Anciens services arrêtés (leurs fichiers sont libérés)
    foreach ($s in $legacy.Services) {
        if ($s.State -ne 'Stopped') { Stop-Service -Name $s.Name -Force -ErrorAction Stop -WarningAction SilentlyContinue }
    }
    # 2. MariaDB : copie des données, dossier renommé et adopté, puis mis au dernier correctif de sa branche
    $m = $legacy.MariaDb
    if ($m -and $m.Branch) {
        if (-not $m.Adopted) {
            $data = Join-Path $m.Dir 'data'
            if (Test-Path -LiteralPath $data) {
                $copy = Join-Path $BackupDir 'mariadb-data'
                $r = Invoke-GampNative 'robocopy.exe' @($data, $copy, '/E', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
                if ($r.ExitCode -ge 8) { throw (New-GampError error "Copie des données de MariaDB impossible (robocopy $($r.ExitCode)) : rien n'a été changé dans MariaDB." ([ordered]@{ from = $data; to = $copy })) }
            }
            if ($m.Dir -ne $m.Target) { Move-Item -LiteralPath $m.Dir -Destination $m.Target }
            Write-GampComponentMarker $m.Target ([ordered]@{ component = 'mariadb'; version = "adopted-$($m.Version)"; branch = $m.Branch; installedAt = (Get-Date).ToString('s') })
        }
        foreach ($s in @($legacy.Services | Where-Object Kind -eq 'mariadb')) { Remove-Service -Name $s.Name -ErrorAction Stop }
        $done.mariadb = Install-GampMariaDb -Version $m.Branch -Force
        $paths = Get-GampMariaDbPath $m.Branch
        $ro = $script:GampMariaDbRoUser
        Invoke-GampMariaDbServer $paths (Get-GampMariaDbSetting) {
            [void] (Invoke-GampMariaDbQuery $paths "CREATE USER IF NOT EXISTS '$ro'@'localhost'; GRANT SELECT, SHOW VIEW ON *.* TO '$ro'@'localhost';")
        }
        $done.mariadbService = Invoke-GampCommandHandler 'mariadb service install' -Context $Context
    }
    # 3. Apache : ancien service supprimé, service de gamp
    foreach ($s in @($legacy.Services | Where-Object Kind -eq 'apache')) { Remove-Service -Name $s.Name -ErrorAction Stop }
    $done.apacheService = Invoke-GampCommandHandler 'apache service install' -Context $Context
    # 4. HTTPS : CA de gamp ; ancien certificat retiré seulement si cette racine était l'installation en service
    if ($legacy.Apache -and $legacy.Apache.Https) { $done.https = Invoke-GampCommandHandler 'https install' -Context $Context }
    if ($legacy.Apache -and $legacy.Apache.CertThumbprint -and @($legacy.Services | Where-Object Kind -eq 'apache').Count) {
        $store = [Security.Cryptography.X509Certificates.X509Store]::new('Root', 'LocalMachine')
        $store.Open('ReadWrite')
        try { foreach ($c in @($store.Certificates | Where-Object Thumbprint -eq $legacy.Apache.CertThumbprint)) { $store.Remove($c); $done.oldCertificate = 'removed' } }
        finally { $store.Close() }
    }
    # 5. PATH système
    if ($legacy.MachinePath.Count) {
        $before = [Environment]::GetEnvironmentVariable('Path', 'Machine')
        $after = (@(Split-GampPathValue $before | Where-Object { -not (Test-GampPathUnder $_ $legacy.Root) }) -join ';')
        [Environment]::SetEnvironmentVariable('Path', $after, 'Machine')
        $done.machinePath = $legacy.MachinePath
    }
    # 6. Démarrage
    $done.start = Invoke-GampServiceAction 'start' $Context
    $done
}

function Remove-GampLegacyFile {
    param([Parameter(Mandatory)] $Legacy)
    foreach ($f in $Legacy.Files) {
        $path = Join-Path $Legacy.Root $f
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force; $f }
    }
}

# Anciens dossiers gardés par la migration : supprimés, sauf ceux qui contiennent des données (data/).
function Invoke-GampLegacyCleanup {
    param([switch] $DryRun)
    $entry = (Get-GampState)['migrations']['0001']
    if (-not $entry -or $entry['result'] -ne 'applied') { throw (New-GampError usage 'La migration 0001 n''a pas été faite : gamp migrate d''abord.') }
    $removed = [Collections.Generic.List[string]]::new()
    $kept = [Collections.Generic.List[object]]::new()
    foreach ($d in @($entry['legacyDirs'])) {
        if (-not $d -or -not (Test-Path -LiteralPath $d)) { continue }
        if (Test-Path -LiteralPath (Join-Path $d 'data')) { $kept.Add([ordered]@{ path = $d; reason = 'contient un dossier data (bases ?) : à supprimer à la main si inutile' }); continue }
        $busy = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and (Test-GampPathUnder $_.Path $d) })
        if ($busy.Count) { $kept.Add([ordered]@{ path = $d; reason = "utilisé par $(@($busy.Name | Select-Object -Unique) -join ', ')" }); continue }
        if (-not $DryRun) { Remove-Item -LiteralPath $d -Recurse -Force }
        $removed.Add($d)
    }
    [ordered]@{ dryRun = [bool] $DryRun; removed = $removed.ToArray(); kept = $kept.ToArray() }
}

# Test rapide (lancé à chaque commande tant que la migration est en attente) : anciens fichiers ou migration interrompue.
function Test-GampLegacyInstall {
    $root = (Get-GampPath).Root
    if (Test-Path -LiteralPath (Join-Path $root 'bin\apache\Apache24\conf\httpd.conf')) { return $true }
    if (@($script:GampLegacyFiles | Where-Object { Test-Path -LiteralPath (Join-Path $root $_) }).Count) { return $true }
    [bool] @(Get-ChildItem -LiteralPath (Join-Path $root 'bin\mariadb') -Directory -Filter 'mariadb-*' -ErrorAction Ignore | Where-Object {
            $mk = Read-GampComponentMarker $_.FullName; $mk -and ([string] $mk['version']).StartsWith('adopted') }).Count
}

Register-GampMigration -Id '0001' -Manual -Summary 'ancienne installation à base de .bat' -Test { Test-GampLegacyInstall }

Register-GampCommand -Name 'migrate' `
    -Summary 'Reprend une ancienne installation (.bat) : réglages, MariaDB et ses bases, services, HTTPS, PATH' `
    -Description 'Commencer par --dry-run : liste tout ce qui va changer, sans rien toucher. Copie de sécurité d''abord (configurations, services, PATH, données MariaDB) dans le dossier des sauvegardes ; une fenêtre UAC pour les services, HTTPS et le PATH système. Les anciens dossiers (Apache24, php8.x...) restent jusqu''à gamp migrate --cleanup.' `
    -Parameters @(
        @{ Name = 'dry-run'; Type = 'switch'; Description = 'Affiche ce qui serait fait, sans rien changer' }
        @{ Name = 'mariadb-password'; Description = 'Mot de passe du compte root de MariaDB, s''il n''est pas trouvé' }
        @{ Name = 'cleanup'; Type = 'switch'; Description = 'Après la migration : supprime les anciens dossiers (sauf ceux qui contiennent des données)' }
    ) `
    -Examples @('gamp migrate --dry-run', 'gamp migrate', 'gamp migrate --cleanup --dry-run') `
    -Handler {
        param($p, $ctx)
        if ($p['cleanup']) { return [ordered]@{ cleanup = Invoke-GampLegacyCleanup -DryRun:([bool] $p['dry-run']) } }
        $entry = (Get-GampState)['migrations']['0001']
        if ($entry -and $entry['result'] -eq 'applied') { return [ordered]@{ status = 'done'; at = $entry['at'] } }
        $legacy = Get-GampLegacyInstall
        if (-not $legacy.Found) {
            Set-GampMigrationDone '0001' 'not-needed'
            return [ordered]@{ status = 'not-needed' }
        }
        $password = $p['mariadb-password']
        $plan = Get-GampLegacyPlan $legacy $password
        if ($p['dry-run']) { return [ordered]@{ status = 'planned'; steps = $plan.Steps; blockers = $plan.Blockers } }

        $interactive = Test-GampInteractive $ctx.Globals
        $say = { param($m) if (-not $ctx.Globals.Json) { Write-GampStderr $m } }
        $m = $legacy.MariaDb
        $needPassword = $m -and -not $password -and -not (Test-GampIniOptionActive @('mariadb') 'password') -and -not $m.Credential
        if ($needPassword -and $interactive) { $password = Read-Host 'Mot de passe du compte root de MariaDB' -MaskInput }
        $blockers = @((Get-GampLegacyPlan $legacy $password).Blockers)
        if ($blockers.Count) { throw (New-GampError usage "Migration impossible : $($blockers -join ' ')" ([ordered]@{ blockers = $blockers })) }

        $backup = Join-Path (Get-GampBackupSetting).Dir "migration-0001-$(Get-Date -Format 'yyyy-MM-dd-HHmmss')"
        & $say "Copie de sécurité : $backup"
        Save-GampLegacyBackup $legacy $backup
        # [php.extensions] enabled écrit après l'installation de PHP : sans les extensions PECL, qui s'y ajoutent en s'installant
        $settings = @(Get-GampLegacySetting $legacy | Where-Object { -not ($_.Key -eq 'enabled' -and ($_.Section -join '.') -eq 'php.extensions') })
        if ($m -and -not (Test-GampIniOptionActive @('mariadb') 'password')) {
            $cred = if ($password) { [pscustomobject]@{ User = 'root'; Password = $password } } else { $m.Credential }
            $settings += [pscustomobject]@{ Section = @('mariadb'); Key = 'password'; Value = $cred.Password }
            if ($cred.User -ne 'root') { $settings += [pscustomobject]@{ Section = @('mariadb'); Key = 'user'; Value = $cred.User } }
        }
        $done = [ordered]@{ backup = $backup; settings = @(Set-GampLegacySetting $settings) }

        if (-not (Get-GampVcRedistInfo).installed) {
            & $say 'Runtime Visual C++ absent : installation (fenêtre UAC)...'
            $done.vcredist = (Invoke-GampAdminStep @('vcredist') $ctx).vcredist
        }
        & $say 'Apache...'
        $done.apache = if (Get-GampApacheInstalled) { 'present' } else { (Install-GampApache -Interactive:$interactive).action }
        if ($legacy.Php) {
            & $say "PHP $($legacy.Php.Branch)..."
            $branch = $legacy.Php.Branch
            $done.php = if (Get-GampPhpInstalled | Where-Object { $_.Paths.Branch -eq $branch }) { 'present' } else { (Install-GampPhp -Version $branch -Interactive:$interactive).action }
            $installed = Get-GampPhpRequired $branch
            $builtin = @(Get-GampPhpBuiltin $installed.Paths.Php)
            $pecl = @($legacy.Php.Extensions | Where-Object { $_ -notin $builtin -and $_ -ne 'opcache' -and -not (Test-Path -LiteralPath (Join-Path $installed.Paths.Ext "php_$_.dll")) })
            $bundled = @($legacy.Php.Extensions | Where-Object { $_ -notin $pecl })
            if ($bundled.Count) { $done.settings += @(Set-GampLegacySetting @([pscustomobject]@{ Section = @('php', 'extensions'); Key = 'enabled'; Value = $bundled -join ', ' })) }
            $done.phpExtensions = [ordered]@{}
            foreach ($e in $pecl) {
                & $say "Extension $e..."
                try { $done.phpExtensions[$e] = (Install-GampPhpExtension -Name $e -Branch $branch -Interactive:$interactive).version }
                catch { Add-GampWarning "Extension $e non installée : $($_.Exception.Message)" }
            }
            [void] (Update-GampPhpConfig)
        }
        if ($m -and $m.Branch) {
            & $say "Téléchargement de MariaDB $($m.Branch)..."
            [void] (Save-GampDownload (Resolve-GampRelease 'mariadb' $m.Branch) -Interactive:$interactive)
        }

        & $say 'Services, MariaDB, HTTPS et PATH système : fenêtre UAC (quelques minutes, données de MariaDB copiées)...'
        if (Test-GampAdmin) { $done.system = Invoke-GampLegacySystem $backup $ctx }
        elseif ($ctx.Globals.NoElevate) { throw (New-GampError admin_required 'Étapes administrateur de la migration : relancer sans --no-elevate.') }
        else {
            $r = Invoke-GampElevated @('migrate', 'system', $backup, '--json')
            $env = $r.Envelope
            foreach ($w in @($env['warnings'])) { if ($w) { Add-GampWarning $w } }
            if (-not $env['ok']) {
                $e = $env['error']
                throw (New-GampError ([string] $e['code']) "$([string] $e['message']) (copie de sécurité : $backup, anciens services : restaurer-services.cmd)" $e['details'])
            }
            $done.system = $env['data']
        }
        $done.path = (Invoke-GampCommandHandler 'path install' -Context $ctx).changed
        $done.removedFiles = @(Remove-GampLegacyFile $legacy)
        # Dossiers repérés avant la migration (après, un autre MariaDB avec data/ passerait pour l'ancien)
        $legacyDirs = @($legacy.Dirs | Where-Object { Test-Path -LiteralPath $_ })
        Set-GampMigrationDone '0001' 'applied' ([ordered]@{ backup = $backup; legacyDirs = $legacyDirs })
        $done.keptDirs = $legacyDirs
        Add-GampWarning 'Ouvrir un nouveau terminal (PATH). Vérifier les sites, puis supprimer les anciens dossiers : gamp migrate --cleanup.'
        foreach ($s in @($legacy.Services | Where-Object { $_.Kind -eq 'mariadb' -and $_.Name -ne (Get-GampMariaDbSetting).Service })) {
            Add-GampWarning "Service MariaDB renommé ($($s.Name) -> $((Get-GampMariaDbSetting).Service)) : un script de sauvegarde qui testait $($s.Name) doit appeler gamp backup --max-age 24h."
        }
        [ordered]@{ status = 'applied'; done = $done }
    } `
    -Format {
        param($d)
        if ($d.Contains('cleanup')) {
            $c = $d.cleanup
            $verb = if ($c.dryRun) { 'Serait supprimé' } else { 'Supprimé' }
            if (-not $c.removed.Count -and -not $c.kept.Count) { return 'Aucun ancien dossier à supprimer.' }
            foreach ($r in $c.removed) { "${verb} : $r" }
            foreach ($k in $c.kept) { "Gardé : $($k.path) ($($k.reason))" }
            return
        }
        switch ($d.status) {
            'done' { "Migration déjà faite ($($d.at))." }
            'not-needed' { 'Aucune ancienne installation dans ce dossier : rien à migrer.' }
            'planned' {
                'Migration de l''ancienne installation (gamp migrate pour l''appliquer) :'
                $i = 0
                foreach ($s in $d.steps) { $i++; "  $i. $s" }
                if ($d.blockers.Count) { ''; 'À régler avant :'; $d.blockers | ForEach-Object { "  - $_" } }
            }
            'applied' {
                'Migration faite.'
                ''
                Format-GampText $d.done
            }
        }
    }

Register-GampCommand -Name 'migrate system' -RequiresAdmin `
    -Summary 'Étapes administrateur de gamp migrate : services, MariaDB, HTTPS, PATH système' `
    -Description 'Appelée par gamp migrate (une seule fenêtre UAC), après la copie de sécurité.' `
    -Parameters @(
        @{ Name = 'backup'; Positional = $true; Required = $true; Description = 'Dossier de la copie de sécurité (données de MariaDB copiées dedans)' }
    ) `
    -Handler {
        param($p, $ctx)
        Invoke-GampLegacySystem $p.backup $ctx
    }
