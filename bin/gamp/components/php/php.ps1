# PHP : une branche par dossier (bin/php/php-<branche>, build NTS), php.ini généré depuis gamp.ini.
#
#   bin/php/php-<branche>/php.ini   généré depuis php.ini-development + [php.ini] + [php.extensions]
#   bin/php/current                 jonction vers la branche par défaut ([php] default) : php.exe du PATH
#   bin/php/php<branche>.cmd        lance une branche précise (php7.4 composer.phar install)
#   bin/php/cacert.pem              certificats racines (curl.se), partagé par toutes les branches
#
# Apache exécute PHP par mod_fcgid (php-cgi.exe), fragment conf/gamp/php.conf.

# Extensions chargées par zend_extension (et non extension)
$script:GampPhpZendExtensions = @('opcache', 'xdebug')
$script:GampShimMarker = '@REM gamp : lanceur généré, ne pas modifier'

function Get-GampPhpBase { Join-Path (Get-GampPath).Root 'bin\php' }

function Get-GampPhpPath {
    param([Parameter(Mandatory)][string] $Branch)
    $base = Get-GampPhpBase
    $dir = Join-Path $base "php-$Branch"
    [pscustomobject]@{
        Base    = $base
        Branch  = $Branch
        Dir     = $dir
        Php     = Join-Path $dir 'php.exe'
        Cgi     = Join-Path $dir 'php-cgi.exe'
        Ini     = Join-Path $dir 'php.ini'
        Ext     = Join-Path $dir 'ext'
        Shim    = Join-Path $base "php$Branch.cmd"
        Current = Join-Path $base 'current'
        Cacert  = Join-Path $base 'cacert.pem'
    }
}

# Branches installées par gamp, de la plus ancienne à la plus récente : @{ Paths; Marker }
function Get-GampPhpInstalled {
    $base = Get-GampPhpBase
    if (-not (Test-Path -LiteralPath $base)) { return @() }
    $found = foreach ($d in Get-ChildItem -LiteralPath $base -Directory -Filter 'php-*') {
        if ($d.Name -notmatch '^php-(\d+\.\d+)$') { continue }
        $marker = Read-GampComponentMarker $d.FullName
        if ($marker) { [pscustomobject]@{ Paths = Get-GampPhpPath $Matches[1]; Marker = $marker } }
    }
    @($found | Sort-Object { ConvertTo-GampVersionKey $_.Paths.Branch })
}

# Branches installées (propositions du menu).
function Get-GampPhpBranchName { @(Get-GampPhpInstalled | ForEach-Object { $_.Paths.Branch }) }

function Get-GampPhpRequired {
    param([Parameter(Mandatory)][string] $Branch)
    $i = Get-GampPhpInstalled | Where-Object { $_.Paths.Branch -eq $Branch }
    if (-not $i) { throw (New-GampError not_found "PHP $Branch n'est pas installé par gamp : gamp php install $Branch") }
    $i
}

# Branche par défaut ([php] default : latest ou une branche installée) ; $null si aucune branche installée.
# Une branche demandée mais absente est remplacée par la plus récente, avec un avertissement.
function Get-GampPhpDefault {
    param($Config)
    $installed = @(Get-GampPhpInstalled)
    $wanted = Get-GampSetting 'php' 'default' 'latest' -Config $Config
    if ($wanted -eq 'latest') { return $(if ($installed.Count) { $installed[-1] } else { $null }) }
    if ($wanted -notmatch '^\d+\.\d+$') { throw (New-GampError config_invalid "[php] default : '$wanted' n'est ni latest ni une branche (ex : 8.2).") }
    $pick = $installed | Where-Object { $_.Paths.Branch -eq $wanted }
    if (-not $pick -and $installed.Count) {
        Add-GampWarning "[php] default = $wanted, mais PHP $wanted n'est pas installé : PHP $($installed[-1].Paths.Branch) utilisé à la place (gamp php install $wanted ou gamp php use <branche>)."
        $pick = $installed[-1]
    }
    $pick
}

function New-GampPhpVcRedistRequired {
    New-GampError vcredist_required 'PHP ne démarre pas : runtime Microsoft Visual C++ absent ou trop ancien. Installer avec : gamp vcredist install'
}

# Visual Studio du build (vs18, vc15...), lu dans le nom du zip installé
function Get-GampPhpBuildVs {
    param([Parameter(Mandatory)] $Marker)
    $m = [regex]::Match([string] $Marker['file'], '-(v[cs]\d+)-x64', 'IgnoreCase')
    if ($m.Success) { $m.Groups[1].Value.ToLowerInvariant() } else { $null }
}

# ---------------------------------------------------------------------------------------------------------------
# php.ini
# ---------------------------------------------------------------------------------------------------------------

