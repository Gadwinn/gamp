# MariaDB : une branche par dossier (bin/mariadb/mariadb-<branche>), ses données dans son sous-dossier data/.
# Plusieurs branches installées possibles, une seule active ([mariadb] default) : même port, même service.
#
#   bin/mariadb/mariadb-<branche>/my.ini   généré depuis gamp.ini ([mariadb], [mariadb.ini]) ; lu aussi par les
#                                          clients de la branche (mariadb.exe, mariadb-dump...) : compte de gamp
#   bin/mariadb/mariadb-<branche>/data/    données (à l'utilisateur : jamais supprimées sans --force)
#   bin/mariadb/current                    jonction vers la branche active : service et PATH passent par elle
#
# Compte gamp_ro@localhost (SELECT, SHOW VIEW) : lecture seule garantie par le serveur (gamp db query, MCP).

$script:GampMariaDbSystemDb = @('information_schema', 'mysql', 'performance_schema', 'sys')
$script:GampMariaDbRoUser = 'gamp_ro'

function Get-GampMariaDbBase { Join-Path (Get-GampPath).Root 'bin\mariadb' }

function Get-GampMariaDbPath {
    param([Parameter(Mandatory)][string] $Branch)
    $root = (Get-GampPath).Root
    $base = Get-GampMariaDbBase
    $dir = Join-Path $base "mariadb-$Branch"
    $bin = Join-Path $dir 'bin'
    [pscustomobject]@{
        Base      = $base
        Branch    = $Branch
        Dir       = $dir
        Bin       = $bin
        Server    = Join-Path $bin 'mariadbd.exe'
        Client    = Join-Path $bin 'mariadb.exe'
        Admin     = Join-Path $bin 'mariadb-admin.exe'
        Dump      = Join-Path $bin 'mariadb-dump.exe'
        InstallDb = Join-Path $bin 'mariadb-install-db.exe'
        Upgrade   = Join-Path $bin 'mariadb-upgrade.exe'
        Ini       = Join-Path $dir 'my.ini'
        Data      = Join-Path $dir 'data'
        Current   = Join-Path $base 'current'
        Logs      = Join-Path $root 'logs'
        ErrorLog  = Join-Path $root 'logs\mariadb-error.log'
    }
}

# Branches installées par gamp, de la plus ancienne à la plus récente : @{ Paths; Marker }
function Get-GampMariaDbInstalled {
    $base = Get-GampMariaDbBase
    if (-not (Test-Path -LiteralPath $base)) { return @() }
    $found = foreach ($d in Get-ChildItem -LiteralPath $base -Directory -Filter 'mariadb-*') {
        if ($d.Name -notmatch '^mariadb-(\d+\.\d+)$') { continue }
        $marker = Read-GampComponentMarker $d.FullName
        if ($marker) { [pscustomobject]@{ Paths = Get-GampMariaDbPath $Matches[1]; Marker = $marker } }
    }
    @($found | Sort-Object { ConvertTo-GampVersionKey $_.Paths.Branch })
}

# Propositions du menu : branches installées, bases de la branche active (lues sur le disque, serveur arrêté ou non).
function Get-GampMariaDbBranchName { @(Get-GampMariaDbInstalled | ForEach-Object { $_.Paths.Branch }) }
function Get-GampMariaDbDatabaseName {
    $active = Get-GampMariaDbActive
    if ($active) { Get-GampMariaDbDataDatabase $active.Paths.Data } else { @() }
}

function Get-GampMariaDbRequired {
    param([Parameter(Mandatory)][string] $Branch)
    $i = Get-GampMariaDbInstalled | Where-Object { $_.Paths.Branch -eq $Branch }
    if (-not $i) { throw (New-GampError not_found "MariaDB $Branch n'est pas installé par gamp : gamp mariadb install $Branch") }
    $i
}

function Get-GampMariaDbSetting {
    param($Config)
    if (-not $Config) { $Config = Get-GampConfig }
    $service = Get-GampSetting 'mariadb' 'service' 'gamp-mariadb' -Config $Config
    if ($service -notmatch '^[A-Za-z0-9_.-]+$') { throw (New-GampError config_invalid "[mariadb] service : nom invalide '$service'.") }
    $default = Get-GampSetting 'mariadb' 'default' 'latest' -Config $Config
    if ($default -ne 'latest' -and $default -notmatch '^\d+\.\d+$') { throw (New-GampError config_invalid "[mariadb] default : '$default' n'est ni latest ni une branche (ex : 11.8).") }
    $user = Get-GampSetting 'mariadb' 'user' 'root' -Config $Config
    if ($user -notmatch '^[A-Za-z0-9_.$-]{1,80}$') { throw (New-GampError config_invalid "[mariadb] user : nom de compte invalide '$user'.") }
    # Mot de passe vide accepté (option présente mais vide) : Get-GampSetting le remplacerait par la valeur par défaut
    $node = Get-GampConfigNode $Config @('mariadb')
    $password = if ($node -is [System.Collections.IDictionary] -and $node.Contains('password') -and $node['password'] -isnot [System.Collections.IDictionary]) { [string] $node['password'] } else { 'root' }
    [pscustomobject]@{
        Default  = $default
        Port     = Get-GampIntSetting 'mariadb' 'port' 3306 -Config $Config
        Service  = $service
        User     = $user
        Password = $password
    }
}

