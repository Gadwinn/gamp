# PHP : php.ini généré, extensions, lanceurs, fragment Apache (hors ligne), puis installation réelle servie par
# Apache et mod_fcgid (tag Integration : Internet requis).

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile -WithComponents) { . $f.FullName }
    $script:root = New-GampTestRoot -WithSpace
    $script:GampHome = Join-Path $root 'bin\gamp'

    function Set-TestIni { param([string] $Text) [IO.File]::WriteAllText((Join-Path $root 'gamp.ini'), $Text) }

    # Fausse branche installée : marqueur gamp et quelques DLL d'extensions
    function New-FakePhp {
        param([string] $Branch, [string[]] $Dll = @())
        $p = Get-GampPhpPath $Branch
        New-Item -ItemType Directory -Path $p.Ext -Force | Out-Null
        foreach ($d in $Dll) { New-Item -ItemType File -Path (Join-Path $p.Ext "php_$d.dll") -Force | Out-Null }
        Write-GampComponentMarker $p.Dir ([ordered]@{ component = 'php'; version = "$Branch.1"; branch = $Branch; file = "php-$Branch.1-nts-Win32-vs17-x64.zip" })
        $p
    }
}

AfterAll {
    Get-Process httpd, php-cgi -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root) } | Stop-Process -Force
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'php.ini généré' {
    AfterEach { Remove-Item -LiteralPath (Join-Path $root 'gamp.ini') -ErrorAction SilentlyContinue }

    It 'réunit [php.ini] et [php.ini."<branche>"], la branche l''emporte' {
        Set-TestIni "[php.ini]`r`nmemory_limit = 512M`r`nerror_log = {root}/logs/php-{branch}.log`r`n[php.ini.`"7.4`"]`r`nmemory_limit = 256M`r`n"
        $d = Get-GampPhpIniDirective '7.4'
        $d['memory_limit'] | Should -Be '256M'
        $d['error_log'] | Should -Be "$(ConvertTo-GampSlashPath $root)/logs/php-7.4.log"
        (Get-GampPhpIniDirective '8.2')['memory_limit'] | Should -Be '512M'
    }

    It 'liste d''extensions : celle d''une branche remplace la liste commune' {
        Set-TestIni "[php.extensions]`r`nenabled = curl, php_intl.dll`r`n[php.extensions.`"5.6`"]`r`nenabled = curl, mysql`r`n"
        Get-GampPhpExtensionSetting '8.2' | Should -Be @('curl', 'intl')
        Get-GampPhpExtensionSetting '5.6' | Should -Be @('curl', 'mysql')
    }

    It 'remplace les directives à leur place, ajoute les autres, charge les extensions présentes' {
        $ext = Join-Path $root 'fake-ext'
        New-Item -ItemType Directory -Path $ext -Force | Out-Null
        foreach ($d in 'curl', 'gd2', 'xdebug') { New-Item -ItemType File -Path (Join-Path $ext "php_$d.dll") -Force | Out-Null }
        $template = @('[PHP]', 'memory_limit = 128M', ';date.timezone =', '; extension_dir = "./"', 'extension=mysqli', ';extension=curl')
        $directives = [ordered]@{
            memory_limit    = '512M'
            'date.timezone' = 'Europe/Paris'
            error_reporting = 'E_ALL & ~E_DEPRECATED'
            error_log       = 'C:/dossier (x86)/php.log'
            'my.custom'     = '1'
        }
        $ini = New-GampPhpIni $template $ext $directives @('opcache', 'curl', 'gd', 'xdebug', 'inexistante')
        $lines = $ini.Text -split "`r`n"
        $lines | Should -Contain 'memory_limit = 512M'
        $lines | Should -Not -Contain 'memory_limit = 128M'
        $lines | Should -Contain 'date.timezone = "Europe/Paris"'
        $lines | Should -Contain "extension_dir = `"$(ConvertTo-GampSlashPath $ext)`""
        $lines | Should -Contain ';extension=mysqli' -Because 'les extensions du modèle sont désactivées'
        $lines | Should -Contain 'error_reporting = E_ALL & ~E_DEPRECATED' -Because 'une expression reste sans guillemets'
        $lines | Should -Contain 'error_log = "C:/dossier (x86)/php.log"' -Because 'un chemin est remis entre guillemets'
        $lines | Should -Contain 'my.custom = 1'
        $lines | Should -Contain 'extension=php_curl.dll'
        $lines | Should -Contain 'extension=php_gd2.dll' -Because 'gd s''appelle gd2 avant PHP 8'
        $lines | Should -Contain "zend_extension=`"$(ConvertTo-GampSlashPath $ext)/php_xdebug.dll`""
        $ini.Missing | Should -Be @('inexistante') -Because 'opcache est intégré à PHP 8.5 et plus : pas de DLL'
    }

    It 'une extension compilée dans PHP est chargée sans ligne ni avertissement' {
        $ext = Join-Path $root 'fake-ext2'
        New-Item -ItemType Directory -Path $ext -Force | Out-Null
        $ini = New-GampPhpIni @('[PHP]') $ext ([ordered]@{}) @('zip', 'opcache') @('zip', 'opcache', 'core')
        $ini.Missing | Should -BeNullOrEmpty
        $ini.Loaded | Should -Be @('zip', 'opcache')
        $ini.Text | Should -Not -Match 'extension=.*zip'
    }
}