# Directives de [php.ini] puis de [php.ini."<branche>"] (qui l'emporte), {root} et {branch} remplacés.
function Get-GampPhpIniDirective {
    param([Parameter(Mandatory)][string] $Branch, $Config)
    if (-not $Config) { $Config = Get-GampConfig }
    # mail() (SMTP sous Windows) va vers Mailpit ([mailpit] smtp_port) ; [php.ini] peut le remplacer
    $out = [ordered]@{ SMTP = '127.0.0.1'; smtp_port = [string] (Get-GampMailpitSetting $Config).SmtpPort }
    foreach ($segments in @(@('php', 'ini'), @('php', 'ini', $Branch))) {
        $node = Get-GampConfigNode $Config $segments
        if ($node -isnot [System.Collections.IDictionary]) { continue }
        foreach ($k in $node.Keys) {
            if ($node[$k] -is [System.Collections.IDictionary]) { continue }
            $out[$k] = Expand-GampPlaceholder ([string] $node[$k]) -Branch $Branch
        }
    }
    $out
}

# Extensions voulues : [php.extensions."<branche>"] enabled remplace [php.extensions] enabled s'il est présent.
function Get-GampPhpExtensionSetting {
    param([Parameter(Mandatory)][string] $Branch, $Config)
    if (-not $Config) { $Config = Get-GampConfig }
    $branchList = Get-GampSetting @('php', 'extensions', $Branch) 'enabled' $null -Config $Config
    $list = if ($null -ne $branchList) { $branchList } else { Get-GampSetting @('php', 'extensions') 'enabled' '' -Config $Config }
    [string[]] (ConvertTo-GampList $list | ForEach-Object { $_.ToLowerInvariant() -replace '^php_', '' -replace '\.dll$', '' } | Select-Object -Unique)
}

# Lignes de chargement des extensions présentes dans ext/ : extension=php_x.dll, zend_extension="<chemin absolu>".
# gd s'appelle gd2 avant PHP 8 ; opcache est intégré à PHP à partir de 8.5 (pas de DLL).
function Get-GampPhpExtensionLine {
    param([Parameter(Mandatory)][string] $ExtDir, [string[]] $Names, [string[]] $Builtin = @())
    $lines = [System.Collections.Generic.List[string]]::new()
    $loaded = [System.Collections.Generic.List[string]]::new()
    $missing = [System.Collections.Generic.List[string]]::new()
    foreach ($name in $Names) {
        if ($name -in $Builtin) { $loaded.Add($name); continue }
        $file = "php_$name.dll"
        if (-not (Test-Path -LiteralPath (Join-Path $ExtDir $file)) -and $name -eq 'gd' -and (Test-Path -LiteralPath (Join-Path $ExtDir 'php_gd2.dll'))) { $file = 'php_gd2.dll' }
        if (-not (Test-Path -LiteralPath (Join-Path $ExtDir $file))) {
            if ($name -ne 'opcache') { $missing.Add($name) }
            continue
        }
        if ($name -in $script:GampPhpZendExtensions) { $lines.Add("zend_extension=`"$(ConvertTo-GampSlashPath (Join-Path $ExtDir $file))`"") }
        else { $lines.Add("extension=$file") }
        $loaded.Add($name)
    }
    [pscustomobject]@{ Lines = $lines.ToArray(); Loaded = $loaded.ToArray(); Missing = $missing.ToArray() }
}

# Texte du php.ini : modèle de PHP (php.ini-development), directives remplacées à leur place (ou ajoutées à la fin),
# extensions du modèle désactivées puis celles de gamp.ini ajoutées à la fin.
function New-GampPhpIni {
    param([Parameter(Mandatory)][AllowEmptyString()][string[]] $Template, [Parameter(Mandatory)][string] $ExtDir, [System.Collections.IDictionary] $Directives = @{}, [string[]] $Extensions = @(), [string[]] $Builtin = @())
    $lines = [System.Collections.Generic.List[string]]::new([string[]] $Template)
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*(zend_)?extension\s*=') { $lines[$i] = ';' + $lines[$i] }
    }
    $all = [ordered]@{ extension_dir = '"' + (ConvertTo-GampSlashPath $ExtDir) + '"' }
    # gamp.ini perd les guillemets : un chemin ou une URL est remis entre guillemets (espaces, parenthèses), pas une expression (E_ALL & ~E_NOTICE)
    foreach ($k in $Directives.Keys) {
        $v = [string] $Directives[$k]
        if ($v -match '[\\/]' -and $v -notmatch '^".*"$' -and $v -notmatch '"') { $v = "`"$v`"" }
        $all[$k] = $v
    }
    $appended = [System.Collections.Generic.List[string]]::new()
    foreach ($k in $all.Keys) {
        $line = "$k = $($all[$k])"
        $key = [regex]::Escape($k)
        $index = -1
        foreach ($pattern in "^\s*$key\s*=", "^\s*;\s*$key\s*=") {
            for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match $pattern) { $index = $i; break } }
            if ($index -ge 0) { break }
        }
        if ($index -ge 0) { $lines[$index] = $line } else { $appended.Add($line) }
    }
    $ext = Get-GampPhpExtensionLine $ExtDir $Extensions $Builtin
    $text = @(
        '; Généré par gamp : ne pas modifier, ce fichier est réécrit par "gamp php config".'
        '; Réglages : gamp.ini, sections [php.ini] et [php.extensions] (ou [php.ini."<branche>"] pour une seule branche).'
        ''
        $lines
        ''
        '[gamp]'
        $appended
        '; Extensions ([php.extensions] enabled)'
        $ext.Lines
    ) | ForEach-Object { $_ }
    [pscustomobject]@{ Text = ($text -join "`r`n") + "`r`n"; Loaded = $ext.Loaded; Missing = $ext.Missing }
}