# Branche active ([mariadb] default : latest ou une branche installée) ; $null si aucune branche installée.
function Get-GampMariaDbActive {
    param($Settings)
    if (-not $Settings) { $Settings = Get-GampMariaDbSetting }
    $installed = @(Get-GampMariaDbInstalled)
    if ($Settings.Default -eq 'latest') { return $(if ($installed.Count) { $installed[-1] } else { $null }) }
    $pick = $installed | Where-Object { $_.Paths.Branch -eq $Settings.Default }
    if (-not $pick -and $installed.Count) {
        Add-GampWarning "[mariadb] default = $($Settings.Default), mais MariaDB $($Settings.Default) n'est pas installé : MariaDB $($installed[-1].Paths.Branch) utilisé à la place."
        $pick = $installed[-1]
    }
    $pick
}

function Get-GampMariaDbActiveRequired {
    param($Settings)
    $a = Get-GampMariaDbActive $Settings
    if (-not $a) { throw (New-GampError not_found 'MariaDB n''est pas installé par gamp : gamp mariadb install') }
    $a
}

# ---------------------------------------------------------------------------------------------------------------
# my.ini
# ---------------------------------------------------------------------------------------------------------------

# Directives de [mariadb.ini] puis [mariadb.ini."<branche>"] ; une valeur vide retire la directive.
function Get-GampMariaDbIniDirective {
    param([Parameter(Mandatory)][string] $Branch, $Config)
    if (-not $Config) { $Config = Get-GampConfig }
    $out = [ordered]@{}
    foreach ($segments in @(@('mariadb', 'ini'), @('mariadb', 'ini', $Branch))) {
        $node = Get-GampConfigNode $Config $segments
        if ($node -isnot [System.Collections.IDictionary]) { continue }
        foreach ($k in $node.Keys) {
            if ($node[$k] -is [System.Collections.IDictionary]) { continue }
            $out[$k] = Expand-GampPlaceholder ([string] $node[$k]) -Branch $Branch
        }
    }
    foreach ($k in @($out.Keys)) { if ($out[$k] -eq '') { $out.Remove($k) } }
    $out
}

# Valeur d'un fichier d'options MariaDB : entre guillemets si besoin (\ et " échappés).
function ConvertTo-GampMyIniValue {
    param([AllowEmptyString()][string] $Value)
    if ($Value -match '^[A-Za-z0-9_.:/+-]+$') { return $Value }
    '"' + $Value.Replace('\', '\\').Replace('"', '\"') + '"'
}

# Texte du my.ini d'une branche. Réservées à gamp : datadir, port, bind-address (boucle locale), log-error.
function New-GampMariaDbIni {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings, [System.Collections.IDictionary] $Directives = @{})
    $reserved = 'datadir', 'port', 'bind-address', 'bind_address', 'log-error', 'log_error'
    $server = [ordered]@{
        'datadir'      = ConvertTo-GampSlashPath $Paths.Data
        'port'         = $Settings.Port
        'bind-address' = '127.0.0.1'
        'log-error'    = ConvertTo-GampSlashPath $Paths.ErrorLog
    }
    foreach ($k in $Directives.Keys) {
        if ($k -in $reserved) { Add-GampWarning "[mariadb.ini] $k ignoré : réglé par gamp ([mariadb] port, données dans $($Paths.Data))."; continue }
        $server[$k] = $Directives[$k]
    }
    $lines = @(
        '# Généré par gamp : ne pas modifier, ce fichier est réécrit par "gamp mariadb config".'
        '# Réglages : gamp.ini, sections [mariadb] et [mariadb.ini] (ou [mariadb.ini."<branche>"]).'
        ''
        '[mysqld]'
        foreach ($k in $server.Keys) { "$k=$(ConvertTo-GampMyIniValue ([string] $server[$k]))" }
        ''
        '# Clients de cette branche (mariadb, mariadb-dump...) : compte de gamp ([mariadb] user et password)'
        '[client]'
        'host=127.0.0.1'
        "port=$($Settings.Port)"
        "user=$(ConvertTo-GampMyIniValue $Settings.User)"
        "password=$(ConvertTo-GampMyIniValue $Settings.Password)"
        'default-character-set=utf8mb4'
    )
    ($lines -join "`r`n") + "`r`n"
}

