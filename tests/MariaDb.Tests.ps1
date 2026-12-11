# MariaDB : my.ini généré, lecture des résultats SQL, rotation des sauvegardes (hors ligne), puis installation réelle,
# SQL, sauvegarde et restauration (tag Integration : Internet requis).

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile -WithComponents) { . $f.FullName }
    $script:root = New-GampTestRoot -WithSpace
    $script:GampHome = Join-Path $root 'bin\gamp'

    function Set-TestIni { param([string] $Text) [IO.File]::WriteAllText((Join-Path $root 'gamp.ini'), $Text) }
}

AfterAll {
    Get-Process mariadbd -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root) } | Stop-Process -Force
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'my.ini généré' {
    AfterEach { Remove-Item -LiteralPath (Join-Path $root 'gamp.ini') -ErrorAction SilentlyContinue }

    It 'données de la branche, boucle locale, compte de gamp pour les clients' {
        $settings = Get-GampMariaDbSetting
        $settings.Password | Should -Be 'root'
        $p = Get-GampMariaDbPath '12.3'
        $lines = (New-GampMariaDbIni $p $settings (Get-GampMariaDbIniDirective '12.3')) -split "`r`n"
        $lines | Should -Contain "datadir=`"$(ConvertTo-GampSlashPath $p.Data)`"" -Because 'le chemin de test contient un espace'
        $lines | Should -Contain 'bind-address=127.0.0.1'
        $lines | Should -Contain 'port=3306'
        $lines | Should -Contain 'innodb_flush_log_at_trx_commit=2' -Because 'valeur par défaut de gamp.ini.dist'
        $lines | Should -Contain 'user=root'
        $lines | Should -Contain 'password=root'
    }

    It 'directives de la branche, valeur vide qui retire, réglages réservés ignorés, mot de passe échappé' {
        Set-TestIni "[mariadb]`r`nport = 13306`r`npassword = `"a b\`"c`"`r`n[mariadb.ini]`r`nmax_allowed_packet =`r`nport = 1`r`nsql_mode = STRICT_TRANS_TABLES`r`n[mariadb.ini.`"11.8`"]`r`nsql_mode = `r`ninnodb_buffer_pool_size = 1G`r`n"
        $settings = Get-GampMariaDbSetting
        $p = Get-GampMariaDbPath '11.8'
        $lines = (New-GampMariaDbIni $p $settings (Get-GampMariaDbIniDirective '11.8')) -split "`r`n"
        $lines | Should -Contain 'port=13306'
        $lines | Should -Not -Contain 'port=1'
        $lines | Should -Contain 'innodb_buffer_pool_size=1G'
        ($lines -match '^max_allowed_packet=') | Should -BeNullOrEmpty
        ($lines -match '^sql_mode=') | Should -BeNullOrEmpty -Because 'la section de la branche retire la directive'
        $lines | Should -Contain 'password="a b\\\"c"'
        (Get-GampMariaDbIniDirective '12.3')['sql_mode'] | Should -Be 'STRICT_TRANS_TABLES'
    }

    It 'mot de passe vide accepté' {
        Set-TestIni "[mariadb]`r`npassword =`r`n"
        (Get-GampMariaDbSetting).Password | Should -Be ''
    }
}

