# Sites : chaque dossier de www/ est servi en http(s)://<dossier>.localhost sans configuration (mod_vhost_alias) ;
# une section [sites.<dossier>] de gamp.ini lui donne un hôte dédié (sous-dossier servi, branche PHP).
#
# Fragment conf/gamp/sites.conf, dans cet ordre (Apache prend le premier hôte dont le nom correspond) :
#   localhost                   www/ (http://localhost/<dossier>/), hôte par défaut des noms inconnus
#   <dossier>.localhost         hôtes dédiés des sections [sites.<dossier>]
#   *.localhost                 catch-all : www/<nom sans .localhost>

function Get-GampSiteUrl {
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)][string] $HostName, [switch] $Https)
    if ($Https) { "https://$HostName$(if ($Settings.HttpsPort -ne 443) { ":$($Settings.HttpsPort)" })/" }
    else { "http://$HostName$(if ($Settings.HttpPort -ne 80) { ":$($Settings.HttpPort)" })/" }
}

# Sections [sites.<dossier>] : @{ name; php; root }
function Get-GampSiteSetting {
    param($Config)
    if (-not $Config) { $Config = Get-GampConfig }
    $node = Get-GampConfigNode $Config @('sites')
    if ($node -isnot [System.Collections.IDictionary]) { return @() }
    @(foreach ($k in $node.Keys) {
            if ($node[$k] -isnot [System.Collections.IDictionary]) { continue }
            $s = $node[$k]
            [pscustomobject]@{
                Name = $k
                Php  = if ($s.Contains('php') -and "$($s['php'])" -ne '') { [string] $s['php'] } else { $null }
                Root = if ($s.Contains('root') -and "$($s['root'])" -ne '') { ([string] $s['root']).Trim('/\') } else { $null }
            }
        })
}

# Sites de www/ (dossiers, sauf ceux commençant par un point) et sections de gamp.ini, avec leur hôte dédié éventuel.
# Un réglage invalide (dossier, sous-dossier ou branche PHP absents) donne un avertissement : le site reste
# servi par le catch-all avec la branche par défaut.
# Dossiers de www/ (propositions du menu).
function Get-GampSiteName {
    $www = (Get-GampApachePath).Www
    if (-not (Test-Path -LiteralPath $www)) { return @() }
    @(Get-ChildItem -LiteralPath $www -Directory | Where-Object { -not $_.Name.StartsWith('.') } | Sort-Object Name | ForEach-Object Name)
}

function Get-GampSite {
    param([Parameter(Mandatory)][string] $Www, $Config, [switch] $Quiet)
    $settings = @(Get-GampSiteSetting $Config)
    $installed = @(Get-GampPhpInstalled | ForEach-Object { $_.Paths.Branch })
    $dirs = @(if (Test-Path -LiteralPath $Www) { Get-ChildItem -LiteralPath $Www -Directory | Where-Object { -not $_.Name.StartsWith('.') } })
    $warn = { param($m) if (-not $Quiet) { Add-GampWarning $m } }
    $sites = foreach ($d in $dirs | Sort-Object Name) {
        $hostName = $d.Name.ToLowerInvariant()
        $valid = Test-GampHttpsHostName $hostName
        $s = $settings | Where-Object { $_.Name -eq $d.Name } | Select-Object -First 1
        $docRoot = $null; $php = $null; $root = $null
        if ($s) {
            $root = $s.Root
            if ($root) {
                if ($root -match '(^|[\\/])\.\.([\\/]|$)' -or [IO.Path]::IsPathRooted($root)) {
                    & $warn "[sites.$($d.Name)] root = $root : sous-dossier invalide, ignoré."
                    $root = $null
                } elseif (-not (Test-Path -LiteralPath (Join-Path $d.FullName $root) -PathType Container)) {
                    & $warn "[sites.$($d.Name)] root = $root : $(Join-Path $d.FullName $root) n'existe pas, ignoré."
                    $root = $null
                }
            }
            if ($s.Php) {
                if ($s.Php -in $installed) { $php = $s.Php }
                else { & $warn "[sites.$($d.Name)] php = $($s.Php) : PHP $($s.Php) n'est pas installé (gamp php install $($s.Php)), branche par défaut utilisée." }
            }
            if ($root -or $php) {
                if (-not $valid) { & $warn "[sites.$($d.Name)] : '$($d.Name)' ne peut pas servir de nom d'hôte (lettres, chiffres, - _ . seulement), réglages ignorés." }
                else { $docRoot = if ($root) { Join-Path $d.FullName $root } else { $d.FullName } }
            }
        }
        [pscustomobject]@{
            Name       = $d.Name
            Host       = if ($valid) { "$hostName.localhost" } else { $null }
            Dir        = $d.FullName
            Root       = $root
            Php        = $php
            Dedicated  = [bool] $docRoot
            DocRoot    = if ($docRoot) { $docRoot } else { $d.FullName }
            Configured = [bool] $s
        }
    }
    foreach ($s in $settings) {
        if (-not ($dirs | Where-Object Name -eq $s.Name)) { & $warn "[sites.$($s.Name)] : dossier $(Join-Path $Www $s.Name) absent, réglages ignorés." }
    }
    @($sites)
}

function New-GampSitesApacheFragment {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings, [object[]] $Sites = @(), [switch] $Https, [switch] $HomePage)
    $q = { param($p) '"' + (ConvertTo-GampSlashPath $p) + '"' }
    $dedicated = @($Sites | Where-Object { $null -ne $_ -and $_.Dedicated })
    # Page d'accueil de gamp sur http://localhost/ tant que www/ n'a pas sa propre page d'index
    $homeIf = if ($HomePage) {
        $index = foreach ($f in 'index.html', 'index.php') { "!-f '$(ConvertTo-GampSlashPath (Join-Path $Paths.Www $f))'" }
        "    <If `"%{REQUEST_URI} == '/' && $($index -join ' && ')`">"
        "        DirectoryIndex $($script:GampHomeUrl)index.php"
        '    </If>'
    }
    $vhosts = {
        param([int] $Port, [string[]] $Extra)
        "<VirtualHost *:$Port>"
        '    ServerName localhost'
        $homeIf
        $Extra
        '</VirtualHost>'
        foreach ($s in $dedicated) {
            "<VirtualHost *:$Port>"
            "    ServerName $($s.Host)"
            "    DocumentRoot $(& $q $s.DocRoot)"
            if ($s.Php) { "    FcgidWrapper `"\`"$(ConvertTo-GampSlashPath (Get-GampPhpPath $s.Php).Cgi)\`"`" .php" }
            $Extra
            '</VirtualHost>'
        }
        "<VirtualHost *:$Port>"
        '    ServerName any.localhost'
        '    ServerAlias *.localhost'
        "    VirtualDocumentRoot $(& $q (Join-Path $Paths.Www '%-2+'))"
        $Extra
        '</VirtualHost>'
    }
    $lines = @(
        '# Généré par gamp : sites de www/ (http://<dossier>.localhost) et hôtes dédiés de [sites.<dossier>].'
        ''
        & $vhosts $Settings.HttpPort @()
        if ($Https) {
            ''
            '# HTTPS : certificat signé par la CA locale de gamp (gamp https status)'
            Get-GampApacheListen $Settings $Settings.HttpsPort 'https'
            "SSLSessionCache $(& $q ('shmcb:' + (Join-Path $Paths.Logs 'ssl_scache(512000)')))"
            'SSLProtocol -all +TLSv1.2 +TLSv1.3'
            "SSLCertificateFile $(& $q (Join-Path $Paths.SslDir 'localhost.crt'))"
            "SSLCertificateKeyFile $(& $q (Join-Path $Paths.SslDir 'localhost.key'))"
            & $vhosts $Settings.HttpsPort @('    SSLEngine on')
        }
    )
    ($lines | ForEach-Object { $_ }) -join "`r`n"
}