function Update-GampMariaDbIni {
    param([Parameter(Mandatory)] $Paths, $Settings, $Config)
    if (-not $Config) { $Config = Get-GampConfig }
    if (-not $Settings) { $Settings = Get-GampMariaDbSetting $Config }
    if (-not (Test-Path -LiteralPath $Paths.Logs)) { New-Item -ItemType Directory -Path $Paths.Logs -Force | Out-Null }
    $text = New-GampMariaDbIni $Paths $Settings (Get-GampMariaDbIniDirective $Paths.Branch $Config)
    [IO.File]::WriteAllText($Paths.Ini, $text, [Text.UTF8Encoding]::new($false))
    [ordered]@{ branch = $Paths.Branch; ini = $Paths.Ini }
}

# ---------------------------------------------------------------------------------------------------------------
# Processus, service, serveur
# ---------------------------------------------------------------------------------------------------------------

# Service Windows de MariaDB : @{ name; state = absent|running|stopped|...; ours }. Le service passe par la jonction
# current : changer de branche ne demande pas de toucher au service (ni les droits administrateur).
function Get-GampMariaDbServiceInfo {
    param([Parameter(Mandatory)] $Settings)
    $name = $Settings.Service
    $svc = Get-GampService $name
    if (-not $svc) { return [ordered]@{ name = $name; state = 'absent'; ours = $false } }
    $image = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$name" -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
    $server = Join-Path (Get-GampMariaDbBase) 'current\bin\mariadbd.exe'
    [ordered]@{ name = $name; state = $svc.Status.ToString().ToLowerInvariant(); ours = [bool] ($image -and $image.Contains($server)) }
}

function Assert-GampMariaDbServiceOurs {
    param($Info)
    if ($Info.state -eq 'absent') { throw (New-GampError not_found "Service $($Info.name) absent : gamp mariadb service install (ou gamp mariadb run sans service)") }
    if (-not $Info.ours) { throw (New-GampError error "Le service $($Info.name) n'a pas été installé par gamp pour ce MariaDB : gamp n'y touche pas. Changer [mariadb] service ou le supprimer à la main.") }
}

function Get-GampMariaDbServiceImage {
    param([Parameter(Mandatory)] $Settings)
    $cur = Join-Path (Get-GampMariaDbBase) 'current'
    "`"$cur\bin\mariadbd.exe`" `"--defaults-file=$cur\my.ini`" `"$($Settings.Service)`""
}

# Processus mariadbd de gamp (toutes branches, console ou service).
# Sans droits admin, le chemin d'un processus du service (LocalSystem) est illisible : on le retrouve par le PID du service.
function Get-GampMariaDbProcess {
    param($Settings)
    $base = Get-GampMariaDbBase
    $ids = @(Get-CimInstance Win32_Process -Filter "Name = 'mariadbd.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($base + '\', [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object ProcessId)
    if ($Settings -and (Get-GampMariaDbServiceInfo $Settings).ours) {
        $svcPid = (Get-CimInstance Win32_Service -Filter "Name = '$($Settings.Service)'" -ErrorAction SilentlyContinue).ProcessId
        if ($svcPid) { $ids += $svcPid }
    }
    @($ids | Sort-Object -Unique | ForEach-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
}

# Lance un outil de la branche (client, dump, admin...) avec son my.ini (compte de gamp). ReadOnly : compte gamp_ro.
function Invoke-GampMariaDbTool {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)][string] $Tool, [string[]] $Arguments = @(), [switch] $ReadOnly)
    $all = @("--defaults-file=$($Paths.Ini)")
    if ($ReadOnly) { $all += "--user=$script:GampMariaDbRoUser", '--password=' }
    Invoke-GampNative $Paths.$Tool ($all + $Arguments) -Encoding ([Text.UTF8Encoding]::new($false))
}

function Test-GampMariaDbAlive {
    param([Parameter(Mandatory)] $Paths)
    (Invoke-GampMariaDbTool $Paths 'Admin' @('--connect-timeout=2', 'ping')).ExitCode -eq 0
}

