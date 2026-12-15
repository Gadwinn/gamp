# Migrations : état (gamp.state.json), signalement au lancement, nouvelles options après mise à jour, et migration 0001
# sur une fausse ancienne installation (sans services ni binaires : détection, plan, réglages, nettoyage).

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile -WithCommands) { . $f.FullName }

    function Write-TestFile {
        param([string] $Path, [string[]] $Lines)
        New-Item -ItemType Directory -Path (Split-Path $Path) -Force | Out-Null
        [IO.File]::WriteAllLines($Path, $Lines)
    }

    # Fausse installation à base de .bat : Apache24 (ports 8081/8443, réseau local, PHP 8.2), php8.2 et php7.4,
    # MariaDB 10.11 avec une base (et un 11.8 sans bases), anciens scripts.
    function New-LegacyRoot {
        $r = New-GampTestRoot -WithSpace
        $a = Join-Path $r 'bin\apache\Apache24\conf'
        Write-TestFile "$a\httpd.conf" @('Listen 8081', '#Listen 9999', 'Include conf/extra/conf.d/*.conf')
        Write-TestFile "$a\extra\conf.d\00-php-version.conf" @('Define PHP_VERSION "8.2"', 'Define PHP_VERSION_MAJOR "8"')
        Write-TestFile "$a\extra\conf.d\10-httpd-default.conf" @('<Directory "${INSTALL_DIR}/www/">', '    Require local', '    Require ip 192.168.0.0/16', '</Directory>')
        Write-TestFile "$a\extra\conf.d\20-https.conf" @('Listen 8443', '<VirtualHost *:8443>', '    SSLEngine on', '</VirtualHost>')
        $p = Join-Path $r 'bin\php\php8.2'
        Write-TestFile "$p\php.ini-development" @('[PHP]', 'memory_limit = 128M', 'display_errors = On', ';extension=curl', 'extension_dir = "ext"')
        Write-TestFile "$p\php.ini" @(
            '[PHP]', 'memory_limit = 512M ; plus de mémoire', 'display_errors = On', 'extension=curl', 'extension=php_mbstring.dll',
            'zend_extension="C:\old\ext\php_xdebug.dll"', 'extension_dir = "ext"', "error_log = `"$r\logs\php_errors.log`"",
            "include_path = `"$r\bin\php\php8.2\pear`"", '[xdebug]', 'xdebug.mode = debug')
        Write-TestFile (Join-Path $r 'bin\php\php7.4\php.ini') @('[PHP]')
        $m = Join-Path $r 'bin\mariadb\mariadb-10.11'
        Write-TestFile "$m\data\my.ini" @('[mysqld]', "datadir=$m\data", 'port=13307', 'innodb_buffer_pool_size=256M', '[client]', 'plugin-dir=x')
        New-Item -ItemType Directory -Path "$m\data\mysql", "$m\data\maboutique" -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $r 'bin\mariadb\mariadb-11.8.6-winx64\data\mysql') -Force | Out-Null
        foreach ($f in 'bin\server-start.bat', 'bin\php\php-change-version.bat', 'bin\mariadb\mariadb-start.bat') { Write-TestFile (Join-Path $r $f) @('@echo off') }
        $r
    }
}

Describe 'État et lancement' {
    BeforeAll { $script:root = New-GampTestRoot }
    AfterAll { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }

    It 'installation neuve : migration marquée inutile, version notée, aucun avertissement' {
        $r = Invoke-GampProcess $root @('version')
        $r.Json.warnings | Should -BeNullOrEmpty
        $state = Get-Content (Join-Path $root 'gamp.state.json') -Raw | ConvertFrom-Json -AsHashtable
        $state.migrations['0001'].result | Should -Be 'not-needed'
        $state.version | Should -Be (Get-GampVersionText)
    }

    It 'nouvelle version de gamp : options nouvelles ajoutées à gamp.ini en commentaire' {
        [IO.File]::WriteAllText((Join-Path $root 'gamp.ini'), "[php]`r`ndefault = 8.2`r`n")
        $statePath = Join-Path $root 'gamp.state.json'
        $state = Get-Content $statePath -Raw | ConvertFrom-Json -AsHashtable
        $state.version = '0.0.1'
        [IO.File]::WriteAllText($statePath, (ConvertTo-Json $state))
        $r = Invoke-GampProcess $root @('version')
        @($r.Json.warnings) -join ' ' | Should -Match 'nouvelles options'
        $ini = [IO.File]::ReadAllText((Join-Path $root 'gamp.ini'))
        $ini | Should -Match 'default = 8\.2'
        $ini | Should -Match '\[mariadb\]'
        (Get-Content $statePath -Raw | ConvertFrom-Json -AsHashtable).version | Should -Not -Be '0.0.1'
    }
}