# Extensions compilées dans PHP (php -n -m), en minuscules ; Zend OPcache -> opcache. Elles n'ont pas de DLL.
function Get-GampPhpBuiltin {
    param([Parameter(Mandatory)][string] $Php)
    $r = Invoke-GampNative $Php @('-n', '-m')
    if (Test-GampMissingDllExit $r.ExitCode) { throw (New-GampPhpVcRedistRequired) }
    @($r.Stdout -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^\[' } |
            ForEach-Object { if ($_ -eq 'Zend OPcache') { 'opcache' } else { $_.ToLowerInvariant() } } | Select-Object -Unique)
}

# Génère le php.ini d'une branche, le teste avec php.exe (avertissements de démarrage = refus), puis le met en place.
function Update-GampPhpIni {
    param([Parameter(Mandatory)] $Paths, $Config)
    $template = @('php.ini-development', 'php.ini-production') | ForEach-Object { Join-Path $Paths.Dir $_ } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $template) { throw (New-GampError error "Modèle php.ini-development absent de $($Paths.Dir).") }
    $ini = New-GampPhpIni (Read-GampTextLine $template) $Paths.Ext (Get-GampPhpIniDirective $Paths.Branch $Config) (Get-GampPhpExtensionSetting $Paths.Branch $Config) (Get-GampPhpBuiltin $Paths.Php)
    $staging = "$($Paths.Ini).new"
    [IO.File]::WriteAllText($staging, $ini.Text, [Text.UTF8Encoding]::new($false))
    try {
        $r = Invoke-GampNative $Paths.Php @('-c', $staging, '-r', 'echo PHP_VERSION;')
        if (Test-GampMissingDllExit $r.ExitCode) { throw (New-GampPhpVcRedistRequired) }
        $output = ($r.Stdout + $r.Stderr).Trim()
        $problems = @($output -split "`r?`n" | Where-Object { $_ -match 'Startup|Warning|Error|Deprecated' })
        if ($r.ExitCode -ne 0 -or $problems.Count) {
            throw (New-GampError config_invalid "php.ini de PHP $($Paths.Branch) refusé par PHP, rien n'a été modifié : $($problems -join ' / ')" ([ordered]@{ output = $output }))
        }
        Move-Item -LiteralPath $staging -Destination $Paths.Ini -Force
    } finally {
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Force }
    }
    if ($ini.Missing.Count) {
        $hint = ($ini.Missing | ForEach-Object { "gamp php extension install $_ $($Paths.Branch)" }) -join ' ; '
        Add-GampWarning "PHP $($Paths.Branch) : extensions absentes, ignorées : $($ini.Missing -join ', '). Pour les installer : $hint"
    }
    [ordered]@{ branch = $Paths.Branch; ini = $Paths.Ini; extensions = $ini.Loaded; missing = $ini.Missing }
}

# ---------------------------------------------------------------------------------------------------------------
# Lanceurs : bin/php/current et bin/php/php<branche>.cmd
# ---------------------------------------------------------------------------------------------------------------

# bin/php/current pointe vers la branche par défaut (jonction, sans droits admin). Un vrai dossier à cet endroit n'est jamais touché.
function Set-GampPhpCurrent {
    param([Parameter(Mandatory)][string] $Link, [string] $Target)
    $item = Get-Item -LiteralPath $Link -Force -ErrorAction SilentlyContinue
    if ($item) {
        if ($item.LinkType -ne 'Junction') { throw (New-GampError error "$Link existe et n'est pas une jonction créée par gamp : gamp n'y touche pas." ([ordered]@{ path = $Link })) }
        if ($Target -and $item.Target -eq $Target) { return }
        [IO.Directory]::Delete($Link)
    }
    if ($Target) { New-Item -ItemType Junction -Path $Link -Target $Target | Out-Null }
}

