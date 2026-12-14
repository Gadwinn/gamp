# Sauvegardes MariaDB (gamp backup / gamp restore) : un dossier par jour, gardé [backup] keep_days jours.
#
#   <dossier>/mariadb/<aaaa-mm-jj>/<base>.sql        une base (mariadb-dump --databases : recrée la base)
#   <dossier>/mariadb/<aaaa-mm-jj>/_users.sql        comptes et droits (CREATE USER IF NOT EXISTS, GRANT)
#   <dossier>/mariadb/<aaaa-mm-jj>/gamp-backup.json  sauvegarde terminée : date, version, bases
#
# Relancée le même jour, une sauvegarde remplace celle du jour. Seuls les dossiers datés sont supprimés par la rotation.

$script:GampBackupManifest = 'gamp-backup.json'
$script:GampBackupUsersFile = '_users.sql'

function Get-GampBackupSetting {
    param($Config)
    if (-not $Config) { $Config = Get-GampConfig }
    $dir = Get-GampSetting 'backup' 'dir' 'dumps' -Config $Config
    if (-not [IO.Path]::IsPathRooted($dir)) { $dir = Join-Path (Get-GampPath).Root $dir }
    [pscustomobject]@{
        Dir      = [IO.Path]::GetFullPath($dir)
        KeepDays = Get-GampIntSetting 'backup' 'keep_days' 7 -Config $Config
    }
}

# Durée du type 30m, 24h, 7d -> TimeSpan
function ConvertTo-GampDuration {
    param([Parameter(Mandatory)][string] $Value)
    if ($Value -notmatch '^(\d+)\s*([smhd])$') { throw (New-GampError invalid_argument "Durée invalide : '$Value' (exemples : 30m, 24h, 7d).") }
    $n = [int] $Matches[1]
    switch ($Matches[2]) { 's' { [timespan]::FromSeconds($n) } 'm' { [timespan]::FromMinutes($n) } 'h' { [timespan]::FromHours($n) } 'd' { [timespan]::FromDays($n) } }
}

# Sauvegardes terminées (dossiers datés avec manifeste), de la plus récente à la plus ancienne.
function Get-GampMariaDbBackup {
    param([Parameter(Mandatory)][string] $Dir)
    $root = Join-Path $Dir 'mariadb'
    if (-not (Test-Path -LiteralPath $root)) { return @() }
    $list = foreach ($d in Get-ChildItem -LiteralPath $root -Directory) {
        if ($d.Name -notmatch '^\d{4}-\d{2}-\d{2}$') { continue }
        $file = Join-Path $d.FullName $script:GampBackupManifest
        if (-not (Test-Path -LiteralPath $file)) { continue }
        try { $m = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable } catch { continue }
        [pscustomobject]@{ Date = $d.Name; Dir = $d.FullName; Manifest = $m; Time = [datetime] $m['time'] }
    }
    @($list | Sort-Object Date -Descending)
}

# Dossiers datés plus anciens que KeepDays jours (le jour même compte) : à supprimer par la rotation.
function Get-GampBackupExpired {
    param([Parameter(Mandatory)][string[]] $Names, [Parameter(Mandatory)][int] $KeepDays, [datetime] $Today = (Get-Date).Date)
    $limit = $Today.AddDays(-($KeepDays - 1))
    @($Names | Where-Object {
            $d = [datetime]::MinValue
            $_ -match '^\d{4}-\d{2}-\d{2}$' -and [datetime]::TryParseExact($_, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref] $d) -and $d -lt $limit
        })
}

# Une base vers un fichier .sql (écrit à côté puis renommé : jamais de fichier à moitié écrit sous le nom final).
function Export-GampMariaDbDatabase {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)][string] $Database, [Parameter(Mandatory)][string] $File)
    $tmp = "$File.tmp"
    $r = Invoke-GampMariaDbTool $Paths 'Dump' @('--single-transaction', '--routines', '--triggers', '--events', '--hex-blob', "--result-file=$tmp", '--databases', $Database)
    if ($r.ExitCode -ne 0) {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        throw (New-GampError error "Sauvegarde de $Database refusée : $($r.Stderr.Trim())")
    }
    Move-Item -LiteralPath $tmp -Destination $File -Force
    (Get-Item -LiteralPath $File).Length
}