Describe 'Migration 0001 (fausse ancienne installation)' {
    BeforeAll {
        $script:root = New-LegacyRoot
        $script:GampHome = Join-Path $root 'bin\gamp'
    }
    AfterAll { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }

    It 'détecte Apache, PHP, MariaDB, scripts et anciens dossiers' {
        $l = Get-GampLegacyInstall
        $l.Found | Should -BeTrue
        $l.Apache.HttpPort | Should -Be 8081
        $l.Apache.HttpsPort | Should -Be 8443
        $l.Apache.Https | Should -BeTrue
        $l.Apache.Allow | Should -Be @('local', '192.168.0.0/16')
        $l.Php.Branch | Should -Be '8.2'
        $l.Php.Extensions | Should -Be @('curl', 'mbstring', 'xdebug')
        $l.Php.Directives['memory_limit'] | Should -Be '512M'
        $l.Php.Directives['error_log'] | Should -Be '{root}/logs/php_errors.log'
        $l.Php.Directives.Contains('display_errors') | Should -BeFalse
        $l.Php.Directives.Contains('include_path') | Should -BeFalse
        $l.Php.Directives['xdebug.mode'] | Should -Be 'debug'
        $l.MariaDb.Dir | Should -Be (Join-Path $root 'bin\mariadb\mariadb-10.11')
        $l.MariaDb.Branch | Should -Be '10.11'
        $l.MariaDb.Port | Should -Be 13307
        $l.MariaDb.Directives['innodb_buffer_pool_size'] | Should -Be '256M'
        $l.MariaDb.Directives.Contains('plugin-dir') | Should -BeFalse
        $l.MariaDb.Databases | Should -Be @('maboutique')
        $l.Files.Count | Should -Be 3
        $l.Dirs | Should -Contain (Join-Path $root 'bin\apache\Apache24')
        $l.Dirs | Should -Contain (Join-Path $root 'bin\php\php7.4')
        $l.Dirs | Should -Contain (Join-Path $root 'bin\mariadb\mariadb-11.8.6-winx64')
        $l.Dirs | Should -Not -Contain (Join-Path $root 'bin\mariadb\mariadb-10.11')
    }

    It 'signalée à chaque commande tant qu''elle est en attente' {
        $r = Invoke-GampProcess $root @('version')
        @($r.Json.warnings) -join ' ' | Should -Match 'gamp migrate --dry-run'
        (Get-Content (Join-Path $root 'gamp.state.json') -Raw | ConvertFrom-Json -AsHashtable).migrations.Contains('0001') | Should -BeFalse
    }

    It '--dry-run : plan sans rien changer, mot de passe manquant signalé' {
        $before = @(Get-ChildItem -LiteralPath $root -Recurse -Force | Where-Object Name -ne 'gamp.state.json' | ForEach-Object FullName)
        $r = Invoke-GampProcess $root @('migrate', '--dry-run')
        $r.ExitCode | Should -Be 0
        $r.Json.data.status | Should -Be 'planned'
        ($r.Json.data.steps -join "`n") | Should -Match 'http_port = 8081'
        ($r.Json.data.steps -join "`n") | Should -Match 'MariaDB 10.11'
        ($r.Json.data.steps -join "`n") | Should -Match 'Pare-feu : règle entrante .*192\.168\.0\.0/16' -Because 'l''ancien Apache autorisait le réseau'
        @($r.Json.data.blockers).Count | Should -Be $(if (Get-GampLegacyMariaDbCredential @((Join-Path $env:APPDATA 'MariaDB\my.cnf'))) { 0 } else { 1 })
        @(Get-ChildItem -LiteralPath $root -Recurse -Force | Where-Object Name -ne 'gamp.state.json' | ForEach-Object FullName) | Should -Be $before
    }

    It 'réglages écrits dans gamp.ini sans remplacer une option déjà présente' {
        [IO.File]::WriteAllText((Join-Path $root 'gamp.ini'), "[apache]`r`nhttp_port = 18080`r`n")
        $written = Set-GampLegacySetting (Get-GampLegacySetting (Get-GampLegacyInstall))
        $written | Should -Not -Contain '[apache] http_port'
        $written | Should -Contain '[php.ini] memory_limit'
        $c = Get-GampConfig
        $c.apache.http_port | Should -Be '18080'
        $c.apache.https_port | Should -Be '8443'
        $c.apache.allow | Should -Be 'local, 192.168.0.0/16'
        $c.php.default | Should -Be '8.2'
        $c.php.extensions.enabled | Should -Be 'curl, mbstring, xdebug'
        $c.php.ini.error_log | Should -Be '{root}/logs/php_errors.log'
        $c.mariadb.default | Should -Be '10.11'
        $c.mariadb.port | Should -Be '13307'
        $c.mariadb.ini.innodb_buffer_pool_size | Should -Be '256M'
    }

    It 'copie de sécurité : configurations, php.ini, my.ini, PATH' {
        $dir = Join-Path $root 'dumps\migration-test'
        Save-GampLegacyBackup (Get-GampLegacyInstall) $dir
        Test-Path (Join-Path $dir 'apache-conf\httpd.conf') | Should -BeTrue
        Test-Path (Join-Path $dir 'php\php8.2.ini') | Should -BeTrue
        Test-Path (Join-Path $dir 'my.ini') | Should -BeTrue
        Test-Path (Join-Path $dir 'path-machine.txt') | Should -BeTrue
    }

    It 'scripts supprimés ; --cleanup refusé avant la migration, puis supprime les dossiers sans données' {
        $l = Get-GampLegacyInstall
        @(Remove-GampLegacyFile $l).Count | Should -Be 3
        { Invoke-GampLegacyCleanup } | Should -Throw -ExpectedMessage '*gamp migrate*'
        Set-GampMigrationDone '0001' 'applied' ([ordered]@{ legacyDirs = $l.Dirs })
        $c = Invoke-GampLegacyCleanup -DryRun
        $c.removed | Should -Contain (Join-Path $root 'bin\apache\Apache24')
        Test-Path (Join-Path $root 'bin\apache\Apache24') | Should -BeTrue
        $c = Invoke-GampLegacyCleanup
        Test-Path (Join-Path $root 'bin\apache\Apache24') | Should -BeFalse
        Test-Path (Join-Path $root 'bin\php\php7.4') | Should -BeFalse
        Test-Path (Join-Path $root 'bin\php\php8.2') | Should -BeFalse
        ($c.kept | ForEach-Object path) | Should -Contain (Join-Path $root 'bin\mariadb\mariadb-11.8.6-winx64')
        (Invoke-GampProcess $root @('migrate')).Json.data.status | Should -Be 'done'
    }
}