# Un lanceur php<branche>.cmd par branche installée ; ceux de gamp qui ne correspondent plus à rien sont supprimés.
function Update-GampPhpShim {
    $base = Get-GampPhpBase
    if (-not (Test-Path -LiteralPath $base)) { return @() }
    $branches = @(Get-GampPhpInstalled | ForEach-Object { $_.Paths.Branch })
    foreach ($b in $branches) {
        $text = "$script:GampShimMarker`r`n@`"%~dp0php-$b\php.exe`" %*`r`n"
        [IO.File]::WriteAllText((Join-Path $base "php$b.cmd"), $text, [Text.UTF8Encoding]::new($false))
    }
    foreach ($f in Get-ChildItem -LiteralPath $base -Filter 'php*.cmd' -File) {
        if ($f.Name -notmatch '^php(\d+\.\d+)\.cmd$' -or $Matches[1] -in $branches) { continue }
        if ((Get-Content -LiteralPath $f.FullName -TotalCount 1) -eq $script:GampShimMarker) { Remove-Item -LiteralPath $f.FullName -Force }
    }
    $branches
}

# Après un changement de branches ou de défaut : current, lanceurs, configuration d'Apache (redémarré s'il tourne).
function Sync-GampPhp {
    param([switch] $NoApache)
    $default = Get-GampPhpDefault
    $base = Get-GampPhpBase
    if (Test-Path -LiteralPath $base) { Set-GampPhpCurrent (Join-Path $base 'current') $(if ($default) { $default.Paths.Dir }) }
    [void] (Update-GampPhpShim)
    $apache = if ($NoApache) { 'skipped' } else { Sync-GampApache }
    [ordered]@{ default = if ($default) { $default.Paths.Branch } else { $null }; apache = $apache }
}

# ---------------------------------------------------------------------------------------------------------------
# Apache (mod_fcgid)
# ---------------------------------------------------------------------------------------------------------------

function New-GampPhpApacheFragment {
    param([Parameter(Mandatory)] $ApachePaths, [Parameter(Mandatory)] $Default)
    $q = { param($p) '"' + (ConvertTo-GampSlashPath $p) + '"' }
    $tmp = Join-Path (Get-GampPath).Root 'tmp'
    if (-not (Test-Path -LiteralPath $tmp)) { New-Item -ItemType Directory -Path $tmp -Force | Out-Null }
    @(
        '# Généré par gamp : PHP par FastCGI (mod_fcgid), un processus php-cgi par branche.'
        "# Branche par défaut : $($Default.Paths.Branch) ([php] default de gamp.ini)."
        ''
        '# php-cgi ne reçoit que ces variables d''environnement'
        'FcgidInitialEnv SystemRoot "${SystemRoot}"'
        'FcgidInitialEnv SystemDrive "${SystemDrive}"'
        "FcgidInitialEnv TEMP $(& $q $tmp)"
        "FcgidInitialEnv TMP $(& $q $tmp)"
        'FcgidInitialEnv PHP_FCGI_MAX_REQUESTS 10000'
        'FcgidMaxRequestsPerProcess 10000'
        '# Corps de requête jusqu''à 1 Go (la limite réelle reste post_max_size) ; requêtes longues et débogage pas à pas'
        'FcgidMaxRequestLen 1073741824'
        'FcgidIOTimeout 3600'
        'FcgidBusyTimeout 3600'
        'FcgidIdleTimeout 3600'
        ''
        "<Directory $(& $q $ApachePaths.Www)>"
        '    Options +ExecCGI'
        '</Directory>'
        '<FilesMatch "\.php$">'
        '    SetHandler fcgid-script'
        '</FilesMatch>'
        # mod_fcgid découpe la commande sur les espaces : guillemets échappés autour du chemin
        "FcgidWrapper `"\`"$(ConvertTo-GampSlashPath $Default.Paths.Cgi)\`"`" .php"
    ) -join "`r`n"
}

Register-GampApacheFragment -Name 'php' -Generate {
    param($Paths, $Settings)
    $default = Get-GampPhpDefault
    if ($default) { New-GampPhpApacheFragment $Paths $default }
}

# ---------------------------------------------------------------------------------------------------------------
# Installation
# ---------------------------------------------------------------------------------------------------------------

