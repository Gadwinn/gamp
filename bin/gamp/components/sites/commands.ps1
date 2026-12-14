# Commandes des sites.

Register-GampCommand -Name 'site list' -ReadOnly `
    -Summary 'Sites de www/ : adresses, branche PHP, dossier servi' `
    -Handler {
        param($p, $ctx)
        $settings = Get-GampApacheSetting
        $default = Get-GampPhpDefault
        $https = Test-GampHttpsActive
        $paths = Get-GampApachePath
        $cert = if ($https) { Get-GampHttpsCertificateInfo $paths }
        [ordered]@{
            localhost = [ordered]@{ http = Get-GampSiteUrl $settings 'localhost'; https = if ($https) { Get-GampSiteUrl $settings 'localhost' -Https } else { $null } }
            sites     = @(Get-GampSite $paths.Www | ForEach-Object {
                    [ordered]@{
                        name       = $_.Name
                        http       = if ($_.Host) { Get-GampSiteUrl $settings $_.Host } else { $null }
                        https      = if ($_.Host -and $cert -and $_.Host -in $cert.names) { Get-GampSiteUrl $settings $_.Host -Https } else { $null }
                        php        = if ($_.Php) { $_.Php } elseif ($default) { $default.Paths.Branch } else { $null }
                        phpDefault = -not $_.Php
                        root       = $_.DocRoot
                        subdir     = $_.Root
                        configured = $_.Configured
                    }
                })
            httpsPending = @(if ($https) { Get-GampSite $paths.Www -Quiet | Where-Object { $_.Host -and -not ($cert -and $_.Host -in $cert.names) } | ForEach-Object Name })
        }
    } `
    -Format {
        param($d)
        if (-not $d.sites.Count) { return "Aucun dossier dans www/. $($d.localhost.http)" }
        $lines = foreach ($s in $d.sites) {
            $url = if ($s.https) { $s.https } elseif ($s.http) { $s.http } else { '(nom de dossier inutilisable comme adresse)' }
            $php = if ($s.php) { "PHP $($s.php)$(if (-not $s.phpDefault) { ' *' })" } else { '' }
            $root = if ($s.subdir) { "  -> $($s.subdir)" } else { '' }
            "{0,-55} {1,-10}{2}" -f $url, $php, $root
        }
        $notes = @('', '* branche fixée par [sites.<dossier>] php')
        if ($d.httpsPending.Count) { $notes += "Pas encore dans le certificat HTTPS (gamp apache restart) : $($d.httpsPending -join ', ')" }
        (@($lines) + $notes) -join "`n"
    }

Register-GampCommand -Name 'site set' `
    -Summary 'Règle un site : branche PHP ou sous-dossier servi' `
    -Description 'Écrit [sites.<dossier>] dans gamp.ini puis régénère Apache (redémarré s''il tourne en service). Valeur vide : retire le réglage. Le site garde son adresse http(s)://<dossier>.localhost.' `
    -Parameters @(
        @{ Name = 'site'; Positional = $true; Required = $true; Choices = { Get-GampSiteName }; Description = 'Dossier de www/' }
        @{ Name = 'key'; Positional = $true; Required = $true; Choices = { 'php', 'root' }; Description = 'php (branche installée) ou root (sous-dossier servi, ex : public)' }
        @{ Name = 'value'; Positional = $true; Required = $true; Description = 'Valeur ; chaîne vide pour retirer le réglage' }
    ) `
    -Examples @('gamp site set skeleton root public', 'gamp site set iAdapt php 7.4', 'gamp site set iAdapt php ""') `
    -Handler { param($p, $ctx) Set-GampSiteValue $p.site $p.key $p.value } `
    -Format {
        param($d)
        $what = if ($d.value -eq '') { "$($d.key) retiré" } else { "$($d.key) = $($d.value)" }
        "Site $($d.site) : $what$(if ($d.apache -eq 'restarted') { ' (Apache redémarré)' })."
    }

Register-GampCommand -Name 'site remove' `
    -Summary 'Retire les réglages d''un site de gamp.ini (le dossier n''est jamais touché)' `
    -Parameters @(@{ Name = 'site'; Positional = $true; Required = $true; Choices = { Get-GampSiteName }; Description = 'Dossier de www/' }) `
    -Examples @('gamp site remove skeleton') `
    -Handler { param($p, $ctx) Remove-GampSite $p.site } `
    -Format { param($d) "Réglages du site $($d.site) retirés ; il reste servi en <dossier>.localhost avec la branche par défaut." }
