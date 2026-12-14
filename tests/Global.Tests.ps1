# Commandes globales : PATH, options, plan de mise à jour, journaux (hors ligne), puis installation guidée sans console,
# rejouée, status, upgrade --dry-run et doctor (tag Integration : Internet requis).

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile -WithCommands) { . $f.FullName }
    $script:root = New-GampTestRoot -WithSpace
    $script:GampHome = Join-Path $root 'bin\gamp'

    function Set-TestIni { param([string] $Text) [IO.File]::WriteAllText((Join-Path $root 'gamp.ini'), $Text) }
}

AfterAll {
    Get-Process httpd, php-cgi, mailpit -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root) } | Stop-Process -Force
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'PATH de l''utilisateur (valeurs seulement, le registre n''est pas touché)' {
    It 'ajoute à la fin ce qui manque, sans doublon ni réordonnancement' {
        $v = Add-GampPathValue '%USERPROFILE%\bin;C:\Outils\;' @('C:\gamp', 'c:\outils')
        $v | Should -BeExactly '%USERPROFILE%\bin;C:\Outils\;C:\gamp'
        Add-GampPathValue '' @('C:\gamp') | Should -BeExactly 'C:\gamp'
    }

    It 'retire seulement les dossiers de gamp' {
        Remove-GampPathValue 'C:\a;C:\gamp\;C:\gamp\bin\php\current;C:\b' @('C:\gamp', 'C:\gamp\bin\php\current') | Should -BeExactly 'C:\a;C:\b'
    }

    It 'dossiers ajoutés : gamp, php courant, client MariaDB actif' {
        Get-GampPathEntry | Should -Be @($root, (Join-Path $root 'bin\php\current'), (Join-Path $root 'bin\mariadb\current\bin'))
    }
}

Describe 'Options et plan de mise à jour' {
    It 'distingue une option absente d''une option à false' {
        Test-GampOptionGiven @('install', '--mariadb') 'mariadb' | Should -BeTrue
        Test-GampOptionGiven @('install', '--mariadb=false') 'mariadb' | Should -BeTrue
        Test-GampOptionGiven @('install', '--mariadb-service') 'mariadb' | Should -BeFalse
    }

    It 'compare chaque branche installée à la dernière version de sa branche' {
        $p = Get-GampPhpPath '8.2'
        New-Item -ItemType Directory -Path $p.Dir -Force | Out-Null
        Write-GampComponentMarker $p.Dir ([ordered]@{ component = 'php'; version = '8.2.1'; branch = '8.2' })
        $q = Get-GampPhpPath '7.4'
        New-Item -ItemType Directory -Path $q.Dir -Force | Out-Null
        Write-GampComponentMarker $q.Dir ([ordered]@{ component = 'php'; version = '7.4.33'; branch = '7.4' })
        try {
            Mock Resolve-GampRelease { [pscustomobject]@{ version = if ($Spec -eq '8.2') { '8.2.9' } else { '7.4.33' } } }
            $plan = @(Get-GampUpgradePlan 'php')
            $plan.Count | Should -Be 2
            ($plan | Where-Object branch -EQ '8.2').update | Should -BeTrue
            ($plan | Where-Object branch -EQ '8.2').latest | Should -Be '8.2.9'
            ($plan | Where-Object branch -EQ '7.4').update | Should -BeFalse
        } finally { Remove-Item -LiteralPath (Get-GampPhpBase) -Recurse -Force }
    }

    It 'une source injoignable est signalée sans bloquer les autres' {
        $p = Get-GampPhpPath '8.2'
        New-Item -ItemType Directory -Path $p.Dir -Force | Out-Null
        Write-GampComponentMarker $p.Dir ([ordered]@{ component = 'php'; version = '8.2.1'; branch = '8.2' })
        try {
            Mock Resolve-GampRelease { throw (New-GampError network_error 'hors ligne') }
            $plan = @(Get-GampUpgradePlan 'php')
            $plan[0].error | Should -Be 'hors ligne'
            $plan[0].update | Should -BeFalse
        } finally { Remove-Item -LiteralPath (Get-GampPhpBase) -Recurse -Force }
    }
}

Describe 'Journaux' {
    It 'fichiers d''Apache et de MariaDB dans logs/' {
        Get-GampLogFile 'apache' | Should -Be (Join-Path $root 'logs\apache-error.log')
        Get-GampLogFile 'access' | Should -Be (Join-Path $root 'logs\apache-access.log')
        Get-GampLogFile 'mariadb' | Should -Be (Join-Path $root 'logs\mariadb-error.log')
    }

    It 'journal de PHP : error_log de [php.ini] pour la branche' {
        Get-GampLogFile 'php' '7.4' | Should -Be (Join-Path $root 'logs\php-7.4_errors.log')
    }
}

Describe 'Installation guidée sans console, rejouée' -Tag 'Integration' {
    BeforeAll {
        $script:port = 18000 + (Get-Random -Maximum 1000)
        while ((Get-GampPortOwner $port) -or (Get-GampPortOwner ($port + 1000))) { $script:port++ }
        Set-TestIni "[apache]`r`nhttp_port = $port`r`nhttps_port = $($port + 1000)`r`nservice = gamp-apache-test-$(Get-Random)`r`n[mailpit]`r`nsmtp_port = $($port + 2)`r`nhttp_port = $($port + 3)`r`n"
    }

    It 'installe Apache, PHP et Mailpit, sans étape administrateur' {
        $r = Invoke-GampProcess $root @('install', '--mailpit', '--no-elevate')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $r.Json.data.steps.apache | Should -Be 'installed'
        @($r.Json.data.steps.php.Values) | Should -Be @('installed')
        $r.Json.data.steps.mailpit | Should -Be 'installed'
        $r.Json.data.steps.Contains('system') | Should -BeFalse
        $r.Json.data.status.php.default | Should -Not -BeNullOrEmpty
    }

    It 'rejouée : tout est déjà en place' {
        $r = Invoke-GampProcess $root @('install', '--mailpit', '--no-elevate')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $r.Json.data.steps.apache | Should -Be 'present'
        $r.Json.data.steps.mailpit | Should -Be 'present'
    }

    It 'upgrade --dry-run : tout est à jour' {
        $r = Invoke-GampProcess $root @('upgrade', '--dry-run')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        @($r.Json.data.components | Where-Object { $_.update }).Count | Should -Be 0
        @($r.Json.data.components.component) | Should -Contain 'apache'
    }

    It 'doctor : aucune erreur, services absents signalés' {
        $r = Invoke-GampProcess $root @('doctor')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $r.Json.data.errors | Should -Be 0 -Because (($r.Json.data.checks | Where-Object status -EQ 'error' | ForEach-Object message) -join ' / ')
        ($r.Json.data.checks | Where-Object id -EQ 'apache.service').status | Should -Be 'warning'
    }

    It 'start sans service : signalé, pas en erreur' {
        $r = Invoke-GampProcess $root @('start')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $r.Json.data.apache | Should -Be 'no-service'
    }
}