# Processus php.exe / php-cgi.exe lancés depuis ce dossier (lisibles seulement s'ils tournent sous l'utilisateur)
function Get-GampPhpProcess {
    param([Parameter(Mandatory)][string] $Dir)
    @(Get-CimInstance Win32_Process -Filter "Name = 'php.exe' OR Name = 'php-cgi.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($Dir + '\', [StringComparison]::OrdinalIgnoreCase) })
}

function Assert-GampPhpNotRunning {
    param([Parameter(Mandatory)][string] $Dir)
    $p = @(Get-GampPhpProcess $Dir)
    if ($p.Count) {
        $list = ($p | ForEach-Object { "$($_.Name) (PID $($_.ProcessId))" }) -join ', '
        throw (New-GampError error "PHP tourne depuis $Dir : $list. Les arrêter d'abord (Apache en console, serveur PHP, éditeur...)." ([ordered]@{ processes = @($p.ProcessId) }))
    }
}

# Remplace des fichiers d'une branche : Apache (service) arrêté le temps de l'opération, puis relancé avec sa
# configuration régénérée. Action reçoit le dossier de la branche.
function Invoke-GampPhpChange {
    param([Parameter(Mandatory)][string] $Dir, [Parameter(Mandatory)][scriptblock] $Action)
    $suspended = Suspend-GampApache
    try {
        Assert-GampPhpNotRunning $Dir
        $result = & $Action
    } catch {
        Resume-GampApache $suspended
        throw
    }
    $sync = Sync-GampPhp -NoApache:([bool] $suspended)
    if ($suspended) {
        [void] (Update-GampApacheConfig $suspended.Paths)
        Resume-GampApache $suspended
        $sync.apache = 'restarted'
    }
    [pscustomobject]@{ Result = $result; Sync = $sync }
}

# Installe ou met à jour une branche de PHP. Les extensions installées par gamp (PECL) sont reprises lors d'une
# mise à jour de correctif (même branche, mêmes DLL compatibles).
function Install-GampPhp {
    param([string] $Version, [switch] $Force, [switch] $Interactive)
    $rel = Resolve-GampRelease 'php' $(if ($Version) { $Version } else { 'latest' })
    $paths = Get-GampPhpPath $rel.branch
    $marker = Read-GampComponentMarker $paths.Dir
    if ((Test-Path -LiteralPath $paths.Dir) -and -not $marker) {
        throw (New-GampError error "$($paths.Dir) existe mais n'a pas été installé par gamp : gamp n'y touche pas." ([ordered]@{ path = $paths.Dir }))
    }
    $previous = if ($marker) { [string] $marker['version'] } else { $null }
    if ($previous -eq $rel.version -and -not $Force) {
        return [ordered]@{ action = 'unchanged'; branch = $rel.branch; version = $previous; path = $paths.Dir }
    }

    $zip = Save-GampDownload $rel -Interactive:$Interactive
    if (-not (Test-Path -LiteralPath $paths.Base)) { New-Item -ItemType Directory -Path $paths.Base -Force | Out-Null }
    $new = Join-Path $paths.Base ".php-$($rel.branch).new"
    if (Test-Path -LiteralPath $new) { Remove-Item -LiteralPath $new -Recurse -Force }
    Expand-GampZip $zip.path $new
    $check = Invoke-GampNative (Join-Path $new 'php.exe') @('-n', '-v')
    if (Test-GampMissingDllExit $check.ExitCode) { Remove-Item -LiteralPath $new -Recurse -Force; throw (New-GampPhpVcRedistRequired) }

    $extensions = [ordered]@{}
    if ($marker -and $marker['extensions'] -is [System.Collections.IDictionary]) {
        foreach ($name in $marker['extensions'].Keys) {
            $e = $marker['extensions'][$name]
            foreach ($f in @($e['files'])) { Copy-Item -LiteralPath (Join-Path $paths.Dir $f) -Destination (Join-Path $new $f) -Force -ErrorAction SilentlyContinue }
            $extensions[$name] = $e
        }
    }
    Write-GampComponentMarker $new ([ordered]@{
            component   = 'php'
            version     = $rel.version
            branch      = $rel.branch
            file        = $rel.fileName
            extensions  = $extensions
            installedAt = (Get-Date).ToString('s')
        })

    $change = Invoke-GampPhpChange $paths.Dir {
        $switch = Switch-GampComponentDir $paths.Dir $new
        try { $ini = Update-GampPhpIni $paths }
        catch { Undo-GampComponentSwitch $switch; throw }
        Complete-GampComponentSwitch $switch
        $ini
    }
    if (-not (Test-Path -LiteralPath $paths.Cacert)) {
        try { [void] (Update-GampPhpCacert -Interactive:$Interactive) }
        catch { Add-GampWarning "cacert.pem non installé ($($_.Exception.Message)) : gamp php cacert" }
    }
    [ordered]@{
        action     = if (-not $previous) { 'installed' } elseif ($previous -eq $rel.version) { 'reinstalled' } else { 'upgraded' }
        branch     = $rel.branch
        version    = $rel.version
        previous   = $previous
        path       = $paths.Dir
        extensions = $change.Result.extensions
        default    = $change.Sync.default
        apache     = $change.Sync.apache
    }
}

function Remove-GampPhp {
    param([Parameter(Mandatory)][string] $Branch)
    $i = Get-GampPhpRequired $Branch
    $wanted = Get-GampSetting 'php' 'default' 'latest'
    if ($wanted -eq $Branch) { throw (New-GampError error "PHP $Branch est la branche par défaut ([php] default) : gamp php use <autre branche> d'abord.") }
    $change = Invoke-GampPhpChange $i.Paths.Dir {
        $current = Join-Path $i.Paths.Base 'current'
        $link = Get-Item -LiteralPath $current -Force -ErrorAction SilentlyContinue
        if ($link -and $link.LinkType -eq 'Junction' -and $link.Target -eq $i.Paths.Dir) { [IO.Directory]::Delete($current) }
        Remove-Item -LiteralPath $i.Paths.Dir -Recurse -Force
    }
    [ordered]@{ branch = $Branch; removed = $true; default = $change.Sync.default; apache = $change.Sync.apache }
}

# Change la branche par défaut (écrite dans gamp.ini) : current, lanceurs et Apache suivent.
function Set-GampPhpDefault {
    param([Parameter(Mandatory)][string] $Branch)
    if ($Branch -ne 'latest') { [void] (Get-GampPhpRequired $Branch) }
    [void] (Initialize-GampUserIni)
    $ini = (Get-GampPath).UserIni
    $lines = [System.Collections.Generic.List[string]]::new([string[]] (Read-GampTextLine $ini))
    [void] (Set-GampIniValue $lines @('php') 'default' $Branch)
    Write-GampTextLine $ini $lines.ToArray()
    $sync = Sync-GampPhp
    [ordered]@{ setting = $Branch; default = $sync.default; apache = $sync.apache }
}

# Régénère le php.ini d'une branche (ou de toutes) depuis gamp.ini, puis Apache.
function Update-GampPhpConfig {
    param([string] $Branch)
    $targets = if ($Branch) { @(Get-GampPhpRequired $Branch) } else { @(Get-GampPhpInstalled) }
    if (-not $targets.Count) { throw (New-GampError not_found 'Aucune branche de PHP installée par gamp : gamp php install') }
    $config = Get-GampConfig
    $results = foreach ($t in $targets) { Update-GampPhpIni $t.Paths $config }
    $sync = Sync-GampPhp
    [ordered]@{ branches = @($results); default = $sync.default; apache = $sync.apache }
}

function Update-GampPhpCacert {
    param([switch] $Force, [switch] $Interactive)
    $rel = Resolve-GampRelease 'cacert'
    $file = Save-GampDownload $rel -Force:$Force -Interactive:$Interactive
    $base = Get-GampPhpBase
    if (-not (Test-Path -LiteralPath $base)) { New-Item -ItemType Directory -Path $base -Force | Out-Null }
    $target = Join-Path $base 'cacert.pem'
    Copy-Item -LiteralPath $file.path -Destination $target -Force
    [void] (Update-GampPhpCacertCa)
    [ordered]@{ path = $target; verification = $file.verification; date = (Get-Item -LiteralPath $target).LastWriteTime.ToString('s') }
}

# Ajoute la CA locale de gamp (si elle existe) à la fin de bin/php/cacert.pem, entre deux marqueurs, ou l'en retire :
# PHP (curl, openssl) fait alors confiance aux sites https://<dossier>.localhost. Renvoie added | removed | absent.
function Update-GampPhpCacertCa {
    param($Ca = (Get-GampHttpsCa))
    $file = Join-Path (Get-GampPhpBase) 'cacert.pem'
    if (-not (Test-Path -LiteralPath $file)) { return 'absent' }
    $text = [IO.File]::ReadAllText($file)
    $pattern = '(?s)\r?\n?' + [regex]::Escape($script:GampCaPemBegin) + '.*?' + [regex]::Escape($script:GampCaPemEnd) + '\r?\n?'
    $text = [regex]::Replace($text, $pattern, '').TrimEnd() + "`n"
    if ($Ca) { $text += "`n$script:GampCaPemBegin`n$($Ca.Subject)`n$($Ca.ExportCertificatePem())`n$script:GampCaPemEnd`n" }
    [IO.File]::WriteAllText($file, $text, [Text.UTF8Encoding]::new($false))
    if ($Ca) { 'added' } else { 'removed' }
}

# ---------------------------------------------------------------------------------------------------------------
# Extensions PECL (downloads.php.net/~windows/pecl/releases/<nom>/<version>/)
# ---------------------------------------------------------------------------------------------------------------

# Installe une extension PECL dans une branche : php_<nom>.dll dans ext/, les autres DLL du zip (dépendances,
# ex. imagick) à côté de php.exe. L'extension est ajoutée à [php.extensions] enabled.
function Install-GampPhpExtension {
    param([Parameter(Mandatory)][string] $Name, [string] $Branch, [string] $Version, [switch] $Interactive)
    $Name = $Name.ToLowerInvariant() -replace '^php_', ''
    if ($Name -notmatch '^[a-z0-9_]+$') { throw (New-GampError invalid_argument "Nom d'extension invalide : '$Name'") }
    $target = if ($Branch) { Get-GampPhpRequired $Branch } else { Get-GampPhpDefault }
    if (-not $target) { throw (New-GampError not_found 'Aucune branche de PHP installée par gamp : gamp php install') }
    $paths = $target.Paths
    $vs = Get-GampPhpBuildVs $target.Marker
    if (-not $vs) { throw (New-GampError error "Build de PHP $($paths.Branch) inconnu (gamp-component.json) : gamp php install $($paths.Branch) --force") }
    if (Test-Path -LiteralPath (Join-Path $paths.Ext "php_$Name.dll")) {
        $owned = $target.Marker['extensions'] -is [System.Collections.IDictionary] -and $target.Marker['extensions'].Contains($Name)
        if (-not $owned) { throw (New-GampError error "$Name est livrée avec PHP $($paths.Branch) : l'activer avec gamp config set php.extensions enabled ...") }
    }
    $rel = Resolve-GampPeclRelease $Name $paths.Branch $vs $Version
    $zip = Save-GampDownload $rel -Interactive:$Interactive

    $tmp = Join-Path $paths.Base ".pecl-$Name.tmp"
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    Expand-GampZip $zip.path $tmp
    try {
        $dll = Join-Path $tmp "php_$Name.dll"
        if (-not (Test-Path -LiteralPath $dll)) { throw (New-GampError source_invalid "php_$Name.dll absent de $($rel.fileName)" ([ordered]@{ url = $rel.url })) }
        $marker = $target.Marker
        $owned = @()
        if ($marker['extensions'] -is [System.Collections.IDictionary]) { foreach ($e in $marker['extensions'].Values) { $owned += @($e['files']) } }
        $change = Invoke-GampPhpChange $paths.Dir {
            $files = [System.Collections.Generic.List[string]]::new()
            Copy-Item -LiteralPath $dll -Destination $paths.Ext -Force
            $files.Add("ext\php_$Name.dll")
            foreach ($d in Get-ChildItem -LiteralPath $tmp -Filter '*.dll' -File | Where-Object Name -NE "php_$Name.dll") {
                $dest = Join-Path $paths.Dir $d.Name
                if ((Test-Path -LiteralPath $dest) -and $d.Name -notin $owned) {
                    Add-GampWarning "$($d.Name) existe déjà dans PHP $($paths.Branch) (fourni par PHP) : conservé."
                    continue
                }
                Copy-Item -LiteralPath $d.FullName -Destination $dest -Force
                $files.Add($d.Name)
            }
            if ($marker['extensions'] -isnot [System.Collections.IDictionary]) { $marker['extensions'] = [ordered]@{} }
            $marker['extensions'][$Name] = [ordered]@{ version = $rel.version; file = $rel.fileName; files = $files.ToArray() }
            Write-GampComponentMarker $paths.Dir $marker
            Enable-GampPhpExtensionSetting $Name
            Update-GampPhpIni $paths
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($Name -in 'sqlsrv', 'pdo_sqlsrv' -and -not (Get-GampSqlServerOdbcDriver)) {
        Add-GampWarning "$Name a besoin du pilote ODBC Microsoft pour SQL Server, absent de ce poste (gamp ne l'installe pas) : https://learn.microsoft.com/sql/connect/odbc/download-odbc-driver-for-sql-server"
    }
    [ordered]@{ extension = $Name; version = $rel.version; branch = $paths.Branch; loaded = $Name -in $change.Result.extensions; apache = $change.Sync.apache }
}

# Pilotes ODBC pour SQL Server installés (64 bits), requis par sqlsrv et pdo_sqlsrv
function Get-GampSqlServerOdbcDriver {
    $drivers = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\ODBC\ODBCINST.INI\ODBC Drivers' -ErrorAction SilentlyContinue
    if (-not $drivers) { return @() }
    @($drivers.PSObject.Properties.Name | Where-Object { $_ -match '^ODBC Driver \d+ for SQL Server$' })
}

# Ajoute une extension à [php.extensions] enabled (liste effective, valeurs par défaut comprises).
function Enable-GampPhpExtensionSetting {
    param([Parameter(Mandatory)][string] $Name)
    $current = [string[]] (ConvertTo-GampList (Get-GampSetting @('php', 'extensions') 'enabled' ''))
    if ($Name -in $current) { return }
    [void] (Initialize-GampUserIni)
    $ini = (Get-GampPath).UserIni
    $lines = [System.Collections.Generic.List[string]]::new([string[]] (Read-GampTextLine $ini))
    [void] (Set-GampIniValue $lines @('php', 'extensions') 'enabled' ((@($current) + $Name) -join ', '))
    Write-GampTextLine $ini $lines.ToArray()
}

# Extensions d'une branche : intégrées à PHP, livrées (ext/), installées par gamp (PECL) ; activée ou non.
function Get-GampPhpExtensionInfo {
    param([string] $Branch)
    $target = if ($Branch) { Get-GampPhpRequired $Branch } else { Get-GampPhpDefault }
    if (-not $target) { throw (New-GampError not_found 'Aucune branche de PHP installée par gamp : gamp php install') }
    $paths = $target.Paths
    $enabled = @(Get-GampPhpExtensionSetting $paths.Branch)
    $builtin = @(Get-GampPhpBuiltin $paths.Php)
    $pecl = if ($target.Marker['extensions'] -is [System.Collections.IDictionary]) { $target.Marker['extensions'] } else { @{} }
    $names = [System.Collections.Generic.SortedSet[string]]::new([string[]] $enabled)
    foreach ($f in Get-ChildItem -LiteralPath $paths.Ext -Filter 'php_*.dll' -File -ErrorAction SilentlyContinue) {
        [void] $names.Add(($f.BaseName -replace '^php_', '').ToLowerInvariant())
    }
    foreach ($b in $builtin) { [void] $names.Add($b) }
    $list = foreach ($n in $names) {
        $source = if ($pecl.Contains($n)) { 'pecl' } elseif ($n -in $builtin) { 'builtin' }
        elseif ((Test-Path -LiteralPath (Join-Path $paths.Ext "php_$n.dll")) -or ($n -eq 'gd' -and (Test-Path -LiteralPath (Join-Path $paths.Ext 'php_gd2.dll')))) { 'bundled' }
        else { 'missing' }
        $state = if ($source -eq 'builtin') { 'always' } elseif ($n -in $enabled) { if ($source -eq 'missing') { 'missing' } else { 'enabled' } } else { 'available' }
        if ($n -eq 'gd2' -and 'gd' -in $names) { continue }
        [ordered]@{ name = $n; source = $source; state = $state; version = if ($source -eq 'pecl') { $pecl[$n]['version'] } else { $null } }
    }
    [ordered]@{ branch = $paths.Branch; extensions = @($list) }
}

# Retire une extension installée par gamp (PECL) d'une branche : sa DLL et ses dépendances non partagées.
# Elle sort de [php.extensions] enabled quand plus aucune branche ne la fournit.
function Remove-GampPhpExtension {
    param([Parameter(Mandatory)][string] $Name, [string] $Branch)
    $Name = $Name.ToLowerInvariant() -replace '^php_', ''
    $target = if ($Branch) { Get-GampPhpRequired $Branch } else { Get-GampPhpDefault }
    if (-not $target) { throw (New-GampError not_found 'Aucune branche de PHP installée par gamp : gamp php install') }
    $paths = $target.Paths
    $marker = $target.Marker
    if ($marker['extensions'] -isnot [System.Collections.IDictionary] -or -not $marker['extensions'].Contains($Name)) {
        throw (New-GampError not_found "$Name n'a pas été installée par gamp dans PHP $($paths.Branch) (seules les extensions PECL se retirent ; une extension livrée se désactive dans [php.extensions] enabled).")
    }
    $shared = @(foreach ($k in $marker['extensions'].Keys) { if ($k -ne $Name) { @($marker['extensions'][$k]['files']) } })
    $change = Invoke-GampPhpChange $paths.Dir {
        foreach ($f in @($marker['extensions'][$Name]['files'])) {
            if ($f -in $shared) { continue }
            Remove-Item -LiteralPath (Join-Path $paths.Dir $f) -Force -ErrorAction SilentlyContinue
        }
        $marker['extensions'].Remove($Name)
        Write-GampComponentMarker $paths.Dir $marker
        $still = @(Get-GampPhpInstalled | Where-Object { Test-Path -LiteralPath (Join-Path $_.Paths.Ext "php_$Name.dll") })
        if (-not $still.Count) { Disable-GampPhpExtensionSetting $Name }
        Update-GampPhpIni $paths
    }
    [ordered]@{ extension = $Name; branch = $paths.Branch; removed = $true; apache = $change.Sync.apache }
}

function Disable-GampPhpExtensionSetting {
    param([Parameter(Mandatory)][string] $Name)
    $current = [string[]] (ConvertTo-GampList (Get-GampSetting @('php', 'extensions') 'enabled' ''))
    if ($Name -notin $current) { return }
    [void] (Initialize-GampUserIni)
    $ini = (Get-GampPath).UserIni
    $lines = [System.Collections.Generic.List[string]]::new([string[]] (Read-GampTextLine $ini))
    [void] (Set-GampIniValue $lines @('php', 'extensions') 'enabled' ((@($current | Where-Object { $_ -ne $Name })) -join ', '))
    Write-GampTextLine $ini $lines.ToArray()
}