# Prepare (une fois par génération) : avertissements sur les réglages des sites, certificat refait si besoin.
Register-GampApacheFragment -Name 'sites' -Prepare {
    param($Paths, $Settings)
    $names = @(Get-GampSite $Paths.Www | Where-Object Host | ForEach-Object Host)
    [void] (Update-GampHttpsCertificate $Paths $names)
} -Generate {
    param($Paths, $Settings)
    $https = (Test-GampHttpsActive) -and (Test-Path -LiteralPath (Join-Path $Paths.SslDir 'localhost.crt'))
    New-GampSitesApacheFragment $Paths $Settings (Get-GampSite $Paths.Www -Quiet) -Https:$https -HomePage:(Test-GampHomeEnabled $Paths)
}

# ---------------------------------------------------------------------------------------------------------------
# Page d'accueil (http://localhost/) : bin/gamp/www/index.php, mise à jour avec gamp. www/index.php ou
# www/index.html la remplacent. Ses données (versions, ports, sites) sont écrites à chaque génération d'Apache.
# ---------------------------------------------------------------------------------------------------------------

$script:GampHomeUrl = '/.gamp/'

function Get-GampHomePath {
    param([Parameter(Mandatory)] $Paths)
    [pscustomobject]@{
        Dir  = Join-Path (Get-GampPath).Home 'www'
        Data = Join-Path $Paths.GampConfDir 'home.json'
    }
}

