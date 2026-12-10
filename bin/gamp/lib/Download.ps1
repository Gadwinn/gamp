# Accès web et téléchargements : cache dans tmp/downloads, vérification (SHA256 ou signature), mode guidé.
# Mode guidé : si le téléchargement automatique échoue, gamp ouvre la page et surveille le dossier Téléchargements
# (interactif), ou explique où déposer le fichier (--json, scripts) ; le fichier déposé dans le cache est repris tel quel.

$script:GampWebCache = @{}

function Get-GampUserAgent {
    # User-agent propre : certains sites (Apache Lounge) redirigent celui de PowerShell
    $version = (Get-Content -LiteralPath (Get-GampPath).Version -Raw).Trim()
    "gamp/$version (+https://github.com/Gadwinn/gamp)"
}

function Get-GampDownloadDir {
    $dir = Join-Path (Get-GampPath).Root 'tmp\downloads'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $dir
}

# Dossier Téléchargements de l'utilisateur (déplaçable dans Windows : lu dans le registre).
function Get-GampUserDownloadDir {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
    $value = (Get-ItemProperty -LiteralPath $key -Name '{374DE290-123F-4565-9164-39C4925E467B}' -ErrorAction SilentlyContinue).'{374DE290-123F-4565-9164-39C4925E467B}'
    if ($value) { return [Environment]::ExpandEnvironmentVariables($value) }
    Join-Path $env:USERPROFILE 'Downloads'
}

# Contenu texte d'une URL, gardé en mémoire le temps de la commande. AllowNotFound : $null si 403/404.
function Invoke-GampWebRequest {
    param([Parameter(Mandatory)][string] $Uri, [switch] $AllowNotFound)
    if ($script:GampWebCache.ContainsKey($Uri)) { return $script:GampWebCache[$Uri] }
    $ProgressPreference = 'SilentlyContinue'
    try {
        $r = Invoke-WebRequest -Uri $Uri -UserAgent (Get-GampUserAgent) -TimeoutSec 60 -SkipHttpErrorCheck
    } catch {
        throw (New-GampError network_error "Impossible de joindre $Uri : $($_.Exception.Message)" ([ordered]@{ url = $Uri }))
    }
    $status = [int] $r.StatusCode
    if ($status -in 403, 404 -and $AllowNotFound) { return $null }
    if ($status -ge 400) {
        throw (New-GampError network_error "Réponse HTTP $status pour $Uri" ([ordered]@{ url = $Uri; status = $status }))
    }
    $text = if ($r.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($r.Content) } else { [string] $r.Content }
    $script:GampWebCache[$Uri] = $text
    $text
}

# Existence d'un fichier distant (requête HEAD) : $true si 2xx.
function Test-GampWebResource {
    param([Parameter(Mandatory)][string] $Uri)
    $ProgressPreference = 'SilentlyContinue'
    try { $r = Invoke-WebRequest -Uri $Uri -Method Head -UserAgent (Get-GampUserAgent) -TimeoutSec 60 -SkipHttpErrorCheck }
    catch { throw (New-GampError network_error "Impossible de joindre $Uri : $($_.Exception.Message)" ([ordered]@{ url = $Uri })) }
    [int] $r.StatusCode -lt 300
}

function Invoke-GampWebJson {
    param([Parameter(Mandatory)][string] $Uri, [switch] $AllowNotFound)
    $text = Invoke-GampWebRequest $Uri -AllowNotFound:$AllowNotFound
    if ($null -eq $text) { return $null }
    try { , ($text | ConvertFrom-Json -AsHashtable -Depth 64) }
    catch { throw (New-GampError source_invalid "Réponse JSON illisible : $Uri" ([ordered]@{ url = $Uri })) }
}

function Invoke-GampHttpDownload {
    param([Parameter(Mandatory)][string] $Uri, [Parameter(Mandatory)][string] $OutFile, [switch] $ShowProgress)
    $ProgressPreference = if ($ShowProgress) { 'Continue' } else { 'SilentlyContinue' }
    Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UserAgent (Get-GampUserAgent) -TimeoutSec 3600
}

# Vérifie un fichier téléchargé : @{ ok; method = sha256|signature|none; reason }.
function Test-GampDownloadFile {
    param([Parameter(Mandatory)] $Release, [Parameter(Mandatory)][string] $Path)
    if ($Release.sha256) {
        $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
        $ok = $hash -eq $Release.sha256
        return [ordered]@{ ok = $ok; method = 'sha256'; reason = if ($ok) { $null } else { "SHA256 $hash au lieu de $($Release.sha256)" } }
    }
    if ($Release.signer) {
        $sig = Get-AuthenticodeSignature -LiteralPath $Path
        $subject = if ($sig.SignerCertificate) { $sig.SignerCertificate.Subject } else { '' }
        $ok = $sig.Status -eq 'Valid' -and $subject -match "O=`"?$([regex]::Escape($Release.signer))"
        return [ordered]@{ ok = $ok; method = 'signature'; reason = if ($ok) { $null } else { "signature $($sig.Status), signataire '$subject'" } }
    }
    [ordered]@{ ok = $true; method = 'none'; reason = $null }
}

