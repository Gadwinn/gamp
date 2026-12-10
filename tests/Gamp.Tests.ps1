# Tests de bout en bout : gamp.ps1 lancé dans une racine jetable, sortie JSON et codes de sortie.

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    $script:root = New-GampTestRoot
    $script:isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

AfterAll {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'gamp (bout en bout)' {
    It 'sans argument affiche l''aide' {
        $r = Invoke-GampProcess $root @() -Raw
        $r.ExitCode | Should -Be 0
        $r.Stdout | Should -Match 'Commandes :'
    }

    It 'help --json décrit les commandes et leurs droits' {
        $r = Invoke-GampProcess $root @('help')
        $r.ExitCode | Should -Be 0
        $r.Json.ok | Should -BeTrue
        $names = $r.Json.data.commands | ForEach-Object { $_.name }
        $names | Should -Contain 'config set'
        ($r.Json.data.commands | Where-Object name -eq 'admin check').requiresAdmin | Should -BeTrue
        ($r.Json.data.commands | Where-Object name -eq 'config get').readOnly | Should -BeTrue
    }

    It 'help d''une commande donne son usage' {
        $r = Invoke-GampProcess $root @('help', 'config', 'set')
        $r.Json.data.usage | Should -Be 'gamp config set <section> <key> <value>'
        (Invoke-GampProcess $root @('config', 'set', '--help')).Json.data.name | Should -Be 'config set'
    }

    It 'version renvoie la version et la racine' {
        $r = Invoke-GampProcess $root @('version')
        $r.Json.data.version | Should -Be '0.1.0-dev'
        $r.Json.data.root | Should -Be $root
    }

    It 'commande inconnue : code 2 et erreur structurée' {
        $r = Invoke-GampProcess $root @('frobnicate')
        $r.ExitCode | Should -Be 2
        $r.Json.ok | Should -BeFalse
        $r.Json.error.code | Should -Be 'unknown_command'
    }

    It 'config get sans gamp.ini renvoie les valeurs par défaut' {
        $r = Invoke-GampProcess $root @('config', 'get', 'php.ini', 'memory_limit')
        $r.Json.data.value | Should -Be '512M'
        $r.Json.data.source | Should -Be 'default'
        Test-Path "$root\gamp.ini" | Should -BeFalse
    }

    It 'config set crée gamp.ini depuis la référence et conserve les commentaires' {
        $r = Invoke-GampProcess $root @('config', 'set', 'php.ini', 'memory_limit', '1G')
        $r.ExitCode | Should -Be 0
        $r.Json.data.fileCreated | Should -BeTrue
        $r.Json.data.action | Should -Be 'uncommented'
        $text = [IO.File]::ReadAllText("$root\gamp.ini")
        $text | Should -Match "`r`nmemory_limit = 1G`r`n"
        $text | Should -Match ';post_max_size = 70M'
        (Invoke-GampProcess $root @('config', 'get', 'php.ini', 'memory_limit')).Json.data.source | Should -Be 'user'
    }

    It 'config set accepte une section entre guillemets (site avec des points)' {
        $r = Invoke-GampProcess $root @('config', 'set', 'sites."www.exemple.com"', 'php', '8.2')
        $r.ExitCode | Should -Be 0
        $r.Json.warnings | Should -BeNullOrEmpty
        (Invoke-GampProcess $root @('config', 'get', 'sites')).Json.data['www.exemple.com'].php | Should -Be '8.2'
    }

    It 'config set prévient pour une option inconnue de la référence' {
        $r = Invoke-GampProcess $root @('config', 'set', 'apache', 'inventee', 'x')
        $r.ExitCode | Should -Be 0
        $r.Json.warnings.Count | Should -Be 1
    }

    It 'config sync ajoute les options manquantes sans toucher aux valeurs' {
        $ini = "$root\gamp.ini"
        [IO.File]::WriteAllText($ini, "[php]`r`ndefault = 8.2`r`n")
        $r = Invoke-GampProcess $root @('config', 'sync')
        $r.ExitCode | Should -Be 0
        $r.Json.data.added | Should -Contain '[mariadb]'
        (Invoke-GampProcess $root @('config', 'get', 'php', 'default')).Json.data.value | Should -Be '8.2'
        (Invoke-GampProcess $root @('config', 'sync')).Json.data.added | Should -BeNullOrEmpty
    }

    It 'gamp.ini invalide : erreur de configuration explicite' {
        [IO.File]::WriteAllText("$root\gamp.ini", "cle_hors_section = 1`r`n")
        $r = Invoke-GampProcess $root @('config', 'get')
        $r.ExitCode | Should -Be 1
        $r.Json.error.code | Should -Be 'config_invalid'
        Remove-Item "$root\gamp.ini"
    }

    It 'admin check : échoue avec le code 3 sans élévation (ou réussit si déjà admin)' {
        $r = Invoke-GampProcess $root @('admin', 'check', '--no-elevate')
        if ($isAdmin) {
            $r.ExitCode | Should -Be 0
            $r.Json.data.admin | Should -BeTrue
        } else {
            $r.ExitCode | Should -Be 3
            $r.Json.error.code | Should -Be 'admin_required'
        }
    }

    It 'download list sans argument liste les composants téléchargeables (sans réseau)' {
        $r = Invoke-GampProcess $root @('download', 'list')
        $r.ExitCode | Should -Be 0
        $r.Json.data.component | Should -Contain 'php'
        ($r.Json.data | Where-Object component -EQ 'mariadb').default | Should -Be 'lts'
    }

    It 'download get : composant ou version invalide, code 2 sans accès réseau' {
        (Invoke-GampProcess $root @('download', 'get', 'inconnu')).Json.error.code | Should -Be 'invalid_argument'
        $r = Invoke-GampProcess $root @('download', 'get', 'php', 'lts')
        $r.ExitCode | Should -Be 2
        $r.Json.error.code | Should -Be 'invalid_argument'
    }

    It 'en mode texte, les erreurs vont sur stderr et la sortie standard reste vide' {
        $r = Invoke-GampProcess $root @('frobnicate') -Raw
        $r.Stdout | Should -BeNullOrEmpty
        $r.Stderr | Should -Match 'ERREUR'
    }
}