Describe 'SQL et noms' {
    It 'lit la sortie --xml : plusieurs résultats, NULL distinct de la chaîne vide, caractères échappés' {
        $xml = @'
<?xml version="1.0"?>

<resultset statement="select * from t" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <row>
	<field name="id">1</field>
	<field name="nom">é&lt;&amp;&gt;</field>
	<field name="x" xsi:nil="true" />
  </row>
  <row>
	<field name="id">2</field>
	<field name="nom"></field>
	<field name="x">b</field>
  </row>
</resultset>
<?xml version="1.0"?>

<resultset statement="select 1 from vide
" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
</resultset>
'@
        $r = @(ConvertFrom-GampMariaDbXml $xml)
        $r.Count | Should -Be 2
        $r[0].columns | Should -Be @('id', 'nom', 'x')
        $r[0].rows[0]['nom'] | Should -Be 'é<&>'
        $r[0].rows[0]['x'] | Should -BeNullOrEmpty
        $r[0].rows[0].Contains('x') | Should -BeTrue
        $r[0].rows[1]['nom'] | Should -BeExactly ''
        $r[1].statement | Should -Be 'select 1 from vide'
        @($r[1].rows).Count | Should -Be 0
        @(ConvertFrom-GampMariaDbXml '').Count | Should -Be 0
    }

    It 'échappe les chaînes et les noms SQL' {
        ConvertTo-GampSqlString "l'a\b" | Should -BeExactly "'l\'a\\b'"
        ConvertTo-GampSqlName 'a`b' | Should -BeExactly '`a``b`'
    }

    It 'refuse les noms de base invalides et les bases système' {
        { Assert-GampMariaDbName 'mon-projet_2' } | Should -Not -Throw
        { Assert-GampMariaDbName 'a b' } | Should -Throw
        { Assert-GampMariaDbName 'a;DROP' } | Should -Throw
        { Assert-GampMariaDbName 'MySQL' } | Should -Throw
    }

    It 'bases de l''utilisateur dans un dossier de données' {
        $data = Join-Path $root 'fake-data'
        foreach ($d in 'mysql', 'performance_schema', 'sys', '#innodb_temp', 'projet', 'autre') { New-Item -ItemType Directory -Path (Join-Path $data $d) -Force | Out-Null }
        New-Item -ItemType File -Path (Join-Path $data 'ibdata1') -Force | Out-Null
        Get-GampMariaDbDataDatabase $data | Sort-Object | Should -Be @('autre', 'projet')
        @(Get-GampMariaDbDataDatabase (Join-Path $root 'absent')).Count | Should -Be 0
    }
}

Describe 'Sauvegardes' {
    It 'rotation : garde keep_days jours, aujourd''hui compris ; ignore les autres dossiers' {
        $names = '2026-12-11', '2026-12-05', '2026-12-04', '2026-11-30', 'mon-dossier', '2026-13-01'
        Get-GampBackupExpired $names 7 -Today ([datetime] '2026-12-11') | Should -Be @('2026-12-04', '2026-11-30')
        Get-GampBackupExpired $names 1 -Today ([datetime] '2026-12-11') | Should -Be @('2026-12-05', '2026-12-04', '2026-11-30')
    }

    It 'durées' {
        ConvertTo-GampDuration '24h' | Should -Be ([timespan]::FromHours(24))
        ConvertTo-GampDuration '30m' | Should -Be ([timespan]::FromMinutes(30))
        ConvertTo-GampDuration '7d' | Should -Be ([timespan]::FromDays(7))
        { ConvertTo-GampDuration '24' } | Should -Throw
    }

    It 'dossier des sauvegardes relatif à la racine, ou absolu' {
        (Get-GampBackupSetting).Dir | Should -Be (Join-Path $root 'dumps')
        Set-TestIni "[backup]`r`ndir = D:\sauvegardes`r`nkeep_days = 3`r`n"
        try {
            $b = Get-GampBackupSetting
            $b.Dir | Should -Be 'D:\sauvegardes'
            $b.KeepDays | Should -Be 3
        } finally { Remove-Item -LiteralPath (Join-Path $root 'gamp.ini') }
    }
}