# Dossier de données du serveur qui répond sur le port ; $null si aucun (ou s'il refuse le compte de gamp).
function Get-GampMariaDbServerDataDir {
    param([Parameter(Mandatory)] $Paths)
    $r = Invoke-GampMariaDbTool $Paths 'Client' @('--connect-timeout=2', '-N', '-B', '-e', 'SELECT @@datadir')
    if ($r.ExitCode -ne 0) { return $null }
    $r.Stdout.Trim().TrimEnd('\', '/')
}

function Test-GampMariaDbServing {
    param([Parameter(Mandatory)] $Paths)
    $dir = Get-GampMariaDbServerDataDir $Paths
    $dir -and [IO.Path]::GetFullPath($dir) -eq [IO.Path]::GetFullPath($Paths.Data)
}

function Assert-GampMariaDbPortFree {
    param([Parameter(Mandatory)] $Settings)
    $owner = Get-GampPortOwner $Settings.Port
    if ($owner) {
        throw (New-GampError port_in_use "Le port $($Settings.Port) est déjà utilisé par $($owner.name) (PID $($owner.pid), $($owner.path)). Arrêter ce programme (autre MariaDB ou MySQL ?) ou changer [mariadb] port." $owner)
    }
}

# Exécute Action avec le serveur de cette branche : déjà démarré (service ou console), ou lancé le temps de l'action
# puis arrêté proprement.
function Invoke-GampMariaDbServer {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings, [Parameter(Mandatory)][scriptblock] $Action, [int] $TimeoutSeconds = 60)
    if (Test-GampMariaDbServing $Paths) { return & $Action }
    Assert-GampMariaDbPortFree $Settings
    $p = Start-Process -FilePath $Paths.Server -ArgumentList "`"--defaults-file=$($Paths.Ini)`"" -WindowStyle Hidden -PassThru
    try {
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        while (-not (Test-GampMariaDbAlive $Paths)) {
            if ($p.HasExited) {
                throw (New-GampError error "MariaDB $($Paths.Branch) n'a pas démarré (code $($p.ExitCode))." ([ordered]@{ errorLog = Get-GampLogTail $Paths.ErrorLog }))
            }
            if ((Get-Date) -gt $deadline) { throw (New-GampError error "MariaDB $($Paths.Branch) ne répond pas après $TimeoutSeconds s." ([ordered]@{ errorLog = Get-GampLogTail $Paths.ErrorLog })) }
            Start-Sleep -Milliseconds 250
        }
        & $Action
    } finally {
        if (-not $p.HasExited) {
            [void] (Invoke-GampMariaDbTool $Paths 'Admin' @('shutdown'))
            if (-not $p.WaitForExit(60000)) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
        }
    }
}

# Service arrêté et aucun mariadbd de gamp en console ; renvoie $true si le service tournait (à relancer).
function Suspend-GampMariaDb {
    param([Parameter(Mandatory)] $Settings)
    $info = Get-GampMariaDbServiceInfo $Settings
    $was = $info.ours -and $info.state -eq 'running'
    if ($was) { Stop-Service -Name $Settings.Service -ErrorAction Stop -WarningAction SilentlyContinue }
    $left = @(Get-GampMariaDbProcess)
    if ($left.Count) {
        if ($was) { Start-Service -Name $Settings.Service -ErrorAction SilentlyContinue }
        throw (New-GampError error "MariaDB tourne hors service (gamp mariadb run ?), PID $(@($left.Id) -join ', ') : l'arrêter d'abord." ([ordered]@{ processes = @($left.Id) }))
    }
    $was
}

function Start-GampMariaDbService {
    param([Parameter(Mandatory)] $Settings)
    $info = Get-GampMariaDbServiceInfo $Settings
    Assert-GampMariaDbServiceOurs $info
    if ($info.state -eq 'running') { return 'already' }
    $active = Get-GampMariaDbActiveRequired $Settings
    Set-GampMariaDbCurrent $active.Paths.Dir
    Assert-GampMariaDbPortFree $Settings
    try { Start-Service -Name $Settings.Service -ErrorAction Stop -WarningAction SilentlyContinue }
    catch {
        throw (New-GampError error "Le service $($Settings.Service) n'a pas démarré : $($_.Exception.Message)" ([ordered]@{ errorLog = Get-GampLogTail $active.Paths.ErrorLog }))
    }
    'started'
}

function Stop-GampMariaDbService {
    param([Parameter(Mandatory)] $Settings)
    $info = Get-GampMariaDbServiceInfo $Settings
    if ($info.state -eq 'absent') { return 'absent' }
    Assert-GampMariaDbServiceOurs $info
    if ($info.state -eq 'stopped') { return 'already' }
    Stop-Service -Name $Settings.Service -ErrorAction Stop -WarningAction SilentlyContinue
    'stopped'
}

function Set-GampMariaDbCurrent {
    param([string] $Target)
    $base = Get-GampMariaDbBase
    if (Test-Path -LiteralPath $base) { Set-GampPhpCurrent (Join-Path $base 'current') $Target }
}

# ---------------------------------------------------------------------------------------------------------------
# Installation, branches
# ---------------------------------------------------------------------------------------------------------------

# Bases de l'utilisateur présentes dans un dossier de données (sous-dossiers hors bases système).
function Get-GampMariaDbDataDatabase {
    param([Parameter(Mandatory)][string] $Data)
    if (-not (Test-Path -LiteralPath $Data)) { return @() }
    @(Get-ChildItem -LiteralPath $Data -Directory | Where-Object { $_.Name -notin $script:GampMariaDbSystemDb -and -not $_.Name.StartsWith('#') } | ForEach-Object Name)
}

function ConvertTo-GampSqlString {
    param([AllowEmptyString()][string] $Value)
    "'" + $Value.Replace('\', '\\').Replace("'", "\'") + "'"
}

function ConvertTo-GampSqlName {
    param([Parameter(Mandatory)][string] $Name)
    '`' + $Name.Replace('`', '``') + '`'
}

# Lance mariadb-upgrade (serveur démarré) ; sans effet si les tables système sont déjà à jour.
function Invoke-GampMariaDbUpgrade {
    param([Parameter(Mandatory)] $Paths)
    $r = Invoke-GampMariaDbTool $Paths 'Upgrade'
    if ($r.ExitCode -ne 0) { throw (New-GampError error "mariadb-upgrade a échoué : $(($r.Stdout + $r.Stderr).Trim())") }
}