# Sauvegarde les bases (toutes par défaut) et les comptes. MaxAge : rien à faire si une sauvegarde complète est plus récente.
# Serveur arrêté : démarré le temps de la sauvegarde.
function Backup-GampMariaDb {
    param([string[]] $Database = @(), [string] $MaxAge)
    $settings = Get-GampMariaDbSetting
    $active = Get-GampMariaDbActiveRequired $settings
    $backup = Get-GampBackupSetting
    if ($MaxAge) {
        $age = ConvertTo-GampDuration $MaxAge
        $last = Get-GampMariaDbBackup $backup.Dir | Where-Object { -not $_.Manifest['partial'] } | Select-Object -First 1
        if ($last -and ((Get-Date) - $last.Time) -lt $age) {
            return [ordered]@{ skipped = $true; last = $last.Dir; time = $last.Time.ToString('s') }
        }
    }
    $paths = $active.Paths
    $day = Join-Path $backup.Dir "mariadb\$((Get-Date).ToString('yyyy-MM-dd'))"
    $result = Invoke-GampMariaDbServer $paths $settings {
        $all = @(Get-GampMariaDbDatabase $paths | ForEach-Object { $_.name })
        $missing = @($Database | Where-Object { $_ -notin $all })
        if ($missing.Count) { throw (New-GampError not_found "Base introuvable : $($missing -join ', ')" ([ordered]@{ databases = $all })) }
        $targets = if ($Database.Count) { $Database } else { $all }
        if (-not (Test-Path -LiteralPath $day)) { New-Item -ItemType Directory -Path $day -Force | Out-Null }
        $manifestFile = Join-Path $day $script:GampBackupManifest
        $previous = if (Test-Path -LiteralPath $manifestFile) { try { Get-Content -LiteralPath $manifestFile -Raw | ConvertFrom-Json -AsHashtable } catch { $null } }
        Remove-Item -LiteralPath $manifestFile -Force -ErrorAction SilentlyContinue
        $files = [ordered]@{}
        foreach ($db in $targets) { $files[$db] = Export-GampMariaDbDatabase $paths $db (Join-Path $day "$db.sql") }
        $usersFile = Join-Path $day $script:GampBackupUsersFile
        $r = Invoke-GampMariaDbTool $paths 'Dump' @('--system=users', '--insert-ignore', "--result-file=$usersFile.tmp")
        if ($r.ExitCode -ne 0) { throw (New-GampError error "Sauvegarde des comptes refusée : $($r.Stderr.Trim())") }
        Move-Item -LiteralPath "$usersFile.tmp" -Destination $usersFile -Force
        $version = (Invoke-GampMariaDbQuery $paths 'SELECT VERSION() AS v').results[0].rows[0]['v']
        [pscustomobject]@{ Files = $files; Version = $version; Partial = [bool] $Database.Count; Previous = $previous }
    }
    $previousManifest = $result.Previous
    $manifest = [ordered]@{
        time      = (Get-Date).ToString('s')
        branch    = $paths.Branch
        version   = $result.Version
        partial   = $result.Partial
        databases = @($result.Files.Keys)
    }
    # Une sauvegarde partielle après une complète du même jour : le dossier reste complet (seules ses bases sont réécrites)
    if ($result.Partial -and $previousManifest -and -not $previousManifest['partial']) {
        $manifest.partial = $false
        $manifest.databases = @(@($previousManifest['databases']) + @($result.Files.Keys) | Select-Object -Unique)
    }
    [IO.File]::WriteAllText((Join-Path $day $script:GampBackupManifest), (ConvertTo-Json $manifest -Depth 4), [Text.UTF8Encoding]::new($false))
    $removed = @()
    $root = Join-Path $backup.Dir 'mariadb'
    foreach ($name in (Get-GampBackupExpired @(Get-ChildItem -LiteralPath $root -Directory | ForEach-Object Name) $backup.KeepDays)) {
        Remove-Item -LiteralPath (Join-Path $root $name) -Recurse -Force
        $removed += $name
    }
    [ordered]@{
        skipped   = $false
        dir       = $day
        branch    = $paths.Branch
        version   = $result.Version
        databases = $result.Files
        removed   = $removed
        keepDays  = $backup.KeepDays
    }
}