Describe 'MariaDB installé : SQL, sauvegarde, restauration' -Tag 'Integration' {
    BeforeAll {
        $script:port = 13000 + (Get-Random -Maximum 1000)
        while (Get-GampPortOwner $port) { $script:port++ }
        Set-TestIni "[mariadb]`r`nport = $port`r`nservice = gamp-mariadb-test-$(Get-Random)`r`n"
        function Start-TestMariaDb {
            $p = Start-Process ([Environment]::ProcessPath) -ArgumentList @('-NoProfile', '-File', "`"$root\bin\gamp\gamp.ps1`"", 'mariadb', 'run') -PassThru -WindowStyle Hidden
            for ($i = 0; $i -lt 120; $i++) {
                Start-Sleep -Milliseconds 250
                if ((Invoke-GampProcess $root @('mariadb', 'status')).Json.data.running) { break }
            }
            $p
        }
        function Stop-TestMariaDb {
            param($Process)
            $a = Get-GampMariaDbActive
            if ($a) { [void] (Invoke-GampMariaDbTool $a.Paths 'Admin' @('shutdown')) }
            if ($Process) { [void] $Process.WaitForExit(30000); Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'installe la LTS : base neuve, root et gamp_ro, base test retirée' {
        $r = Invoke-GampProcess $root @('mariadb', 'install')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $r.Json.data.action | Should -Be 'installed'
        $p = Get-GampMariaDbPath $r.Json.data.branch
        Test-Path -LiteralPath (Join-Path $p.Data 'my.ini') | Should -BeFalse -Because 'le my.ini de mariadb-install-db est remplacé par celui de gamp'
        (Get-Item -LiteralPath $p.Current).Target | Should -Be $p.Dir
        Get-GampMariaDbDataDatabase $p.Data | Should -BeNullOrEmpty
        (Invoke-GampProcess $root @('mariadb', 'install')).Json.data.action | Should -Be 'unchanged'
    }

    It 'SQL : création, écriture, lecture seule garantie par le serveur' {
        $p = Start-TestMariaDb
        try {
            (Invoke-GampProcess $root @('db', 'create', 'projet')).Json.data.created | Should -BeTrue
            $r = Invoke-GampProcess $root @('db', 'exec', "CREATE TABLE t (id int primary key, nom varchar(20)); INSERT INTO t VALUES (1, 'é'), (2, NULL)", '--db', 'projet')
            $r.ExitCode | Should -Be 0 -Because $r.Stdout
            $q = Invoke-GampProcess $root @('db', 'query', 'SELECT * FROM t ORDER BY id', '--db', 'projet')
            $q.Json.data.results[0].rows[0].nom | Should -Be 'é'
            $q.Json.data.results[0].rows[1].nom | Should -BeNullOrEmpty
            $w = Invoke-GampProcess $root @('db', 'query', 'DELETE FROM t', '--db', 'projet')
            $w.ExitCode | Should -Be 1
            $w.Json.error.code | Should -Be 'sql_error'
            (Invoke-GampProcess $root @('db', 'list')).Json.data.databases.name | Should -Be @('projet')
        } finally { Stop-TestMariaDb $p }
    }

    It 'sauvegarde (serveur arrêté : démarré le temps de la sauvegarde), --max-age, restauration' {
        $b = Invoke-GampProcess $root @('backup')
        $b.ExitCode | Should -Be 0 -Because $b.Stdout
        $day = $b.Json.data.dir
        Test-Path -LiteralPath (Join-Path $day 'projet.sql') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $day '_users.sql') | Should -BeTrue
        Get-Process mariadbd -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root) } | Should -BeNullOrEmpty -Because 'le serveur lancé pour la sauvegarde est arrêté'
        (Invoke-GampProcess $root @('backup', '--max-age', '1h')).Json.data.skipped | Should -BeTrue

        $p = Start-TestMariaDb
        try {
            [void] (Invoke-GampProcess $root @('db', 'exec', 'DELETE FROM t', '--db', 'projet'))
            (Invoke-GampProcess $root @('restore', 'projet')).Json.error.code | Should -Be 'error' -Because 'la base existe : --force exigé'
            $r = Invoke-GampProcess $root @('restore', 'projet', '--force')
            $r.ExitCode | Should -Be 0 -Because $r.Stdout
            Test-Path -LiteralPath $r.Json.data.safetyCopy | Should -BeTrue
            (Invoke-GampProcess $root @('db', 'query', 'SELECT COUNT(*) AS n FROM t', '--db', 'projet')).Json.data.results[0].rows[0].n | Should -Be '2'
            $d = Invoke-GampProcess $root @('db', 'drop', 'projet')
            $d.Json.data.dropped | Should -BeTrue
            Test-Path -LiteralPath $d.Json.data.safetyCopy | Should -BeTrue
            (Invoke-GampProcess $root @('restore', 'projet')).ExitCode | Should -Be 0
            (Invoke-GampProcess $root @('restore', '--users')).ExitCode | Should -Be 0
        } finally { Stop-TestMariaDb $p }
    }

    It 'mot de passe changé dans MariaDB, gamp.ini et my.ini' {
        $p = Start-TestMariaDb
        try {
            $r = Invoke-GampProcess $root @('mariadb', 'password', 'n0uveau"pass')
            $r.ExitCode | Should -Be 0 -Because $r.Stdout
            (Get-GampMariaDbSetting).Password | Should -Be 'n0uveau"pass'
            (Invoke-GampProcess $root @('db', 'list')).ExitCode | Should -Be 0 -Because 'my.ini porte le nouveau mot de passe'
        } finally { Stop-TestMariaDb $p }
    }

    It 'mise à jour sur place : données gardées, mariadb-upgrade' {
        $r = Invoke-GampProcess $root @('mariadb', 'install', '--force')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $r.Json.data.action | Should -Be 'reinstalled'
        $r.Json.data.databases | Should -Be @('projet')
    }
}