# Page servie seulement si PHP est installé (sinon index.php serait envoyé tel quel)
function Test-GampHomeEnabled {
    param([Parameter(Mandatory)] $Paths)
    [bool] @(Get-GampPhpInstalled).Count -and (Test-Path -LiteralPath (Join-Path (Get-GampHomePath $Paths).Dir 'index.php'))
}

# Données de la page : une partie illisible (gamp.ini invalide...) est laissée vide, sans bloquer Apache.
function Get-GampHomeData {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings)
    $try = { param([scriptblock] $Block) try { & $Block } catch { $null } }
    $https = (Test-GampHttpsActive) -and (Test-Path -LiteralPath (Join-Path $Paths.SslDir 'localhost.crt'))
    $apache = Get-GampApacheInstalled
    $php = @(Get-GampPhpInstalled)
    $phpDefault = & $try { (Get-GampPhpDefault).Paths.Branch }
    $mariadb = & $try {
        $s = Get-GampMariaDbSetting
        $a = Get-GampMariaDbActive $s
        if ($a) { [ordered]@{ branch = $a.Paths.Branch; version = [string] $a.Marker.version; port = $s.Port } }
    }
    $mailpit = & $try {
        $i = Get-GampMailpitInstalled
        if ($i) { [ordered]@{ version = [string] $i.Marker.version; httpPort = (Get-GampMailpitSetting).HttpPort; smtpPort = (Get-GampMailpitSetting).SmtpPort } }
    }
    [ordered]@{
        gamp    = Get-GampVersionText
        www     = $Paths.Www
        apache  = [ordered]@{ version = if ($apache) { [string] $apache.Marker.version } else { $null }; httpPort = $Settings.HttpPort; httpsPort = if ($https) { $Settings.HttpsPort } else { $null } }
        php     = [ordered]@{ default = $phpDefault; branches = @($php | ForEach-Object { [ordered]@{ branch = $_.Paths.Branch; version = [string] $_.Marker.version } }) }
        mariadb = $mariadb
        mailpit = $mailpit
        sites   = @(Get-GampSite $Paths.Www -Quiet | Where-Object Host | ForEach-Object { [ordered]@{ name = $_.Name; host = $_.Host; php = $_.Php; root = $_.Root } })
    }
}