# Fichier de sauvegarde d'une base (ou des comptes) : celui du jour Date, sinon le plus récent.
function Find-GampMariaDbBackupFile {
    param([Parameter(Mandatory)][string] $Name, [string] $Date)
    $backup = Get-GampBackupSetting
    $file = if ($Name -eq $script:GampBackupUsersFile) { $Name } else { "$Name.sql" }
    $candidates = @(Get-GampMariaDbBackup $backup.Dir | Where-Object { (-not $Date -or $_.Date -eq $Date) -and (Test-Path -LiteralPath (Join-Path $_.Dir $file)) })
    if (-not $candidates.Count) {
        $available = @(Get-GampMariaDbBackup $backup.Dir | ForEach-Object Date)
        throw (New-GampError not_found "Aucune sauvegarde de $Name$(if ($Date) { " le $Date" }) dans $(Join-Path $backup.Dir 'mariadb')." ([ordered]@{ dates = $available }))
    }
    Join-Path $candidates[0].Dir $file
}

# Importe un fichier .sql dans le serveur (client mariadb, commande source). Database : base courante au départ
# (pour un fichier sans CREATE DATABASE / USE).
function Import-GampMariaDbFile {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)][string] $File, [string] $Database)
    $a = @('-e', "source $(ConvertTo-GampSlashPath $File)")
    if ($Database) { $a += "--database=$Database" }
    $r = Invoke-GampMariaDbTool $Paths 'Client' $a
    if ($r.ExitCode -ne 0) { throw (New-GampError sql_error "Import de $File interrompu : $($r.Stderr.Trim())" ([ordered]@{ file = $File })) }
}

# Avant une opération destructive : copie de la base dans le dossier du jour (<base>.<heure>.avant-<action>.sql).
function Save-GampMariaDbSafetyCopy {
    param([Parameter(Mandatory)] $Paths, [Parameter(Mandatory)][string] $Database, [Parameter(Mandatory)][string] $Action)
    $backup = Get-GampBackupSetting
    $day = Join-Path $backup.Dir "mariadb\$((Get-Date).ToString('yyyy-MM-dd'))"
    if (-not (Test-Path -LiteralPath $day)) { New-Item -ItemType Directory -Path $day -Force | Out-Null }
    $file = Join-Path $day "$Database.$((Get-Date).ToString('HHmmss')).avant-$Action.sql"
    [void] (Export-GampMariaDbDatabase $Paths $Database $file)
    $file
}

# Restaure une base (ou les comptes) depuis la sauvegarde la plus récente, celle d'un jour, ou un fichier.
# Base existante : remplacée seulement avec Force, après une copie de sécurité.
function Restore-GampMariaDb {
    param([string] $Database, [string] $Date, [string] $File, [switch] $Users, [switch] $Force)
    $settings = Get-GampMariaDbSetting
    $active = Get-GampMariaDbActiveRequired $settings
    $paths = $active.Paths
    Assert-GampMariaDbRunning $paths
    if ($Users) {
        $source = if ($File) { $File } else { Find-GampMariaDbBackupFile $script:GampBackupUsersFile $Date }
        Import-GampMariaDbFile $paths $source
        return [ordered]@{ users = $true; file = $source }
    }
    if (-not $Database) { throw (New-GampError missing_argument 'Argument manquant : nom de la base (ou --users).') }
    Assert-GampMariaDbName $Database
    $source = if ($File) { $File } else { Find-GampMariaDbBackupFile $Database $Date }
    if (-not (Test-Path -LiteralPath $source)) { throw (New-GampError not_found "Fichier introuvable : $source") }
    $exists = @(Get-GampMariaDbDatabase $paths | Where-Object { $_.name -eq $Database }).Count -gt 0
    $safety = $null
    if ($exists) {
        if (-not $Force) { throw (New-GampError error "La base $Database existe : --force pour la remplacer (une copie est faite avant)." ([ordered]@{ database = $Database })) }
        $safety = Save-GampMariaDbSafetyCopy $paths $Database 'restauration'
        [void] (Invoke-GampMariaDbQuery $paths "DROP DATABASE $(ConvertTo-GampSqlName $Database)")
    }
    # Sauvegarde de gamp : le fichier recrée la base avec son jeu de caractères ; autre fichier : base créée ici
    $recreates = [bool] (Get-Content -LiteralPath $source -TotalCount 60 | Select-String -SimpleMatch 'CREATE DATABASE' -Quiet)
    if (-not $recreates) { [void] (Invoke-GampMariaDbQuery $paths "CREATE DATABASE IF NOT EXISTS $(ConvertTo-GampSqlName $Database)") }
    Import-GampMariaDbFile $paths $source $(if (-not $recreates) { $Database })
    [ordered]@{ database = $Database; file = $source; replaced = $exists; safetyCopy = $safety }
}
