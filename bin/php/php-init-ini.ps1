# Génère le php.ini d'une version à partir de php.ini-development (appelé par php-init-ini.bat)
param(
    [Parameter(Mandatory = $true)][string] $PhpDir,
    [Parameter(Mandatory = $true)][string] $Root
)
$ErrorActionPreference = 'Stop'

$PhpDir = (Resolve-Path -LiteralPath $PhpDir).Path.TrimEnd('\')
$Root = (Resolve-Path -LiteralPath $Root).Path.TrimEnd('\')
$version = (Split-Path -Path $PhpDir -Leaf).Substring(3)
$iniPath = Join-Path $PhpDir 'php.ini'
$template = Join-Path $PhpDir 'php.ini-development'
$cacert = Join-Path $Root 'bin\php\cacert.pem'
$r = $Root -replace '\\', '/'

if (Test-Path -LiteralPath $iniPath) { throw "php.ini existe déjà dans $PhpDir" }
if (-not (Test-Path -LiteralPath $template)) { throw "php.ini-development introuvable dans $PhpDir" }

$ini = [IO.File]::ReadAllText($template)
$nl = if ($ini.Contains("`r`n")) { "`r`n" } else { "`n" }

# Remplace la première ligne (commentée ou non) de la directive
function Set-Directive([string] $Key, [string] $Value, [string] $Pattern) {
    if (-not $Pattern) { $Pattern = '(?m)^;?' + [regex]::Escape($Key) + '[ \t]*=[^\r\n]*' }
    $re = [regex] $Pattern
    if ($re.IsMatch($script:ini)) {
        $script:ini = $re.Replace($script:ini, ("$Key = $Value" -replace '\$', '$$$$'), 1)
    } else {
        Write-Warning "$Key introuvable, ignoré"
    }
}

Set-Directive 'realpath_cache_size' '4096k'
Set-Directive 'memory_limit' '512M'
Set-Directive 'error_log' "`"$r/logs/php$($version)_errors.log`""
Set-Directive 'post_max_size' '70M'
# Le modèle contient aussi ;extension_dir = "./" (Unix) : cibler la ligne Windows
Set-Directive 'extension_dir' '"ext"' '(?m)^;[ \t]*extension_dir[ \t]*=[ \t]*"ext"[^\r\n]*'
Set-Directive 'upload_tmp_dir' "`"$r/tmp`""
Set-Directive 'upload_max_filesize' '64M'
Set-Directive 'date.timezone' '"Europe/Paris"'
Set-Directive 'soap.wsdl_cache_dir' "`"$r/tmp`""
Set-Directive 'opcache.file_cache' "`"$r/tmp`""
Set-Directive 'curl.cainfo' "`"$r/bin/php/cacert.pem`""
Set-Directive 'openssl.cafile' "`"$r/bin/php/cacert.pem`""

# Extensions fournies avec PHP à activer (gère aussi l'ancienne forme php_xxx.dll et les noms alternatifs a|b)
$extensions = 'curl', 'exif', 'fileinfo', 'gd|gd2', 'gettext', 'gmp', 'intl', 'mbstring', 'mysqli', 'odbc', 'openssl',
    'pdo_mysql', 'pdo_odbc', 'pdo_pgsql', 'pdo_sqlite', 'sockets', 'sodium', 'zip'
foreach ($ext in $extensions) {
    $names = ($ext -split '\|' | ForEach-Object { [regex]::Escape($_) }) -join '|'
    # Le commentaire éventuel en fin de ligne est conservé (ex : ;extension=exif ; Must be after mbstring)
    $re = [regex] ('(?m)^;(?=extension=(php_)?(' + $names + ')(\.dll)?([ \t]|\r?$))')
    if ($re.IsMatch($ini)) { $ini = $re.Replace($ini, '', 1) } else { Write-Warning "extension $ext introuvable, ignorée" }
}

# Extensions PECL prêtes à activer (php-install-extension.bat), placées après une extension existante
$pecl = [ordered] @{ imagick = 'gmp'; pdo_sqlsrv = 'pdo_sqlite'; redis = 'pgsql'; ssh2 = 'shmop' }
foreach ($ext in $pecl.Keys) {
    $re = [regex] ('(?m)^;?extension=(php_)?' + [regex]::Escape($pecl[$ext]) + '(\.dll)?[^\r\n]*')
    if ($re.IsMatch($ini)) { $ini = $re.Replace($ini, '$0' + $nl + ';extension=' + $ext, 1) }
}

[IO.File]::WriteAllText($iniPath, $ini)
Write-Output "php.ini créé : $iniPath"

# Un seul cacert.pem partagé par toutes les versions
if (-not (Test-Path -LiteralPath $cacert)) {
    Write-Output 'Téléchargement de cacert.pem...'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri 'https://curl.se/ca/cacert.pem' -OutFile $cacert -UseBasicParsing
        Write-Output "cacert.pem téléchargé : $cacert"
    } catch {
        Write-Warning "téléchargement de cacert.pem impossible ($($_.Exception.Message)) : HTTPS échouera depuis PHP tant qu'il manque"
    }
}