# Installe une branche (base neuve) ou la met à jour (binaires remplacés, data/ gardé, mariadb-upgrade).
function Install-GampMariaDb {
    param([string] $Version, [switch] $Force, [switch] $Interactive)
    $settings = Get-GampMariaDbSetting
    $rel = Resolve-GampRelease 'mariadb' $(if ($Version) { $Version } else { 'lts' })
    $paths = Get-GampMariaDbPath $rel.branch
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
    $new = Join-Path $paths.Base ".mariadb-$($rel.branch).new"
    if (Test-Path -LiteralPath $new) { Remove-Item -LiteralPath $new -Recurse -Force }
    Expand-GampZip $zip.path $new -SubFolder ([IO.Path]::GetFileNameWithoutExtension($rel.fileName))
    $check = Invoke-GampNative (Join-Path $new 'bin\mariadbd.exe') @('--version')
    if (Test-GampMissingDllExit $check.ExitCode) {
        Remove-Item -LiteralPath $new -Recurse -Force
        throw (New-GampError vcredist_required 'MariaDB ne démarre pas : runtime Microsoft Visual C++ absent ou trop ancien. Installer avec : gamp vcredist install')
    }
    Write-GampComponentMarker $new ([ordered]@{
            component   = 'mariadb'
            version     = $rel.version
            branch      = $rel.branch
            file        = $rel.fileName
            installedAt = (Get-Date).ToString('s')
        })

    if (-not $previous) { $databases = Initialize-GampMariaDbBranch $paths $settings $new }
    else { $databases = Update-GampMariaDbBranch $paths $settings $new }

    $active = Get-GampMariaDbActive $settings
    Set-GampMariaDbCurrent $(if ($active) { $active.Paths.Dir })
    [ordered]@{
        action    = if (-not $previous) { 'installed' } elseif ($previous -eq $rel.version) { 'reinstalled' } else { 'upgraded' }
        branch    = $rel.branch
        version   = $rel.version
        previous  = $previous
        path      = $paths.Dir
        active    = if ($active) { $active.Paths.Branch } else { $null }
        databases = @($databases)
        service   = (Get-GampMariaDbServiceInfo $settings).state
    }
}

# Base neuve : mariadb-install-db (mot de passe de [mariadb] password), my.ini de gamp, compte gamp_ro, base test retirée.
function Initialize-GampMariaDbBranch {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings, [Parameter(Mandatory)][string] $New)
    Move-Item -LiteralPath $New -Destination $Paths.Dir
    try {
        $installArgs = @("--datadir=$($Paths.Data)", '--silent')
        if ($Settings.Password -ne '') { $installArgs += "--password=$($Settings.Password)" }
        $r = Invoke-GampNative $Paths.InstallDb $installArgs
        if ($r.ExitCode -ne 0) { throw (New-GampError error "mariadb-install-db a échoué : $(($r.Stdout + $r.Stderr).Trim())") }
        # my.ini écrit par mariadb-install-db dans data/ : remplacé par celui de gamp (dossier de la branche)
        Remove-Item -LiteralPath (Join-Path $Paths.Data 'my.ini') -Force -ErrorAction SilentlyContinue
        if ($Settings.User -ne 'root') { Add-GampWarning "Base neuve : le compte d'administration est root (mot de passe de [mariadb] password), pas $($Settings.User)." }
        $rootSettings = [pscustomobject]@{ Default = $Settings.Default; Port = $Settings.Port; Service = $Settings.Service; User = 'root'; Password = $Settings.Password }
        [void] (Update-GampMariaDbIni $Paths $rootSettings)
        $ro = $script:GampMariaDbRoUser
        Invoke-GampMariaDbServer $Paths $Settings {
            [void] (Invoke-GampMariaDbQuery $Paths "CREATE USER IF NOT EXISTS '$ro'@'localhost'; GRANT SELECT, SHOW VIEW ON *.* TO '$ro'@'localhost'; DROP DATABASE IF EXISTS test;")
        }
        [void] (Update-GampMariaDbIni $Paths $Settings)
    } catch {
        Remove-Item -LiteralPath $Paths.Dir -Recurse -Force -ErrorAction SilentlyContinue
        throw
    }
    @()
}