function New-GampHomeApacheFragment {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings)
    $q = { param($p) '"' + (ConvertTo-GampSlashPath $p) + '"' }
    $h = Get-GampHomePath $Paths
    $require = foreach ($a in $Settings.Allow) { if ($a -eq 'local') { '    Require local' } else { "    Require ip $a" } }
    @(
        "# Généré par gamp : page d'accueil de http://localhost/ (remplacée par www/index.php ou www/index.html)."
        "Alias $($script:GampHomeUrl) $(& $q ($h.Dir + '\'))"
        "<Directory $(& $q $h.Dir)>"
        '    Options ExecCGI'
        '    AllowOverride None'
        @($require)
        "    SetEnv GAMP_HOME_DATA $(& $q $h.Data)"
        '</Directory>'
    ) -join "`r`n"
}

Register-GampApacheFragment -Name 'home' -Prepare {
    param($Paths, $Settings)
    $h = Get-GampHomePath $Paths
    [IO.File]::WriteAllText($h.Data, (ConvertTo-Json (Get-GampHomeData $Paths $Settings) -Depth 6), [Text.UTF8Encoding]::new($false))
} -Generate {
    param($Paths, $Settings)
    if (Test-GampHomeEnabled $Paths) { New-GampHomeApacheFragment $Paths $Settings }
}

# Change un réglage d'un site (php, root) dans gamp.ini puis régénère Apache. Valeur vide : retire le réglage.
function Set-GampSiteValue {
    param([Parameter(Mandatory)][string] $Name, [Parameter(Mandatory)][string] $Key, [AllowEmptyString()][string] $Value)
    if ($Key -notin 'php', 'root') { throw (New-GampError invalid_argument "Réglage de site inconnu : '$Key' (php ou root).") }
    $www = (Get-GampApachePath).Www
    $dir = Get-ChildItem -LiteralPath $www -Directory -ErrorAction SilentlyContinue | Where-Object Name -eq $Name | Select-Object -First 1
    if (-not $dir) { throw (New-GampError not_found "Dossier $(Join-Path $www $Name) absent : créer le dossier du site d'abord.") }
    if ($Value -ne '') {
        if ($Key -eq 'php') { [void] (Get-GampPhpRequired $Value) }
        if ($Key -eq 'root' -and -not (Test-Path -LiteralPath (Join-Path $dir.FullName $Value) -PathType Container)) {
            throw (New-GampError not_found "Sous-dossier $(Join-Path $dir.FullName $Value) absent.")
        }
    }
    [void] (Initialize-GampUserIni)
    $ini = (Get-GampPath).UserIni
    $lines = [System.Collections.Generic.List[string]]::new([string[]] (Read-GampTextLine $ini))
    if ($Value -eq '') {
        [void] (Remove-GampIniValue $lines @('sites', $dir.Name) $Key)
        $left = @(Read-GampIniLine $lines.ToArray() | Where-Object { $_.Type -eq 'option' -and (Test-GampIniSameSection $_.Section @('sites', $dir.Name)) })
        if (-not $left.Count) { [void] (Remove-GampIniSection $lines @('sites', $dir.Name)) }
    }
    else { [void] (Set-GampIniValue $lines @('sites', $dir.Name) $Key $Value) }
    Write-GampTextLine $ini $lines.ToArray()
    [ordered]@{ site = $dir.Name; key = $Key; value = $Value; apache = Sync-GampApache }
}

# Retire la section [sites.<dossier>] de gamp.ini (jamais le dossier) puis régénère Apache.
function Remove-GampSite {
    param([Parameter(Mandatory)][string] $Name)
    $ini = (Get-GampPath).UserIni
    $removed = $false
    if (Test-Path -LiteralPath $ini) {
        $lines = [System.Collections.Generic.List[string]]::new([string[]] (Read-GampTextLine $ini))
        $removed = Remove-GampIniSection $lines @('sites', $Name)
        if ($removed) { Write-GampTextLine $ini $lines.ToArray() }
    }
    if (-not $removed) { throw (New-GampError not_found "Pas de section [sites.$Name] dans gamp.ini.") }
    [ordered]@{ site = $Name; removed = $true; apache = Sync-GampApache }
}
