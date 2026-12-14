# Commandes PHP.

Register-GampCommand -Name 'php list' -ReadOnly `
    -Summary 'Branches de PHP installées et branche par défaut' `
    -Handler {
        param($p, $ctx)
        $default = Get-GampPhpDefault
        [ordered]@{
            setting  = Get-GampSetting 'php' 'default' 'latest'
            default  = if ($default) { $default.Paths.Branch } else { $null }
            branches = @(Get-GampPhpInstalled | ForEach-Object {
                    [ordered]@{
                        branch     = $_.Paths.Branch
                        version    = $_.Marker['version']
                        default    = $default -and $_.Paths.Branch -eq $default.Paths.Branch
                        extensions = @(if ($_.Marker['extensions'] -is [System.Collections.IDictionary]) { $_.Marker['extensions'].Keys })
                        path       = $_.Paths.Dir
                    }
                })
        }
    } `
    -Format {
        param($d)
        if (-not $d.branches.Count) { return 'Aucune branche de PHP installée : gamp php install' }
        $lines = foreach ($b in $d.branches) {
            $ext = if ($b.extensions.Count) { "  + $($b.extensions -join ', ')" } else { '' }
            "{0} PHP {1,-5} {2,-8}{3}" -f $(if ($b.default) { '*' } else { ' ' }), $b.branch, $b.version, $ext
        }
        (@($lines) + '' + "* branche par défaut ([php] default = $($d.setting))") -join "`n"
    }

Register-GampCommand -Name 'php install' `
    -Summary 'Installe ou met à jour une branche de PHP (build NTS)' `
    -Description 'Télécharge la dernière version de la branche, l''installe dans bin/php/php-<branche>, génère son php.ini depuis gamp.ini. Mise à jour : Apache est arrêté le temps de l''échange ; les extensions installées par gamp sont reprises.' `
    -Parameters @(
        @{ Name = 'version'; Positional = $true; Description = 'latest (défaut), une branche (8.2) ou une version (8.2.30)' }
        @{ Name = 'force'; Type = 'switch'; Description = 'Réinstalle même si la version est déjà en place' }
    ) `
    -Examples @('gamp php install', 'gamp php install 8.2', 'gamp php install 7.4.33') `
    -Handler {
        param($p, $ctx)
        Install-GampPhp -Version $(if ($p.Contains('version')) { $p.version }) -Force:([bool] $p['force']) -Interactive:(Test-GampInteractive $ctx.Globals)
    } `
    -Format {
        param($d)
        switch ($d.action) {
            'unchanged' { "PHP $($d.version) est déjà installé ($($d.path))." }
            'upgraded' { "PHP $($d.branch) mis à jour : $($d.previous) -> $($d.version)." }
            'reinstalled' { "PHP $($d.version) réinstallé (extensions de gamp reprises)." }
            default { "PHP $($d.version) installé dans $($d.path). Branche par défaut : $($d.default)." }
        }
    }

Register-GampCommand -Name 'php remove' `
    -Summary 'Supprime une branche de PHP installée par gamp' `
    -Parameters @(@{ Name = 'branch'; Positional = $true; Required = $true; Choices = { Get-GampPhpBranchName }; Description = 'Branche, ex : 7.4' }) `
    -Examples @('gamp php remove 7.4') `
    -Handler { param($p, $ctx) Remove-GampPhp $p.branch } `
    -Format { param($d) "PHP $($d.branch) supprimé." }

Register-GampCommand -Name 'php use' `
    -Summary 'Change la branche de PHP par défaut (php du terminal et sites sans réglage)' `
    -Parameters @(@{ Name = 'branch'; Positional = $true; Required = $true; Choices = { @(Get-GampPhpBranchName) + 'latest' }; Description = 'Branche installée, ou latest (la plus récente)' }) `
    -Examples @('gamp php use 8.2', 'gamp php use latest') `
    -Handler { param($p, $ctx) Set-GampPhpDefault $p.branch } `
    -Format { param($d) "Branche de PHP par défaut : $($d.default)$(if ($d.apache -eq 'restarted') { ' (Apache redémarré)' })." }

