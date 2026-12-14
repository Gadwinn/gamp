# Commandes MariaDB : branches et service (mariadb), bases et SQL (db), sauvegardes (backup, restore).

function Format-GampSize {
    param([long] $Bytes)
    if ($Bytes -ge 1GB) { '{0:N1} Go' -f ($Bytes / 1GB) } elseif ($Bytes -ge 1MB) { '{0:N1} Mo' -f ($Bytes / 1MB) } else { '{0:N0} Ko' -f [math]::Ceiling($Bytes / 1KB) }
}

function Format-GampSqlResult {
    param($Data)
    foreach ($r in @($Data.results)) {
        if (-not @($r.rows).Count) { "(aucune ligne) $($r.statement)"; continue }
        $rows = foreach ($row in @($r.rows)) {
            $o = [ordered]@{}
            foreach ($k in $row.Keys) { $o[$k] = if ($null -eq $row[$k]) { 'NULL' } else { $row[$k] } }
            [pscustomobject] $o
        }
        ($rows | Format-Table -Property $r.columns -AutoSize | Out-String -Width 4096).Trim("`r", "`n")
    }
    if (-not @($Data.results).Count) { 'OK' }
}

Register-GampCommand -Name 'mariadb status' -ReadOnly `
    -Summary 'État de MariaDB : branche active, service, port' `
    -Handler {
        param($p, $ctx)
        $settings = Get-GampMariaDbSetting
        $active = Get-GampMariaDbActive $settings
        $info = [ordered]@{
            installed = [bool] $active
            branch    = $null
            version   = $null
            service   = Get-GampMariaDbServiceInfo $settings
            running   = $false
            processes = @(Get-GampMariaDbProcess $settings).Count
            port      = $settings.Port
            portOwner = Get-GampPortOwner $settings.Port
            user      = $settings.User
        }
        if ($active) {
            $info.branch = $active.Paths.Branch
            $info.version = $active.Marker['version']
            $info.running = Test-GampMariaDbServing $active.Paths
        }
        $info
    } `
    -Format {
        param($d)
        if (-not $d.installed) { return 'MariaDB n''est pas installé : gamp mariadb install' }
        $state = if ($d.running) { "démarré, port $($d.port)" } elseif ($d.portOwner) { "arrêté (port $($d.port) pris par $($d.portOwner.name))" } else { 'arrêté' }
        "MariaDB $($d.version) ($($d.branch)) : $state ; service $($d.service.name) : $($d.service.state)"
    }

Register-GampCommand -Name 'mariadb list' -ReadOnly `
    -Summary 'Branches de MariaDB installées et branche active' `
    -Handler {
        param($p, $ctx)
        $active = Get-GampMariaDbActive
        $branches = @(Get-GampMariaDbInstalled | ForEach-Object {
                [ordered]@{
                    branch    = $_.Paths.Branch
                    version   = $_.Marker['version']
                    active    = [bool] ($active -and $active.Paths.Branch -eq $_.Paths.Branch)
                    databases = @(Get-GampMariaDbDataDatabase $_.Paths.Data)
                    path      = $_.Paths.Dir
                }
            })
        [ordered]@{ active = if ($active) { $active.Paths.Branch } else { $null }; branches = $branches }
    } `
    -Format {
        param($d)
        if (-not $d.branches.Count) { return 'Aucune branche de MariaDB installée : gamp mariadb install' }
        foreach ($b in $d.branches) { "$(if ($b.active) { '*' } else { ' ' }) $($b.branch)  $($b.version)  $(@($b.databases).Count) base(s)" }
    }

