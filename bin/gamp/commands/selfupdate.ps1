# gamp self-update : nouvelle version de gamp depuis les releases GitHub (asset gamp.zip, SHA256 du champ digest).
# Seuls les fichiers de gamp sont remplacés : bin/gamp/ (miroir : un fichier retiré de gamp disparaît) et les fichiers
# à la racine du zip (gamp.cmd, README.md, AGENTS.md). gamp.ini, www/, bin/apache/conf/user/, données : jamais touchés.
# Puis la nouvelle version est lancée une fois : migrations automatiques et nouvelles options de gamp.ini.

$script:GampRepoApi = 'https://api.github.com/repos/Gadwinn/gamp/releases?per_page=100'
$script:GampRepoPage = 'https://github.com/Gadwinn/gamp/releases'

function Get-GampSelfRelease {
    $json = Invoke-GampWebJson $script:GampRepoApi
    @(ConvertFrom-GampGitHubRelease @($json) 'gamp.zip')
}

Register-GampSource -Name 'gamp' -Summary 'gamp lui-même (releases GitHub)' -Page $script:GampRepoPage `
    -List {
        foreach ($r in (Get-GampSelfRelease | Select-Object -First 10)) { [ordered]@{ branch = $r.version -replace '\.\d+$'; version = $r.version } }
    } `
    -Resolve {
        param($Spec)
        $all = @(Get-GampSelfRelease)
        if (-not $all.Count) { throw (New-GampError not_found "Aucune version de gamp publiée sur $script:GampRepoPage") }
        $v = Select-GampVersion @($all.version) $(if ($Spec -eq 'latest') { '' } else { $Spec })
        if (-not $v) { throw (New-GampVersionNotFound 'gamp' $Spec) }
        $r = $all | Where-Object version -EQ $v | Select-Object -First 1
        New-GampRelease -Source 'gamp' -Version $r.version -FileName "gamp-$($r.version).zip" -Url $r.url -Page $script:GampRepoPage -Sha256 $r.sha256
    }