function New-GampDownloadFailed {
    param($Release, [string] $Reason, [string] $CacheDir)
    New-GampError download_failed "Téléchargement de $($Release.fileName) impossible ($Reason). Télécharge-le depuis $($Release.page) et place-le dans $CacheDir, puis relance la commande." ([ordered]@{
            url      = $Release.url
            page     = $Release.page
            fileName = $Release.fileName
            cacheDir = $CacheDir
            reason   = $Reason
        })
}

# Mode guidé interactif : ouvre la page et attend que le fichier apparaisse dans un des dossiers surveillés.
function Wait-GampManualDownload {
    param(
        [Parameter(Mandatory)] $Release,
        [Parameter(Mandatory)][string] $Target,
        [string[]] $WatchDirs = @(),
        [int] $TimeoutSeconds = 1800,
        [int] $PollMilliseconds = 2000,
        [switch] $NoBrowser
    )
    $dirs = @(@(Split-Path $Target -Parent) + $WatchDirs | Where-Object { $_ } | Select-Object -Unique)
    Write-GampStderr "Télécharge $($Release.fileName) depuis : $($Release.page)"
    if ($Release.url -ne $Release.page) { Write-GampStderr "  (lien direct : $($Release.url))" }
    Write-GampStderr "gamp attend le fichier dans : $($dirs -join ' ; ') (Ctrl+C pour annuler)"
    if (-not $NoBrowser) { Start-Process $Release.page }

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        foreach ($dir in $dirs) {
            $candidate = Join-Path $dir $Release.fileName
            if (-not (Test-Path -LiteralPath $candidate)) { continue }
            try { $stream = [IO.File]::Open($candidate, 'Open', 'Read', 'None'); $stream.Dispose() } catch { continue }  # encore en cours d'écriture
            $check = Test-GampDownloadFile $Release $candidate
            if (-not $check.ok) {
                throw (New-GampError checksum_mismatch "Fichier $candidate refusé : $($check.reason)." ([ordered]@{ path = $candidate; reason = $check.reason }))
            }
            # Copie (et non déplacement) : le dossier Téléchargements appartient à l'utilisateur
            if ($candidate -ne $Target) { Copy-Item -LiteralPath $candidate -Destination $Target -Force }
            return [ordered]@{ check = $check; from = $candidate }
        }
        Start-Sleep -Milliseconds $PollMilliseconds
    }
    throw (New-GampDownloadFailed $Release "fichier non reçu après $TimeoutSeconds s" (Split-Path $Target -Parent))
}

# Récupère le fichier d'une release dans le cache ; renvoie @{ path; origin = cache|download|manual; verification }.
function Save-GampDownload {
    param([Parameter(Mandatory)] $Release, [switch] $Force, [switch] $Interactive)
    $cacheDir = Get-GampDownloadDir
    $target = Join-Path $cacheDir $Release.fileName

    if ((Test-Path -LiteralPath $target) -and -not $Force -and -not $Release.volatile) {
        $check = Test-GampDownloadFile $Release $target
        if ($check.ok) { return [ordered]@{ path = $target; origin = 'cache'; verification = $check.method } }
        Add-GampWarning "Fichier du cache invalide ($($check.reason)), retéléchargé : $target"
        Remove-Item -LiteralPath $target -Force
    }

    $part = "$target.part"
    $reason = $null
    try {
        Invoke-GampHttpDownload $Release.url $part -ShowProgress:$Interactive
    } catch {
        $reason = $_.Exception.Message
    }
    if (-not $reason) {
        $check = Test-GampDownloadFile $Release $part
        if (-not $check.ok) {
            Remove-Item -LiteralPath $part -Force
            throw (New-GampError checksum_mismatch "Fichier téléchargé refusé : $($Release.fileName), $($check.reason)." ([ordered]@{ url = $Release.url; reason = $check.reason }))
        }
        Move-Item -LiteralPath $part -Destination $target -Force
        if ($check.method -eq 'none') { Add-GampWarning "Aucune somme de contrôle publiée pour $($Release.fileName) : seul HTTPS garantit le fichier." }
        return [ordered]@{ path = $target; origin = 'download'; verification = $check.method }
    }

    if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force }
    if (-not $Interactive) { throw (New-GampDownloadFailed $Release $reason $cacheDir) }
    Write-GampStderr "Téléchargement automatique impossible : $reason"
    $manual = Wait-GampManualDownload $Release $target -WatchDirs @(Get-GampUserDownloadDir)
    [ordered]@{ path = $target; origin = 'manual'; verification = $manual.check.method }
}

# Quelqu'un est devant la console et peut suivre le mode guidé.
function Test-GampInteractive {
    param([hashtable] $Globals)
    -not $Globals.Json -and -not $Globals.ElevatedResult -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected
}