Register-GampCommand -Name 'mariadb install' `
    -Summary 'Installe une branche de MariaDB ou la met à jour (dernier correctif)' `
    -Description 'Base neuve : compte root avec le mot de passe de [mariadb] password (root par défaut), compte gamp_ro en lecture seule. Mise à jour d''une branche installée : MariaDB arrêté le temps de l''échange, binaires remplacés, données et réglages gardés, mariadb-upgrade ; retour à l''ancienne version en cas d''échec.' `
    -Parameters @(
        @{ Name = 'version'; Positional = $true; Description = 'lts (défaut), latest, une branche (11.8) ou une version' }
        @{ Name = 'force'; Type = 'switch'; Description = 'Réinstalle les binaires même si la version est déjà en place (données gardées)' }
    ) `
    -Examples @('gamp mariadb install', 'gamp mariadb install 11.8') `
    -Handler {
        param($p, $ctx)
        Install-GampMariaDb -Version $(if ($p.Contains('version')) { $p.version }) -Force:([bool] $p['force']) -Interactive:(Test-GampInteractive $ctx.Globals)
    } `
    -Format {
        param($d)
        switch ($d.action) {
            'unchanged' { "MariaDB $($d.version) est déjà à jour ($($d.path))." }
            'upgraded' { "MariaDB mis à jour : $($d.previous) -> $($d.version)." }
            'reinstalled' { "MariaDB $($d.version) réinstallé (données gardées)." }
            default { "MariaDB $($d.version) installé dans $($d.path) (compte root, mot de passe de [mariadb] password)." }
        }
        if ($d.Contains('active') -and $d.active -and $d.active -ne $d.branch) { "Branche active : $($d.active) (gamp mariadb use $($d.branch) pour changer)." }
        if ($d.Contains('service') -and $d.service -eq 'absent') { 'Démarrer : gamp mariadb service install (une fois, admin) puis gamp mariadb start ; ou gamp mariadb run' }
    }

Register-GampCommand -Name 'mariadb use' `
    -Summary 'Change la branche active de MariaDB' `
    -Description 'Une seule branche active (même port). --migrate copie les données de la branche active vers la nouvelle (plus récente) puis lance mariadb-upgrade ; l''ancienne branche et ses données restent intactes.' `
    -Parameters @(
        @{ Name = 'branch'; Positional = $true; Required = $true; Choices = { @(Get-GampMariaDbBranchName) + 'latest' }; Description = 'Branche installée (ex : 11.8) ou latest' }
        @{ Name = 'migrate'; Type = 'switch'; Description = 'Copier les données de la branche active' }
        @{ Name = 'force'; Type = 'switch'; Description = 'Avec --migrate : remplacer les bases déjà présentes dans la nouvelle branche (mises de côté)' }
    ) `
    -Examples @('gamp mariadb use 12.3 --migrate') `
    -Handler {
        param($p, $ctx)
        Set-GampMariaDbDefault -Branch $p.branch -Migrate:([bool] $p['migrate']) -Force:([bool] $p['force'])
    } `
    -Format {
        param($d)
        "Branche active : MariaDB $($d.active)."
        if (@($d.migrated).Count) { "Bases copiées : $($d.migrated -join ', ')" }
    }

Register-GampCommand -Name 'mariadb remove' `
    -Summary 'Supprime une branche de MariaDB' `
    -Description 'Refusé si la branche contient des bases, sauf avec --force (faire gamp backup avant).' `
    -Parameters @(
        @{ Name = 'branch'; Positional = $true; Required = $true; Choices = { Get-GampMariaDbBranchName }; Description = 'Branche installée' }
        @{ Name = 'force'; Type = 'switch'; Description = 'Supprimer aussi les bases qu''elle contient' }
    ) `
    -Handler { param($p, $ctx) Remove-GampMariaDb -Branch $p.branch -Force:([bool] $p['force']) } `
    -Format { param($d) "MariaDB $($d.branch) supprimé." }

Register-GampCommand -Name 'mariadb config' `
    -Summary 'Régénère my.ini depuis gamp.ini ([mariadb], [mariadb.ini])' `
    -Description 'Pour toutes les branches installées, ou une seule. Le service est redémarré s''il tourne.' `
    -Parameters @(
        @{ Name = 'branch'; Positional = $true; Choices = { Get-GampMariaDbBranchName }; Description = 'Branche (défaut : toutes)' }
        @{ Name = 'no-restart'; Type = 'switch'; Description = 'Ne pas redémarrer le service' }
    ) `
    -Handler { param($p, $ctx) Update-GampMariaDbConfig -Branch $(if ($p.Contains('branch')) { $p.branch }) -NoRestart:([bool] $p['no-restart']) } `
    -Format { param($d) foreach ($b in $d.branches) { "my.ini de MariaDB $($b.branch) : $($b.ini)" }; if ($d.restarted) { 'MariaDB redémarré.' } }