# Copie les fichiers de gamp d'un dossier extrait (Stage) vers la racine ; renvoie les fichiers de la racine copiés.
function Install-GampUpdateFile {
    param([Parameter(Mandatory)][string] $Stage, [Parameter(Mandatory)][string] $Root)
    $r = Invoke-GampNative 'robocopy.exe' @((Join-Path $Stage 'bin\gamp'), (Join-Path $Root 'bin\gamp'), '/MIR', '/R:2', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
    if ($r.ExitCode -ge 8) { throw (New-GampError error "Copie de bin\gamp impossible (robocopy $($r.ExitCode)) : $(($r.Stdout + $r.Stderr).Trim())") }
    foreach ($f in Get-ChildItem -LiteralPath $Stage -File) {
        $target = Join-Path $Root $f.Name
        # gamp.cmd est en cours d'exécution : réécrit seulement s'il change
        if ((Test-Path -LiteralPath $target) -and (Get-FileHash -LiteralPath $target).Hash -eq (Get-FileHash -LiteralPath $f.FullName).Hash) { continue }
        Copy-Item -LiteralPath $f.FullName -Destination $target -Force
        $f.Name
    }
}

# Sauvegarde des fichiers de gamp (avant remplacement), pour revenir en arrière si la copie échoue.
function Save-GampSelfBackup {
    param([Parameter(Mandatory)][string] $Root, [Parameter(Mandatory)][string] $Dir)
    $r = Invoke-GampNative 'robocopy.exe' @((Join-Path $Root 'bin\gamp'), (Join-Path $Dir 'bin\gamp'), '/MIR', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
    if ($r.ExitCode -ge 8) { throw (New-GampError error "Sauvegarde de bin\gamp impossible (robocopy $($r.ExitCode)) : rien n'a été changé.") }
    foreach ($n in 'gamp.cmd', 'README.md', 'AGENTS.md') {
        $f = Join-Path $Root $n
        if (Test-Path -LiteralPath $f) { Copy-Item -LiteralPath $f -Destination (Join-Path $Dir $n) -Force }
    }
}

Register-GampCommand -Name 'self-update' `
    -Summary 'Met à jour gamp lui-même (dernière version publiée sur GitHub)' `
    -Description 'Remplace seulement les fichiers de gamp (bin/gamp, gamp.cmd, README.md, AGENTS.md) : gamp.ini, www/, les composants installés et les données ne sont jamais touchés. Puis migrations automatiques et nouvelles options de gamp.ini (en commentaire). Refusé dans un dépôt git (dossier de développement : git pull). Les composants (Apache, PHP, MariaDB) se mettent à jour avec gamp upgrade.' `
    -Parameters @(
        @{ Name = 'version'; Positional = $true; Description = 'Version précise (défaut : la dernière)' }
        @{ Name = 'check'; Type = 'switch'; Description = 'Dit seulement si une nouvelle version existe' }
        @{ Name = 'force'; Type = 'switch'; Description = 'Réinstalle même si la version est déjà la bonne (ou plus récente)' }
    ) `
    -Examples @('gamp self-update --check', 'gamp self-update', 'gamp self-update 1.2.0') `
    -Handler {
        param($p, $ctx)
        $root = $ctx.Paths.Root
        $current = Get-GampVersionText
        $rel = Resolve-GampRelease 'gamp' $p['version']
        $newer = (ConvertTo-GampVersionKey $rel.version) -gt (ConvertTo-GampVersionKey $current)
        $info = [ordered]@{ current = $current; available = $rel.version; newer = $newer; updated = $false }
        if ($p['check']) { return $info }
        if (-not $newer -and -not $p['force'] -and -not $p['version']) { return $info }
        if ($rel.version -eq $current -and -not $p['force']) { return $info }
        if (Test-Path -LiteralPath (Join-Path $root '.git')) {
            throw (New-GampError usage "Dépôt git ($root) : mettre à jour avec git pull, pas gamp self-update.")
        }

        $interactive = Test-GampInteractive $ctx.Globals
        $zip = Save-GampDownload $rel -Interactive:$interactive
        $work = Join-Path $root 'tmp\self-update'
        if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
        $stage = Join-Path $work 'new'
        Expand-GampZip $zip.path $stage
        $stageVersion = Join-Path $stage 'bin\gamp\VERSION'
        if (-not (Test-Path -LiteralPath (Join-Path $stage 'bin\gamp\gamp.ps1')) -or -not (Test-Path -LiteralPath $stageVersion)) {
            throw (New-GampError source_invalid "Archive inattendue : bin\gamp\gamp.ps1 ou VERSION absent de $($zip.path)")
        }
        if ((Get-Content -LiteralPath $stageVersion -Raw).Trim() -ne $rel.version) {
            throw (New-GampError source_invalid "Archive inattendue : VERSION ne correspond pas à $($rel.version)")
        }

        $backup = Join-Path $work "avant-$current"
        Save-GampSelfBackup $root $backup
        try { $files = @(Install-GampUpdateFile $stage $root) }
        catch {
            [void] (Install-GampUpdateFile $backup $root)
            throw (New-GampError error "Mise à jour annulée, version $current remise en place : $($_.Exception.Message)")
        }

        # Nouvelle version lancée une fois : migrations automatiques, options nouvelles de gamp.ini
        $r = Invoke-GampNative ([Environment]::ProcessPath) @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $root 'bin\gamp\gamp.ps1'), 'version', '--json') -Encoding ([Text.UTF8Encoding]::new($false))
        try { foreach ($w in @((ConvertFrom-Json $r.Stdout -AsHashtable)['warnings'])) { if ($w) { Add-GampWarning $w } } }
        catch { Add-GampWarning "Premier lancement de gamp $($rel.version) : sortie illisible (gamp version pour vérifier)." }
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        $info.updated = $true
        $info.files = $files
        $info
    } `
    -Format {
        param($d)
        if ($d.updated) { "gamp mis à jour : $($d.current) -> $($d.available)." }
        elseif ($d.newer) { "Nouvelle version disponible : $($d.available) (installée : $($d.current)). Mettre à jour : gamp self-update" }
        else { "gamp est à jour ($($d.current) ; dernière publiée : $($d.available))." }
    }