# Mise à jour de correctif : serveur arrêté, binaires remplacés, data/ repris, mariadb-upgrade ; retour arrière si échec.
function Update-GampMariaDbBranch {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)] $Settings, [Parameter(Mandatory)][string] $New)
    $active = Get-GampMariaDbActive $Settings
    $isActive = $active -and $active.Paths.Branch -eq $Paths.Branch
    $wasRunning = if ($isActive) { Suspend-GampMariaDb $Settings } else { $false }
    if (@(Get-GampMariaDbProcess | Where-Object { $_.Path -and $_.Path.StartsWith($Paths.Dir + '\', [StringComparison]::OrdinalIgnoreCase) }).Count) {
        Remove-Item -LiteralPath $New -Recurse -Force
        throw (New-GampError error "MariaDB $($Paths.Branch) tourne (gamp mariadb run ?) : l'arrêter avant la mise à jour.")
    }
    # data/ et les données mises de côté par une migration (data.avant-migration-*) suivent la nouvelle version
    $kept = @(Get-ChildItem -LiteralPath $Paths.Dir -Directory | Where-Object Name -Match '^data(\..+)?$' | ForEach-Object Name)
    foreach ($k in $kept) { Move-Item -LiteralPath (Join-Path $Paths.Dir $k) -Destination (Join-Path $New $k) }
    try { $switch = Switch-GampComponentDir $Paths.Dir $New }
    catch {
        foreach ($k in $kept) { if (Test-Path -LiteralPath (Join-Path $New $k)) { Move-Item -LiteralPath (Join-Path $New $k) -Destination (Join-Path $Paths.Dir $k) } }
        if ($wasRunning) { Start-Service -Name $Settings.Service -ErrorAction SilentlyContinue }
        throw
    }
    try {
        [void] (Update-GampMariaDbIni $Paths $Settings)
        Invoke-GampMariaDbServer $Paths $Settings { Invoke-GampMariaDbUpgrade $Paths }
    } catch {
        foreach ($k in $kept) { if (Test-Path -LiteralPath (Join-Path $Paths.Dir $k)) { Move-Item -LiteralPath (Join-Path $Paths.Dir $k) -Destination (Join-Path $switch.Old $k) } }
        Undo-GampComponentSwitch $switch
        if ($wasRunning) { Start-Service -Name $Settings.Service -ErrorAction SilentlyContinue }
        throw
    }
    Complete-GampComponentSwitch $switch
    if ($wasRunning) { [void] (Start-GampMariaDbService $Settings) }
    @(Get-GampMariaDbDataDatabase $Paths.Data)
}

# Change la branche active ; Migrate copie les données de l'ancienne branche active (plus ancienne) puis mariadb-upgrade.
function Set-GampMariaDbDefault {
    param([Parameter(Mandatory)][string] $Branch, [switch] $Migrate, [switch] $Force)
    $settings = Get-GampMariaDbSetting
    $target = if ($Branch -eq 'latest') { @(Get-GampMariaDbInstalled)[-1] } else { Get-GampMariaDbRequired $Branch }
    if (-not $target) { throw (New-GampError not_found 'MariaDB n''est pas installé par gamp : gamp mariadb install') }
    $source = Get-GampMariaDbActive $settings
    $migrated = @()
    $wasRunning = Suspend-GampMariaDb $settings
    try {
        if ($Migrate) {
            if (-not $source -or $source.Paths.Branch -eq $target.Paths.Branch) { throw (New-GampError invalid_argument "--migrate : MariaDB $($target.Paths.Branch) est déjà la branche active, rien à copier.") }
            if ((ConvertTo-GampVersionKey $target.Paths.Branch) -lt (ConvertTo-GampVersionKey $source.Paths.Branch)) {
                throw (New-GampError invalid_argument "--migrate : passer de $($source.Paths.Branch) à $($target.Paths.Branch), plus ancienne, n'est pas possible (format des données). Sauvegarder (gamp backup) puis restaurer dans $($target.Paths.Branch).")
            }
            $existing = @(Get-GampMariaDbDataDatabase $target.Paths.Data)
            if ($existing.Count -and -not $Force) {
                throw (New-GampError error "MariaDB $($target.Paths.Branch) a déjà des bases ($($existing -join ', ')) : --force pour les remplacer par celles de $($source.Paths.Branch) (elles restent dans data.avant-migration-<date>).")
            }
            $migrated = Copy-GampMariaDbData $source.Paths $target.Paths $settings -Keep:([bool] $existing.Count)
        }
        [void] (Initialize-GampUserIni)
        $ini = (Get-GampPath).UserIni
        $lines = [System.Collections.Generic.List[string]]::new([string[]] (Read-GampTextLine $ini))
        [void] (Set-GampIniValue $lines @('mariadb') 'default' $Branch)
        Write-GampTextLine $ini $lines.ToArray()
        $settings = Get-GampMariaDbSetting
        [void] (Update-GampMariaDbIni $target.Paths $settings)
        Set-GampMariaDbCurrent $target.Paths.Dir
    } finally {
        if ($wasRunning) { [void] (Start-GampMariaDbService $settings) }
    }
    [ordered]@{ setting = $Branch; active = $target.Paths.Branch; migrated = $migrated; service = (Get-GampMariaDbServiceInfo $settings).state }
}

# Copie data/ d'une branche vers une autre (serveurs arrêtés) puis mariadb-upgrade ; les données de la cible
# sont mises de côté (Keep) ou supprimées (base neuve), et remises en place si la mise à niveau échoue.
function Copy-GampMariaDbData {
    param([Parameter(Mandatory)] $From, [Parameter(Mandatory)] $To, [Parameter(Mandatory)] $Settings, [switch] $Keep)
    $aside = "$($To.Data).avant-migration-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    if (Test-Path -LiteralPath $To.Data) { Move-Item -LiteralPath $To.Data -Destination $aside }
    try {
        Copy-Item -LiteralPath $From.Data -Destination $To.Data -Recurse
        [void] (Update-GampMariaDbIni $To $Settings)
        Invoke-GampMariaDbServer $To $Settings { Invoke-GampMariaDbUpgrade $To }
    } catch {
        Remove-Item -LiteralPath $To.Data -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $aside) { Move-Item -LiteralPath $aside -Destination $To.Data }
        throw
    }
    if (-not $Keep -and (Test-Path -LiteralPath $aside)) { Remove-Item -LiteralPath $aside -Recurse -Force }
    @(Get-GampMariaDbDataDatabase $To.Data)
}

function Remove-GampMariaDb {
    param([Parameter(Mandatory)][string] $Branch, [switch] $Force)
    $i = Get-GampMariaDbRequired $Branch
    $settings = Get-GampMariaDbSetting
    $active = Get-GampMariaDbActive $settings
    if ($active -and $active.Paths.Branch -eq $Branch -and @(Get-GampMariaDbInstalled).Count -gt 1) {
        throw (New-GampError error "MariaDB $Branch est la branche active : gamp mariadb use <autre branche> d'abord.")
    }
    $databases = @(Get-GampMariaDbDataDatabase $i.Paths.Data)
    if ($databases.Count -and -not $Force) {
        throw (New-GampError error "MariaDB $Branch contient des bases ($($databases -join ', ')) : gamp backup puis --force pour supprimer la branche et ses données." ([ordered]@{ databases = $databases }))
    }
    if ($active -and $active.Paths.Branch -eq $Branch) {
        $info = Get-GampMariaDbServiceInfo $settings
        if ($info.ours -and $info.state -ne 'stopped') { Stop-Service -Name $settings.Service -ErrorAction Stop -WarningAction SilentlyContinue }
    }
    if (@(Get-GampMariaDbProcess | Where-Object { $_.Path -and $_.Path.StartsWith($i.Paths.Dir + '\', [StringComparison]::OrdinalIgnoreCase) }).Count) {
        throw (New-GampError error "MariaDB $Branch tourne (gamp mariadb run ?) : l'arrêter d'abord.")
    }
    Remove-Item -LiteralPath $i.Paths.Dir -Recurse -Force
    $next = Get-GampMariaDbActive (Get-GampMariaDbSetting)
    Set-GampMariaDbCurrent $(if ($next) { $next.Paths.Dir })
    [ordered]@{ branch = $Branch; removed = $true; databases = $databases; active = if ($next) { $next.Paths.Branch } else { $null } }
}

# Change le mot de passe du compte de gamp (tous ses hôtes : localhost, 127.0.0.1, ::1...) puis gamp.ini et my.ini.
function Set-GampMariaDbPassword {
    param([Parameter(Mandatory)][AllowEmptyString()][string] $Password)
    $settings = Get-GampMariaDbSetting
    $active = Get-GampMariaDbActiveRequired $settings
    Assert-GampMariaDbRunning $active.Paths
    $user = ConvertTo-GampSqlString $settings.User
    $hosts = @((Invoke-GampMariaDbQuery $active.Paths "SELECT Host FROM mysql.user WHERE User = $user").results[0].rows | ForEach-Object { $_['Host'] })
    if (-not $hosts.Count) { throw (New-GampError not_found "Compte $($settings.User) introuvable dans MariaDB $($active.Paths.Branch).") }
    # SET PASSWORD garde les autres modes de connexion du compte (gssapi des administrateurs Windows)
    $sql = ($hosts | ForEach-Object { "SET PASSWORD FOR $user@$(ConvertTo-GampSqlString $_) = PASSWORD($(ConvertTo-GampSqlString $Password));" }) -join ' '
    [void] (Invoke-GampMariaDbQuery $active.Paths $sql)
    [void] (Initialize-GampUserIni)
    $ini = (Get-GampPath).UserIni
    $lines = [System.Collections.Generic.List[string]]::new([string[]] (Read-GampTextLine $ini))
    [void] (Set-GampIniValue $lines @('mariadb') 'password' $Password)
    Write-GampTextLine $ini $lines.ToArray()
    [void] (Update-GampMariaDbIni $active.Paths)
    [ordered]@{ user = $settings.User; hosts = $hosts; branch = $active.Paths.Branch }
}

# Régénère le my.ini d'une branche (ou de toutes) ; le service est redémarré s'il tourne.
function Update-GampMariaDbConfig {
    param([string] $Branch, [switch] $NoRestart)
    $targets = if ($Branch) { @(Get-GampMariaDbRequired $Branch) } else { @(Get-GampMariaDbInstalled) }
    if (-not $targets.Count) { throw (New-GampError not_found 'MariaDB n''est pas installé par gamp : gamp mariadb install') }
    $config = Get-GampConfig
    $settings = Get-GampMariaDbSetting $config
    $results = foreach ($t in $targets) { Update-GampMariaDbIni $t.Paths $settings $config }
    $info = Get-GampMariaDbServiceInfo $settings
    $restarted = $false
    if ($info.ours -and $info.state -eq 'running' -and -not $NoRestart) {
        Restart-Service -Name $settings.Service -ErrorAction Stop -WarningAction SilentlyContinue
        $restarted = $true
    }
    [ordered]@{ branches = @($results); restarted = $restarted }
}

# ---------------------------------------------------------------------------------------------------------------
# SQL
# ---------------------------------------------------------------------------------------------------------------

function Assert-GampMariaDbRunning {
    param([Parameter(Mandatory)] $Paths)
    if (-not (Test-GampMariaDbAlive $Paths)) { throw (New-GampError error "MariaDB n'est pas démarré : gamp mariadb start (ou gamp mariadb run).") }
}

# Sortie --xml du client (un document par requête qui renvoie des lignes) -> @{ statement; columns; rows }.
# Valeurs en texte, NULL -> $null.
function ConvertFrom-GampMariaDbXml {
    param([AllowEmptyString()][string] $Text)
    $docs = @($Text -split '<\?xml version="1\.0"\?>' | Where-Object { $_.Trim() })
    foreach ($d in $docs) {
        $set = ([xml] $d.Trim()).DocumentElement
        if (-not $set -or $set.LocalName -ne 'resultset') { continue }
        $columns = [System.Collections.Generic.List[string]]::new()
        $rows = foreach ($row in @($set.SelectNodes('row'))) {
            $o = [ordered]@{}
            foreach ($f in @($row.SelectNodes('field'))) {
                $name = $f.GetAttribute('name')
                if (-not $columns.Contains($name)) { $columns.Add($name) }
                $o[$name] = if ($f.GetAttribute('nil', 'http://www.w3.org/2001/XMLSchema-instance') -eq 'true') { $null } else { $f.InnerText }
            }
            $o
        }
        [ordered]@{ statement = $set.GetAttribute('statement').Trim(); columns = $columns.ToArray(); rows = @($rows) }
    }
}

# Exécute du SQL avec le compte de gamp (ou gamp_ro) ; renvoie @{ results = résultats des requêtes qui renvoient des lignes }.
function Invoke-GampMariaDbQuery {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)][string] $Sql, [string] $Database, [switch] $ReadOnly)
    $a = @('--xml', '-e', $Sql)
    if ($Database) { $a += "--database=$Database" }
    $r = Invoke-GampMariaDbTool $Paths 'Client' $a -ReadOnly:$ReadOnly
    if ($r.ExitCode -ne 0) {
        $msg = ($r.Stderr -split "`r?`n" | Where-Object { $_ -match '^ERROR' } | Select-Object -First 1)
        if (-not $msg) { $msg = $r.Stderr.Trim() }
        throw (New-GampError sql_error "Requête refusée : $msg" ([ordered]@{ output = $r.Stderr.Trim() }))
    }
    [ordered]@{ results = @(ConvertFrom-GampMariaDbXml $r.Stdout) }
}

function Assert-GampMariaDbName {
    param([Parameter(Mandatory)][string] $Name)
    if ($Name -notmatch '^[A-Za-z0-9_$-]{1,64}$') { throw (New-GampError invalid_argument "Nom de base invalide : '$Name' (lettres, chiffres, _ $ -, 64 caractères au plus).") }
    if ($Name.ToLowerInvariant() -in $script:GampMariaDbSystemDb) { throw (New-GampError invalid_argument "$Name est une base système de MariaDB.") }
}

# Bases de l'utilisateur : nom, interclassement, tables, taille (octets).
function Get-GampMariaDbDatabase {
    param([Parameter(Mandatory)] $Paths)
    $system = ($script:GampMariaDbSystemDb | ForEach-Object { "'$_'" }) -join ', '
    $sql = "SELECT s.SCHEMA_NAME AS name, s.DEFAULT_COLLATION_NAME AS collation, COUNT(t.TABLE_NAME) AS tables, COALESCE(SUM(t.DATA_LENGTH + t.INDEX_LENGTH), 0) AS size " +
    "FROM information_schema.SCHEMATA s LEFT JOIN information_schema.TABLES t ON t.TABLE_SCHEMA = s.SCHEMA_NAME " +
    "WHERE s.SCHEMA_NAME NOT IN ($system) GROUP BY s.SCHEMA_NAME, s.DEFAULT_COLLATION_NAME ORDER BY s.SCHEMA_NAME"
    @((Invoke-GampMariaDbQuery $Paths $sql).results[0].rows | ForEach-Object {
            [ordered]@{ name = $_['name']; collation = $_['collation']; tables = [int] $_['tables']; size = [long] $_['size'] }
        })
}