Register-GampCommand -Name 'mariadb password' `
    -Summary 'Change le mot de passe du compte de gamp ([mariadb] user, root)' `
    -Description 'Change le mot de passe dans MariaDB (branche active, démarrée) pour tous les hôtes du compte, puis l''écrit dans gamp.ini ([mariadb] password) et my.ini.' `
    -Parameters @(
        @{ Name = 'password'; Positional = $true; Required = $true; Description = 'Nouveau mot de passe ("" pour aucun)' }
    ) `
    -Examples @('gamp mariadb password secret') `
    -Handler { param($p, $ctx) Set-GampMariaDbPassword -Password $p.password } `
    -Format { param($d) "Mot de passe de $($d.user) changé (MariaDB $($d.branch), gamp.ini)." }

Register-GampCommand -Name 'mariadb service install' -RequiresAdmin `
    -Summary 'Crée le service Windows de MariaDB (démarrage automatique)' `
    -Description 'Le service lance la branche active (bin/mariadb/current) : gamp mariadb use change de branche sans toucher au service. Les utilisateurs du poste reçoivent le droit de le démarrer et de l''arrêter.' `
    -Handler {
        param($p, $ctx)
        $settings = Get-GampMariaDbSetting
        $active = Get-GampMariaDbActiveRequired $settings
        $info = Get-GampMariaDbServiceInfo $settings
        if ($info.state -ne 'absent' -and -not $info.ours) { Assert-GampMariaDbServiceOurs $info }
        Set-GampMariaDbCurrent $active.Paths.Dir
        $created = $false
        if ($info.state -eq 'absent') {
            New-Service -Name $settings.Service -BinaryPathName (Get-GampMariaDbServiceImage $settings) -DisplayName 'gamp MariaDB' `
                -Description "MariaDB de gamp ($((Get-GampPath).Root))" -StartupType Automatic | Out-Null
            $created = $true
        }
        [ordered]@{ service = $settings.Service; created = $created; rightsGranted = Grant-GampServiceControl $settings.Service }
    } `
    -Format { param($d) if ($d.created) { "Service $($d.service) créé. Démarrer : gamp mariadb start" } else { "Service $($d.service) déjà présent (droits vérifiés)." } }

Register-GampCommand -Name 'mariadb service remove' -RequiresAdmin `
    -Summary 'Arrête et supprime le service Windows de MariaDB (les données restent)' `
    -Handler {
        param($p, $ctx)
        $settings = Get-GampMariaDbSetting
        $info = Get-GampMariaDbServiceInfo $settings
        if ($info.state -eq 'absent') { return [ordered]@{ service = $settings.Service; removed = $false } }
        Assert-GampMariaDbServiceOurs $info
        if ($info.state -ne 'stopped') { Stop-Service -Name $settings.Service -ErrorAction Stop -WarningAction SilentlyContinue }
        Remove-Service -Name $settings.Service -ErrorAction Stop
        [ordered]@{ service = $settings.Service; removed = $true }
    } `
    -Format { param($d) if ($d.removed) { "Service $($d.service) supprimé." } else { "Pas de service $($d.service)." } }