Register-GampCommand -Name 'php config' `
    -Summary 'Régénère le php.ini depuis gamp.ini (une branche ou toutes)' `
    -Description 'À lancer après avoir modifié [php.ini] ou [php.extensions] dans gamp.ini. Chaque php.ini est testé par PHP avant d''être mis en place ; Apache est redémarré s''il tourne.' `
    -Parameters @(@{ Name = 'branch'; Positional = $true; Choices = { Get-GampPhpBranchName }; Description = 'Branche ; défaut : toutes' }) `
    -Examples @('gamp php config', 'gamp php config 8.2') `
    -Handler { param($p, $ctx) Update-GampPhpConfig $(if ($p.Contains('branch')) { $p.branch }) } `
    -Format {
        param($d)
        $lines = foreach ($b in $d.branches) { "PHP $($b.branch) : $($b.ini)" }
        (@($lines) + $(if ($d.apache -eq 'restarted') { 'Apache redémarré.' })) -join "`n"
    }

Register-GampCommand -Name 'php cacert' `
    -Summary 'Met à jour bin/php/cacert.pem (certificats racines de curl.se)' `
    -Handler { param($p, $ctx) Update-GampPhpCacert -Interactive:(Test-GampInteractive $ctx.Globals) } `
    -Format { param($d) "cacert.pem à jour : $($d.path)" }

Register-GampCommand -Name 'php extension install' `
    -Summary 'Installe une extension PECL (xdebug, imagick, apcu, redis...) dans une branche' `
    -Description 'Télécharge le build Windows (NTS x64) depuis downloads.php.net/~windows/pecl, l''installe et l''ajoute à [php.extensions] enabled. Version stable la plus récente compatible avec la branche, sauf --version.' `
    -Parameters @(
        @{ Name = 'name'; Positional = $true; Required = $true; Description = 'Nom de l''extension, ex : xdebug' }
        @{ Name = 'branch'; Positional = $true; Choices = { Get-GampPhpBranchName }; Description = 'Branche de PHP ; défaut : branche par défaut' }
        @{ Name = 'version'; Description = 'Version précise de l''extension' }
    ) `
    -Examples @('gamp php extension install xdebug', 'gamp php extension install imagick 8.2') `
    -Handler {
        param($p, $ctx)
        Install-GampPhpExtension -Name $p.name -Branch $(if ($p.Contains('branch')) { $p.branch }) -Version $(if ($p.Contains('version')) { $p.version }) -Interactive:(Test-GampInteractive $ctx.Globals)
    } `
    -Format { param($d) "$($d.extension) $($d.version) installée pour PHP $($d.branch)$(if (-not $d.loaded) { ' (non chargée : voir les avertissements)' })." }

Register-GampCommand -Name 'php extension list' -ReadOnly `
    -Summary 'Extensions d''une branche : intégrées, livrées, installées par gamp ; activées ou non' `
    -Parameters @(@{ Name = 'branch'; Positional = $true; Choices = { Get-GampPhpBranchName }; Description = 'Branche de PHP ; défaut : branche par défaut' }) `
    -Examples @('gamp php extension list', 'gamp php extension list 7.4') `
    -Handler { param($p, $ctx) Get-GampPhpExtensionInfo $(if ($p.Contains('branch')) { $p.branch }) } `
    -Format {
        param($d)
        $label = @{ always = 'toujours'; enabled = 'activée'; available = 'disponible'; missing = 'ABSENTE' }
        $src = @{ builtin = 'intégrée'; bundled = 'livrée'; pecl = 'PECL'; missing = '' }
        $lines = foreach ($e in $d.extensions) { '{0,-16} {1,-11} {2}{3}' -f $e.name, $label[$e.state], $src[$e.source], $(if ($e.version) { " $($e.version)" }) }
        (@("PHP $($d.branch)") + $lines) -join "`n"
    }

Register-GampCommand -Name 'php extension remove' `
    -Summary 'Retire une extension installée par gamp (PECL) d''une branche' `
    -Parameters @(
        @{ Name = 'name'; Positional = $true; Required = $true; Description = 'Nom de l''extension, ex : imagick' }
        @{ Name = 'branch'; Positional = $true; Choices = { Get-GampPhpBranchName }; Description = 'Branche de PHP ; défaut : branche par défaut' }
    ) `
    -Examples @('gamp php extension remove imagick 8.2') `
    -Handler { param($p, $ctx) Remove-GampPhpExtension -Name $p.name -Branch $(if ($p.Contains('branch')) { $p.branch }) } `
    -Format { param($d) "$($d.extension) retirée de PHP $($d.branch)." }
