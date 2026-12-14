# Commandes de téléchargement : versions disponibles et récupération d'un fichier dans le cache (tmp/downloads).
# L'installation des composants (étapes suivantes) s'appuie sur ces mêmes fonctions.

$script:GampSourceNames = @((Get-GampSource).Name)

Register-GampCommand -Name 'download list' -ReadOnly `
    -Summary 'Versions disponibles d''un composant (sans argument : composants téléchargeables)' `
    -Parameters @(
        @{ Name = 'component'; Positional = $true; Values = $script:GampSourceNames; Description = 'Composant, ex : php' }
    ) `
    -Examples @('gamp download list', 'gamp download list php', 'gamp download list mariadb --json') `
    -Handler {
        param($p, $ctx)
        if (-not $p.Contains('component')) {
            return @(Get-GampSource | ForEach-Object { [ordered]@{ component = $_.Name; summary = $_.Summary; default = $_.DefaultSpec; page = $_.Page } })
        }
        $src = Get-GampSource $p.component
        [ordered]@{ component = $src.Name; default = $src.DefaultSpec; page = $src.Page; versions = @(& $src.List) }
    } `
    -Format {
        param($d)
        if ($d -is [System.Collections.IDictionary]) {
            "$($d.component) (par défaut : $($d.default))"
            foreach ($v in $d.versions) {
                $extra = @($(if ($v.Contains('status')) { $v.status }), $(if ($v.Contains('eol') -and $v.eol) { "fin de support $($v.eol)" })) | Where-Object { $_ }
                '  {0,-8} {1,-12} {2}' -f $v.branch, $(if ($v.Contains('version')) { $v.version } else { '' }), ($extra -join ', ')
            }
            return
        }
        foreach ($s in $d) { '  {0,-12} {1} (par défaut : {2})' -f $s.component, $s.summary, $s.default }
        ''
        'Versions d''un composant : gamp download list <composant>'
    }

Register-GampCommand -Name 'download get' `
    -Summary 'Télécharge un composant dans le cache et vérifie le fichier' `
    -Description 'Le fichier est gardé dans tmp/downloads et réutilisé ensuite. Si le téléchargement automatique échoue, gamp ouvre la page et attend le fichier dans le dossier Téléchargements ; avec --json, l''erreur download_failed indique où déposer le fichier.' `
    -Parameters @(
        @{ Name = 'component'; Positional = $true; Required = $true; Values = $script:GampSourceNames; Description = 'Composant, ex : php' }
        @{ Name = 'version'; Positional = $true; Description = 'latest, lts (mariadb), une branche (8.2) ou une version (8.2.30) ; défaut propre au composant' }
        @{ Name = 'force'; Type = 'switch'; Description = 'Retélécharge même si le fichier est déjà dans le cache' }
    ) `
    -Examples @('gamp download get php 8.2', 'gamp download get mariadb', 'gamp download get apache --json') `
    -Handler {
        param($p, $ctx)
        $release = Resolve-GampRelease $p.component $(if ($p.Contains('version')) { $p.version })
        $saved = Save-GampDownload $release -Force:([bool] $p['force']) -Interactive:(Test-GampInteractive $ctx.Globals)
        [ordered]@{
            component    = $release.source
            version      = $release.version
            branch       = $release.branch
            fileName     = $release.fileName
            path         = $saved.path
            origin       = $saved.origin
            verification = $saved.verification
            url          = $release.url
        }
    } `
    -Format {
        param($d)
        $origin = @{ cache = 'déjà dans le cache'; download = 'téléchargé'; manual = 'reçu manuellement' }[$d.origin]
        "$($d.component) $($d.version) : $($d.path) ($origin, vérification : $($d.verification))"
    }