Describe 'Branches, lanceurs et Apache' {
    BeforeEach {
        Remove-Item -LiteralPath (Join-Path $root 'bin\php') -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $root 'gamp.ini') -ErrorAction SilentlyContinue
        $script:GampWarnings.Clear()
    }

    It 'branche par défaut : latest = la plus récente ; une branche absente retombe sur la plus récente' {
        [void] (New-FakePhp '7.4'); [void] (New-FakePhp '8.2')
        (Get-GampPhpDefault).Paths.Branch | Should -Be '8.2'
        Set-TestIni "[php]`r`ndefault = 7.4`r`n"
        (Get-GampPhpDefault).Paths.Branch | Should -Be '7.4'
        Set-TestIni "[php]`r`ndefault = 8.6`r`n"
        (Get-GampPhpDefault).Paths.Branch | Should -Be '8.2'
        $script:GampWarnings | Should -Match '8\.6'
    }

    It 'current suit la branche par défaut et ne touche pas un vrai dossier' {
        $a = New-FakePhp '7.4'; $b = New-FakePhp '8.2'
        $link = Join-Path $a.Base 'current'
        Set-GampPhpCurrent $link $a.Dir
        (Get-Item $link).Target | Should -Be $a.Dir
        Set-GampPhpCurrent $link $b.Dir
        (Get-Item $link).Target | Should -Be $b.Dir
        Test-Path -LiteralPath $a.Dir | Should -BeTrue -Because 'réorienter la jonction ne supprime pas la cible'
        [IO.Directory]::Delete($link)
        New-Item -ItemType Directory -Path $link | Out-Null
        { Set-GampPhpCurrent $link $b.Dir } | Should -Throw -ExpectedMessage '*jonction*'
    }

    It 'un lanceur par branche ; ceux de gamp devenus inutiles sont supprimés, les autres gardés' {
        $a = New-FakePhp '7.4'
        Set-Content -LiteralPath (Join-Path $a.Base 'php5.6.cmd') -Value "$script:GampShimMarker`r`n@echo vieux"
        Set-Content -LiteralPath (Join-Path $a.Base 'php9.9.cmd') -Value '@echo à moi'
        Update-GampPhpShim | Should -Be @('7.4')
        Get-Content -LiteralPath $a.Shim | Should -Contain '@"%~dp0php-7.4\php.exe" %*'
        Test-Path -LiteralPath (Join-Path $a.Base 'php5.6.cmd') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $a.Base 'php9.9.cmd') | Should -BeTrue
    }

    It 'fragment Apache : php-cgi de la branche par défaut, chemin protégé pour mod_fcgid' {
        $b = New-FakePhp '8.2'
        $conf = New-GampPhpApacheFragment (Get-GampApachePath '2.4') (Get-GampPhpDefault)
        $conf | Should -Match ([regex]::Escape("FcgidWrapper `"\`"$(ConvertTo-GampSlashPath $b.Cgi)\`"`" .php"))
        $conf | Should -Match 'Options \+ExecCGI'
        $conf | Should -Match 'SetHandler fcgid-script'
        $conf | Should -Match 'FcgidInitialEnv SystemRoot'
    }
}