Register-GampCommand -Name 'mariadb start' `
    -Summary 'Démarre le service MariaDB' `
    -Handler {
        param($p, $ctx)
        $settings = Get-GampMariaDbSetting
        [ordered]@{ service = $settings.Service; result = Start-GampMariaDbService $settings }
    } `
    -Format { param($d) if ($d.result -eq 'already') { "MariaDB tourne déjà ($($d.service))." } else { "MariaDB démarré ($($d.service))." } }

Register-GampCommand -Name 'mariadb stop' `
    -Summary 'Arrête le service MariaDB' `
    -Handler {
        param($p, $ctx)
        $settings = Get-GampMariaDbSetting
        [ordered]@{ service = $settings.Service; result = Stop-GampMariaDbService $settings }
    } `
    -Format { param($d) switch ($d.result) { 'already' { 'MariaDB est déjà arrêté.' } 'absent' { "Pas de service $($d.service)." } default { 'MariaDB arrêté.' } } }

Register-GampCommand -Name 'mariadb restart' `
    -Summary 'Redémarre le service MariaDB' `
    -Handler {
        param($p, $ctx)
        $settings = Get-GampMariaDbSetting
        $info = Get-GampMariaDbServiceInfo $settings
        Assert-GampMariaDbServiceOurs $info
        if ($info.state -eq 'running') { Restart-Service -Name $settings.Service -ErrorAction Stop -WarningAction SilentlyContinue; $r = 'restarted' }
        else { $r = Start-GampMariaDbService $settings }
        [ordered]@{ service = $settings.Service; result = $r }
    } `
    -Format { param($d) "MariaDB redémarré ($($d.service))." }

Register-GampCommand -Name 'mariadb run' -Foreground `
    -Summary 'Lance MariaDB dans cette console, sans service (Ctrl+C pour arrêter)' `
    -Handler {
        param($p, $ctx)
        $settings = Get-GampMariaDbSetting
        $active = Get-GampMariaDbActiveRequired $settings
        if (@(Get-GampMariaDbProcess $settings).Count) { throw (New-GampError error 'MariaDB tourne déjà (service ou autre console) : gamp mariadb status') }
        Assert-GampMariaDbPortFree $settings
        Set-GampMariaDbCurrent $active.Paths.Dir
        if (-not $ctx.Globals.Json) { Write-GampStderr "MariaDB $($active.Paths.Branch) écoute sur 127.0.0.1:$($settings.Port) (Ctrl+C pour arrêter)" }
        & $active.Paths.Server "--defaults-file=$($active.Paths.Ini)" --console
        $code = $LASTEXITCODE
        if ($code -ne 0) { throw (New-GampError error "MariaDB s'est arrêté avec le code $code." ([ordered]@{ exitCode = $code })) }
        [ordered]@{ exitCode = $code }
    } `
    -Format { param($d) 'MariaDB arrêté.' }

# --- Bases et SQL -----------------------------------------------------------------------------------------------

Register-GampCommand -Name 'db list' -ReadOnly `
    -Summary 'Bases de données (hors bases système) : tables, taille' `
    -Handler {
        param($p, $ctx)
        $active = Get-GampMariaDbActiveRequired
        Assert-GampMariaDbRunning $active.Paths
        [ordered]@{ branch = $active.Paths.Branch; databases = @(Get-GampMariaDbDatabase $active.Paths) }
    } `
    -Format {
        param($d)
        if (-not $d.databases.Count) { return 'Aucune base.' }
        foreach ($b in $d.databases) { '{0,-30} {1,5} table(s) {2,10}  {3}' -f $b.name, $b.tables, (Format-GampSize $b.size), $b.collation }
    }

Register-GampCommand -Name 'db create' `
    -Summary 'Crée une base (utf8mb4)' `
    -Parameters @(@{ Name = 'name'; Positional = $true; Required = $true; Description = 'Nom de la base' }) `
    -Examples @('gamp db create monprojet') `
    -Handler {
        param($p, $ctx)
        Assert-GampMariaDbName $p.name
        $active = Get-GampMariaDbActiveRequired
        Assert-GampMariaDbRunning $active.Paths
        $exists = @(Get-GampMariaDbDatabase $active.Paths | Where-Object { $_.name -eq $p.name }).Count -gt 0
        if (-not $exists) { [void] (Invoke-GampMariaDbQuery $active.Paths "CREATE DATABASE $(ConvertTo-GampSqlName $p.name) CHARACTER SET utf8mb4") }
        [ordered]@{ name = $p.name; created = -not $exists }
    } `
    -Format { param($d) if ($d.created) { "Base $($d.name) créée." } else { "La base $($d.name) existe déjà." } }

