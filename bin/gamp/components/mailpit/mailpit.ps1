# Mailpit : capture les mails envoyés en développement (SMTP local) et les montre dans une page web.
# Pas de service Windows : gamp mailpit run, au premier plan, Ctrl+C pour arrêter.
#
#   bin/mailpit/mailpit.exe   binaire (une seule version, mise à jour par gamp mailpit install)
#   tmp/mailpit.db            mails gardés d'un lancement à l'autre ([mailpit] max derniers)
#
# PHP : SMTP et smtp_port de chaque php.ini pointent vers Mailpit (voir Get-GampPhpIniDirective).

function Get-GampMailpitPath {
    $root = (Get-GampPath).Root
    $dir = Join-Path $root 'bin\mailpit'
    [pscustomobject]@{
        Dir      = $dir
        Exe      = Join-Path $dir 'mailpit.exe'
        Tmp      = Join-Path $root 'tmp'
        Database = Join-Path $root 'tmp\mailpit.db'
    }
}

function Get-GampMailpitSetting {
    param($Config)
    if (-not $Config) { $Config = Get-GampConfig }
    $smtp = Get-GampIntSetting 'mailpit' 'smtp_port' 1025 -Config $Config
    $http = Get-GampIntSetting 'mailpit' 'http_port' 8025 -Config $Config
    if ($smtp -eq $http) { throw (New-GampError config_invalid "[mailpit] smtp_port et http_port doivent être différents ($smtp).") }
    [pscustomobject]@{
        SmtpPort = $smtp
        HttpPort = $http
        Max      = Get-GampIntSetting 'mailpit' 'max' 500 -Config $Config
    }
}

# Mailpit installé par gamp : @{ Paths; Marker } ou $null.
function Get-GampMailpitInstalled {
    $paths = Get-GampMailpitPath
    if (-not (Test-Path -LiteralPath $paths.Dir)) { return $null }
    $marker = Read-GampComponentMarker $paths.Dir
    if (-not $marker) { return $null }
    [pscustomobject]@{ Paths = $paths; Marker = $marker }
}

function Get-GampMailpitRequired {
    $i = Get-GampMailpitInstalled
    if (-not $i) { throw (New-GampError not_found 'Mailpit n''est pas installé par gamp : gamp mailpit install') }
    $i
}

function Get-GampMailpitProcess {
    param([Parameter(Mandatory)] $Paths)
    @(Get-CimInstance Win32_Process -Filter "Name = 'mailpit.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($Paths.Dir + '\', [StringComparison]::OrdinalIgnoreCase) })
}

# Arguments de mailpit.exe : boucle locale seulement (ni réseau, ni alerte du pare-feu), mails gardés dans tmp/,
# identifiants SMTP quelconques acceptés (un MAILER_DSN avec utilisateur et mot de passe marche tel quel).
function Get-GampMailpitArgument {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings)
    @(
        '--listen', "127.0.0.1:$($Settings.HttpPort)"
        '--smtp', "127.0.0.1:$($Settings.SmtpPort)"
        '--database', $Paths.Database
        '--max', [string] $Settings.Max
        '--smtp-auth-accept-any'
        '--smtp-auth-allow-insecure'
    )
}

function Assert-GampMailpitPortFree {
    param([Parameter(Mandatory)] $Settings)
    foreach ($k in 'smtp_port', 'http_port') {
        $port = if ($k -eq 'smtp_port') { $Settings.SmtpPort } else { $Settings.HttpPort }
        $owner = Get-GampPortOwner $port
        if ($owner) {
            throw (New-GampError port_in_use "Le port $port est déjà utilisé par $($owner.name) (PID $($owner.pid), $($owner.path)). Arrêter ce programme ou changer [mailpit] $k." $owner)
        }
    }
}

# Installe ou met à jour Mailpit (refusé s'il tourne : le binaire serait verrouillé).
function Install-GampMailpit {
    param([string] $Version, [switch] $Force, [switch] $Interactive)
    $rel = Resolve-GampRelease 'mailpit' $(if ($Version) { $Version } else { 'latest' })
    $paths = Get-GampMailpitPath
    $marker = if (Test-Path -LiteralPath $paths.Dir) { Read-GampComponentMarker $paths.Dir } else { $null }
    if ((Test-Path -LiteralPath $paths.Dir) -and -not $marker) {
        throw (New-GampError error "$($paths.Dir) existe mais n'a pas été installé par gamp : gamp n'y touche pas." ([ordered]@{ path = $paths.Dir }))
    }
    $previous = if ($marker) { [string] $marker['version'] } else { $null }
    if ($previous -eq $rel.version -and -not $Force) {
        return [ordered]@{ action = 'unchanged'; version = $previous; path = $paths.Dir }
    }
    if (@(Get-GampMailpitProcess $paths).Count) { throw (New-GampError error 'Mailpit tourne (gamp mailpit run) : l''arrêter avant la mise à jour.') }

    $zip = Save-GampDownload $rel -Interactive:$Interactive
    $new = "$($paths.Dir).new"
    if (Test-Path -LiteralPath $new) { Remove-Item -LiteralPath $new -Recurse -Force }
    Expand-GampZip $zip.path $new
    if (-not (Test-Path -LiteralPath (Join-Path $new 'mailpit.exe'))) {
        Remove-Item -LiteralPath $new -Recurse -Force
        throw (New-GampError error "Archive inattendue : mailpit.exe absent de $($zip.path)")
    }
    Write-GampComponentMarker $new ([ordered]@{
            component   = 'mailpit'
            version     = $rel.version
            file        = $rel.fileName
            installedAt = (Get-Date).ToString('s')
        })
    $switch = Switch-GampComponentDir $paths.Dir $new
    Complete-GampComponentSwitch $switch
    $settings = Get-GampMailpitSetting
    [ordered]@{
        action   = if (-not $previous) { 'installed' } elseif ($previous -eq $rel.version) { 'reinstalled' } else { 'upgraded' }
        version  = $rel.version
        previous = $previous
        path     = $paths.Dir
        smtp     = "127.0.0.1:$($settings.SmtpPort)"
        url      = "http://localhost:$($settings.HttpPort)/"
    }
}
