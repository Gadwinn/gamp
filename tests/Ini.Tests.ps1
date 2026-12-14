BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile) { . $f.FullName }

    function New-Lines([string] $Text) {
        # Virgule : renvoyer la liste elle-même, pas ses éléments
        , [System.Collections.Generic.List[string]]::new([string[]] ($Text.Trim("`n") -split "`n"))
    }
}

Describe 'Split-GampIniSectionName' {
    It 'découpe sur les points et accepte les segments entre guillemets' {
        (Split-GampIniSectionName 'php.ini') -join '|' | Should -Be 'php|ini'
        (Split-GampIniSectionName 'sites."www.exemple.com"') -join '|' | Should -Be 'sites|www.exemple.com'
    }
    It 'refuse un nom invalide' {
        Split-GampIniSectionName 'php..ini' | Should -BeNullOrEmpty
        Split-GampIniSectionName 'a b' | Should -BeNullOrEmpty
        Split-GampIniSectionName 'php.' | Should -BeNullOrEmpty
    }
    It 'reformate avec des guillemets seulement si nécessaire' {
        Format-GampIniSectionName @('sites', 'www.exemple.com') | Should -Be 'sites."www.exemple.com"'
        Format-GampIniSectionName @('php', 'ini') | Should -Be 'php.ini'
    }
}

Describe 'ConvertFrom-GampIni' {
    BeforeAll {
        $script:sample = @(
            '; commentaire'
            '[php]'
            'default = 8.6'
            '[php.ini]'
            'date.timezone = "Europe/Paris"'
            ';memory_limit = 512M'
            '; memory_limit = pas une option'
            '[sites."www.exemple.com"]'
            'php = 8.2'
        )
    }
    It 'imbrique les sections et garde les clés littérales' {
        $c = ConvertFrom-GampIni $sample
        $c.php.default | Should -Be '8.6'
        $c.php.ini['date.timezone'] | Should -Be 'Europe/Paris'
        $c.sites['www.exemple.com'].php | Should -Be '8.2'
    }
    It 'ignore les options commentées sauf avec -IncludeCommented' {
        (ConvertFrom-GampIni $sample).php.ini.Contains('memory_limit') | Should -BeFalse
        (ConvertFrom-GampIni $sample -IncludeCommented).php.ini.memory_limit | Should -Be '512M'
    }
    It 'refuse une option hors section' {
        { ConvertFrom-GampIni @('a = 1') } | Should -Throw '*hors de toute section*'
    }
    It 'refuse une clé qui est aussi une section' {
        { ConvertFrom-GampIni @('[php]', 'ini = 1', '[php.ini]', 'x = 1') } | Should -Throw '*à la fois une option et une section*'
    }
    It 'refuse une ligne non reconnue' {
        { ConvertFrom-GampIni @('[php]', 'nimporte quoi') } | Should -Throw '*ligne non reconnue*'
    }
}

Describe 'Set-GampIniValue' {
    It 'remplace une option active' {
        $l = New-Lines "[php]`ndefault = 8.2"
        Set-GampIniValue $l @('php') 'default' '8.6' | Should -Be 'updated'
        $l[1] | Should -Be 'default = 8.6'
    }
    It 'décommente une option commentée à sa place' {
        $l = New-Lines "[php.ini]`n; doc`n;memory_limit = 512M`n;post_max_size = 70M"
        Set-GampIniValue $l @('php', 'ini') 'memory_limit' '1G' | Should -Be 'uncommented'
        $l.ToArray() | Should -Be @('[php.ini]', '; doc', 'memory_limit = 1G', ';post_max_size = 70M')
    }
    It "ajoute en fin de section, avant la documentation de la section suivante" {
        $l = New-Lines "[php.ini]`n;memory_limit = 512M`n`n; doc de la suite`n[php.extensions]`n;enabled = curl"
        Set-GampIniValue $l @('php', 'ini') 'xdebug.mode' 'debug' | Should -Be 'added'
        $l.ToArray() | Should -Be @('[php.ini]', ';memory_limit = 512M', 'xdebug.mode = debug', '', '; doc de la suite', '[php.extensions]', ';enabled = curl')
    }
    It 'crée la section si elle manque, avec des guillemets si besoin' {
        $l = New-Lines "[php]`ndefault = 8.6"
        Set-GampIniValue $l @('sites', 'www.exemple.com') 'php' '8.2' | Should -Be 'created'
        $l.ToArray() | Should -Be @('[php]', 'default = 8.6', '', '[sites."www.exemple.com"]', 'php = 8.2')
    }
    It 'met entre guillemets une valeur avec des espaces aux bords' {
        $l = New-Lines "[a]`nx = 1"
        Set-GampIniValue $l @('a') 'x' ' y ' | Out-Null
        $l[1] | Should -Be 'x = " y "'
        (ConvertFrom-GampIni $l.ToArray()).a.x | Should -Be ' y '
    }
}

Describe 'Sync-GampIniFromTemplate' {
    BeforeAll {
        $script:template = @(
            '; en-tête'
            ''
            '[php]'
            '; branche par défaut'
            ';default = latest'
            '; nouvelle option'
            ';newopt = 1'
            ''
            '; doc mariadb'
            '[mariadb]'
            ';port = 3306'
        )
    }
    It 'ajoute options et sections manquantes avec leur documentation, sans toucher aux valeurs' {
        $l = New-Lines "[php]`ndefault = 8.2"
        $added = Sync-GampIniFromTemplate $l $template
        $added | Should -Be @('[mariadb]', '[php] newopt')
        $l.ToArray() | Should -Be @('[php]', 'default = 8.2', '; nouvelle option', ';newopt = 1', '', '; doc mariadb', '[mariadb]', ';port = 3306')
    }
    It 'ne rajoute rien au second passage' {
        $l = New-Lines "[php]`ndefault = 8.2"
        Sync-GampIniFromTemplate $l $template | Out-Null
        Sync-GampIniFromTemplate $l $template | Should -BeNullOrEmpty
    }
}

Describe 'gamp.ini.dist' {
    It 'se lit sans erreur et documente les options principales' {
        $dist = Get-Content "$PSScriptRoot\..\bin\gamp\gamp.ini.dist"
        $c = ConvertFrom-GampIni $dist -IncludeCommented
        $c.php.default | Should -Be 'latest'
        $c.php.ini.memory_limit | Should -Be '512M'
        $c.mariadb.default | Should -Be 'latest'
        $c.Contains('sites') | Should -BeTrue
    }
    It "n'a aucune option active (toutes les valeurs par défaut sont commentées)" {
        $entries = Read-GampIniLine (Get-Content "$PSScriptRoot\..\bin\gamp\gamp.ini.dist")
        @($entries | Where-Object Type -eq 'option') | Should -BeNullOrEmpty
    }
}