Register-GampCommand -Name 'db drop' `
    -Summary 'Supprime une base, après une copie de sécurité dans le dossier des sauvegardes' `
    -Parameters @(
        @{ Name = 'name'; Positional = $true; Required = $true; Choices = { Get-GampMariaDbDatabaseName }; Description = 'Nom de la base' }
        @{ Name = 'dry-run'; Type = 'switch'; Description = 'Montrer ce qui serait supprimé, sans rien faire' }
    ) `
    -Handler {
        param($p, $ctx)
        Assert-GampMariaDbName $p.name
        $active = Get-GampMariaDbActiveRequired
        Assert-GampMariaDbRunning $active.Paths
        $db = Get-GampMariaDbDatabase $active.Paths | Where-Object { $_.name -eq $p.name }
        if (-not $db) { throw (New-GampError not_found "Base introuvable : $($p.name)") }
        if ($p['dry-run']) { return [ordered]@{ name = $p.name; dropped = $false; dryRun = $true; tables = $db.tables; size = $db.size } }
        $copy = Save-GampMariaDbSafetyCopy $active.Paths $p.name 'suppression'
        [void] (Invoke-GampMariaDbQuery $active.Paths "DROP DATABASE $(ConvertTo-GampSqlName $p.name)")
        [ordered]@{ name = $p.name; dropped = $true; dryRun = $false; tables = $db.tables; size = $db.size; safetyCopy = $copy }
    } `
    -Format {
        param($d)
        if ($d.dryRun) { "Serait supprimée : $($d.name) ($($d.tables) table(s), $(Format-GampSize $d.size))." }
        else { "Base $($d.name) supprimée. Copie : $($d.safetyCopy)" }
    }

Register-GampCommand -Name 'db query' -ReadOnly `
    -Summary 'Exécute du SQL en lecture seule (compte gamp_ro, garanti par le serveur)' `
    -Parameters @(
        @{ Name = 'sql'; Positional = $true; Required = $true; Description = 'Requête(s) SQL' }
        @{ Name = 'db'; Choices = { Get-GampMariaDbDatabaseName }; Description = 'Base courante' }
    ) `
    -Examples @('gamp db query "SELECT * FROM users LIMIT 10" --db monprojet --json') `
    -Handler {
        param($p, $ctx)
        $active = Get-GampMariaDbActiveRequired
        Assert-GampMariaDbRunning $active.Paths
        Invoke-GampMariaDbQuery $active.Paths $p.sql -Database $(if ($p.Contains('db')) { $p.db }) -ReadOnly
    } `
    -Format { param($d) Format-GampSqlResult $d }

Register-GampCommand -Name 'db exec' `
    -Summary 'Exécute du SQL avec le compte de gamp (écriture possible)' `
    -Parameters @(
        @{ Name = 'sql'; Positional = $true; Required = $true; Description = 'Requête(s) SQL' }
        @{ Name = 'db'; Choices = { Get-GampMariaDbDatabaseName }; Description = 'Base courante' }
    ) `
    -Examples @('gamp db exec "UPDATE users SET active = 1" --db monprojet') `
    -Handler {
        param($p, $ctx)
        $active = Get-GampMariaDbActiveRequired
        Assert-GampMariaDbRunning $active.Paths
        Invoke-GampMariaDbQuery $active.Paths $p.sql -Database $(if ($p.Contains('db')) { $p.db })
    } `
    -Format { param($d) Format-GampSqlResult $d }