Describe 'Retrait d''une extension PECL' {
    BeforeEach {
        Remove-Item -LiteralPath (Join-Path $root 'bin\php') -Recurse -Force -ErrorAction SilentlyContinue
        Set-TestIni "[php.extensions]`r`nenabled = curl, imagick, apcu`r`n"
    }
    AfterEach { Remove-Item -LiteralPath (Join-Path $root 'gamp.ini') -ErrorAction SilentlyContinue }

    It 'supprime ses fichiers sauf ceux partagés, la sort de enabled si plus aucune branche ne l''a' {
        $p = New-FakePhp '8.2' @('imagick', 'apcu')
        foreach ($f in 'CORE_RL_a_.dll', 'commun.dll') { New-Item -ItemType File -Path (Join-Path $p.Dir $f) -Force | Out-Null }
        $m = Read-GampComponentMarker $p.Dir
        $m['extensions'] = [ordered]@{
            imagick = [ordered]@{ version = '3.8.1'; files = @('ext\php_imagick.dll', 'CORE_RL_a_.dll', 'commun.dll') }
            apcu    = [ordered]@{ version = '5.1.28'; files = @('ext\php_apcu.dll', 'commun.dll') }
        }
        Write-GampComponentMarker $p.Dir $m
        Mock Invoke-GampPhpChange { & $Action; [pscustomobject]@{ Sync = [ordered]@{ apache = 'absent' } } }
        Mock Update-GampPhpIni { }
        $r = Remove-GampPhpExtension 'imagick' '8.2'
        $r.removed | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $p.Ext 'php_imagick.dll') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $p.Dir 'CORE_RL_a_.dll') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $p.Dir 'commun.dll') | Should -BeTrue -Because 'apcu l''utilise aussi'
        (Read-GampComponentMarker $p.Dir)['extensions'].Keys | Should -Be @('apcu')
        Get-GampPhpExtensionSetting '8.2' | Should -Be @('curl', 'apcu')
    }

    It 'refuse une extension livrée avec PHP' {
        [void] (New-FakePhp '8.2' @('curl'))
        { Remove-GampPhpExtension 'curl' '8.2' } | Should -Throw -ExpectedMessage '*PECL*'
    }
}

Describe 'Extensions PECL' {
    BeforeAll {
        $script:GampWebCache = @{}
        $base = $script:GampPeclBase
        $script:GampWebCache["${base}redis/"] = '<a href="6.3.0/">6.3.0/</a> <a href="6.4.0RC3/">6.4.0RC3/</a> <a href="6.2.0/">6.2.0/</a>'
        $script:GampWebCache["${base}redis/6.3.0/"] = '<a href="php_redis-6.3.0-8.5-nts-vs17-x64.zip">x</a>'
        $script:GampWebCache["${base}redis/6.2.0/"] = '<a href="php_redis-6.2.0-8.4-nts-vs17-x64.zip">x</a>'
        $script:GampWebCache["${base}redis/6.4.0RC3/"] = '<a href="php_redis-6.4.0rc3-8.6-nts-vs18-x64.zip">x</a>'
    }

    It 'versions stables d''abord, préversions ensuite' {
        Get-GampPeclVersion 'redis' | Should -Be @('6.3.0', '6.2.0', '6.4.0RC3')
    }

    It 'prend la version stable la plus récente qui a un build pour la branche' {
        $r = Resolve-GampPeclRelease 'redis' '8.4' 'vs17'
        $r.version | Should -Be '6.2.0'
        $r.url | Should -Be "$($script:GampPeclBase)redis/6.2.0/php_redis-6.2.0-8.4-nts-vs17-x64.zip"
    }

    It 'à défaut de stable, une préversion (nom de fichier en minuscules)' {
        (Resolve-GampPeclRelease 'redis' '8.6' 'vs18').fileName | Should -Be 'php_redis-6.4.0rc3-8.6-nts-vs18-x64.zip'
    }

    It 'aucun build pour la branche : erreur claire' {
        { Resolve-GampPeclRelease 'redis' '7.4' 'vc15' } | Should -Throw -ExpectedMessage '*PHP 7.4*'
    }
}

Describe 'PHP installé et servi par Apache (fcgid)' -Tag 'Integration' {
    BeforeAll {
        Remove-Item -LiteralPath (Join-Path $root 'bin\php') -Recurse -Force -ErrorAction SilentlyContinue
        $script:port = 18000 + (Get-Random -Maximum 1000)
        while (Get-GampPortOwner $port) { $script:port++ }
        Set-TestIni "[apache]`r`nhttp_port = $port`r`nhttps_port = $($port + 1000)`r`nservice = gamp-apache-test-$(Get-Random)`r`n"
        New-Item -ItemType Directory -Path (Join-Path $root 'www') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $root 'www\info.php') -Value '<?php echo PHP_SAPI, " ", PHP_VERSION, " ", extension_loaded("xdebug") ? "xdebug" : "-", " ", bin2hex(random_bytes(2));'
    }

    It 'installe PHP : php.ini valide, current, lanceur, cacert' {
        $r = Invoke-GampProcess $root @('php', 'install')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $r.Json.data.action | Should -Be 'installed'
        $branch = $r.Json.data.branch
        $p = Get-GampPhpPath $branch
        (& (Join-Path $p.Current 'php.exe') -r 'echo php_ini_loaded_file();') | Should -BeIn @($p.Ini, (Join-Path $p.Current 'php.ini')) -Because 'php.exe lancé par la jonction current'
        Test-Path -LiteralPath $p.Shim | Should -BeTrue
        Test-Path -LiteralPath $p.Cacert | Should -BeTrue
        (Invoke-GampProcess $root @('php', 'install')).Json.data.action | Should -Be 'unchanged'
    }

    It 'installe Xdebug depuis PECL et le charge' {
        $r = Invoke-GampProcess $root @('php', 'extension', 'install', 'xdebug')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $r.Json.data.loaded | Should -BeTrue
    }

    It 'Apache exécute PHP par fcgid' {
        $r = Invoke-GampProcess $root @('apache', 'install')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $p = Start-Process ([Environment]::ProcessPath) -ArgumentList @('-NoProfile', '-File', "`"$root\bin\gamp\gamp.ps1`"", 'apache', 'run') -PassThru -WindowStyle Hidden
        try {
            $body = $null
            for ($i = 0; $i -lt 60 -and -not $body; $i++) {
                Start-Sleep -Milliseconds 250
                try { $body = (Invoke-WebRequest "http://127.0.0.1:$port/info.php" -TimeoutSec 10).Content } catch { }
            }
            "$body" | Should -Match '^cgi-fcgi \d+\.\d+\.\d+ xdebug [0-9a-f]{4}$'
        } finally {
            Get-Process httpd, php-cgi -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root) } | Stop-Process -Force
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }

    It 'sites : <dossier>.localhost par le catch-all, hôte dédié avec sous-dossier public' {
        foreach ($d in 'app\public', 'autre') { New-Item -ItemType Directory -Path (Join-Path $root "www\$d") -Force | Out-Null }
        Set-Content -LiteralPath (Join-Path $root 'www\app\index.php') -Value '<?php echo "racine";'
        Set-Content -LiteralPath (Join-Path $root 'www\app\public\index.php') -Value '<?php echo "public ", $_SERVER["DOCUMENT_ROOT"];'
        Set-Content -LiteralPath (Join-Path $root 'www\autre\index.php') -Value '<?php echo "autre ", $_SERVER["DOCUMENT_ROOT"];'
        $r = Invoke-GampProcess $root @('site', 'set', 'app', 'root', 'public')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $p = Start-Process ([Environment]::ProcessPath) -ArgumentList @('-NoProfile', '-File', "`"$root\bin\gamp\gamp.ps1`"", 'apache', 'run') -PassThru -WindowStyle Hidden
        try {
            $get = { param($h) try { (Invoke-WebRequest "http://127.0.0.1:$port/" -Headers @{ Host = "$h`:$port" } -TimeoutSec 10).Content } catch { $null } }
            $body = $null
            for ($i = 0; $i -lt 60 -and -not $body; $i++) { Start-Sleep -Milliseconds 250; $body = & $get 'app.localhost' }
            $slash = ConvertTo-GampSlashPath $root
            $body | Should -Be "public $slash/www/app/public"
            & $get 'autre.localhost' | Should -Be "autre $slash/www/autre"
            & $get 'localhost' | Should -Not -BeNullOrEmpty
        } finally {
            Get-Process httpd, php-cgi -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root) } | Stop-Process -Force
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }
}