Register-GampCommand -Name 'db shell' -Foreground `
    -Summary 'Ouvre le client mariadb dans cette console (compte de gamp)' `
    -Parameters @(@{ Name = 'name'; Positional = $true; Choices = { Get-GampMariaDbDatabaseName }; Description = 'Base courante' }) `
    -Handler {
        param($p, $ctx)
        $active = Get-GampMariaDbActiveRequired
        Assert-GampMariaDbRunning $active.Paths
        $a = @("--defaults-file=$($active.Paths.Ini)")
        if ($p.Contains('name')) { $a += "--database=$($p.name)" }
        & $active.Paths.Client @a
        [ordered]@{ exitCode = $LASTEXITCODE }
    } `
    -Format { param($d) $null }

# --- Sauvegardes ------------------------------------------------------------------------------------------------

Register-GampCommand -Name 'backup' `
    -Summary 'Sauvegarde les bases MariaDB et les comptes ([backup] dir, un dossier par jour)' `
    -Description 'Un fichier .sql par base et _users.sql (comptes et droits) dans <dossier>/mariadb/<aaaa-mm-jj>/ ; relancée le même jour, la sauvegarde remplace celle du jour. Les dossiers de plus de [backup] keep_days jours (7) sont supprimés. MariaDB arrêté : démarré le temps de la sauvegarde.' `
    -Parameters @(
        @{ Name = 'databases'; Variadic = $true; Description = 'Bases à sauvegarder (défaut : toutes)' }
        @{ Name = 'max-age'; Description = 'Ne rien faire si la dernière sauvegarde complète a moins de cette durée (30m, 24h, 7d)' }
    ) `
    -Examples @('gamp backup', 'gamp backup --max-age 24h', 'gamp backup monprojet') `
    -Handler {
        param($p, $ctx)
        Backup-GampMariaDb -Database @($p.databases) -MaxAge $(if ($p.Contains('max-age')) { $p['max-age'] })
    } `
    -Format {
        param($d)
        if ($d.skipped) { return "Sauvegarde récente ($($d.time)) : rien à faire." }
        "$(@($d.databases.Keys).Count) base(s) sauvegardée(s) dans $($d.dir) (MariaDB $($d.version))."
        if (@($d.removed).Count) { "Anciennes sauvegardes supprimées : $($d.removed -join ', ')" }
    }

Register-GampCommand -Name 'restore' `
    -Summary 'Restaure une base (ou les comptes) depuis une sauvegarde' `
    -Description 'Par défaut la sauvegarde la plus récente ; --date pour un jour précis, --file pour un fichier .sql quelconque. Une base existante n''est remplacée qu''avec --force, après une copie de sécurité.' `
    -Parameters @(
        @{ Name = 'name'; Positional = $true; Choices = { Get-GampMariaDbDatabaseName }; Description = 'Base à restaurer' }
        @{ Name = 'date'; Description = 'Jour de la sauvegarde (aaaa-mm-jj)' }
        @{ Name = 'file'; Description = 'Fichier .sql à importer' }
        @{ Name = 'users'; Type = 'switch'; Description = 'Restaurer les comptes et droits (sans toucher aux comptes existants)' }
        @{ Name = 'force'; Type = 'switch'; Description = 'Remplacer la base si elle existe' }
    ) `
    -Examples @('gamp restore monprojet', 'gamp restore monprojet --date 2026-12-10 --force', 'gamp restore --users') `
    -Handler {
        param($p, $ctx)
        Restore-GampMariaDb -Database $(if ($p.Contains('name')) { $p.name }) -Date $(if ($p.Contains('date')) { $p.date }) `
            -File $(if ($p.Contains('file')) { $p.file }) -Users:([bool] $p['users']) -Force:([bool] $p['force'])
    } `
    -Format {
        param($d)
        if ($d.Contains('users')) { return "Comptes restaurés depuis $($d.file)." }
        "Base $($d.database) restaurée depuis $($d.file)."
        if ($d.safetyCopy) { "Copie de l'ancienne base : $($d.safetyCopy)" }
    }
