# Sources de téléchargement : chaque composant déclare où trouver ses versions (bin/gamp/components/*/source.ps1).
# Une source sait lister les versions disponibles et résoudre une demande (latest, branche, version) en fichier à télécharger.

$script:GampSources = [ordered]@{}

# List : scriptblock sans paramètre -> versions disponibles (@{ branch; version; status... })
# Resolve : scriptblock param($Spec) -> objet de New-GampRelease ; $Spec est déjà normalisé (minuscules, sans "v" initial)
function Register-GampSource {
    param(
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)][string] $Summary,
        [Parameter(Mandatory)][string] $Page,
        [string] $DefaultSpec = 'latest',
        [string[]] $Keywords = @('latest'),
        [Parameter(Mandatory)][scriptblock] $List,
        [Parameter(Mandatory)][scriptblock] $Resolve
    )
    $script:GampSources[$Name] = [pscustomobject]@{
        Name        = $Name
        Summary     = $Summary
        Page        = $Page
        DefaultSpec = $DefaultSpec
        Keywords    = $Keywords
        List        = $List
        Resolve     = $Resolve
    }
}

function Get-GampSource {
    param([string] $Name)
    if (-not $Name) { return $script:GampSources.Values }
    if (-not $script:GampSources.Contains($Name)) {
        throw (New-GampError not_found "Composant inconnu : $Name. Composants téléchargeables : $($script:GampSources.Keys -join ', ')")
    }
    $script:GampSources[$Name]
}

# Fichier à télécharger. Vérification : Sha256 si publié, sinon signature Authenticode (Signer), sinon aucune.
# Volatile : le nom du fichier ne change pas d'une version à l'autre (pas de cache).
function New-GampRelease {
    param(
        [Parameter(Mandatory)][string] $Source,
        [Parameter(Mandatory)][string] $Version,
        [string] $Branch,
        [Parameter(Mandatory)][string] $FileName,
        [Parameter(Mandatory)][string] $Url,
        [Parameter(Mandatory)][string] $Page,
        [string] $Sha256,
        [string] $Signer,
        [switch] $Volatile
    )
    [ordered]@{
        source   = $Source
        version  = $Version
        branch   = $Branch
        fileName = $FileName
        url      = $Url
        page     = $Page
        sha256   = if ($Sha256) { $Sha256.ToLowerInvariant() } else { $null }
        signer   = if ($Signer) { $Signer } else { $null }
        volatile = [bool] $Volatile
    }
}

function Resolve-GampRelease {
    param([Parameter(Mandatory)][string] $Source, [string] $Spec)
    $src = Get-GampSource $Source
    $s = if ($Spec) { $Spec.Trim().ToLowerInvariant() -replace '^v(?=\d)', '' } else { $src.DefaultSpec }
    if (-not (Test-GampVersionSpec $s $src.Keywords)) {
        throw (New-GampError invalid_argument "Version invalide pour $($src.Name) : '$Spec'. Attendu : $($src.Keywords -join ', '), une branche (ex : 8.2) ou une version précise (ex : 8.2.30).")
    }
    & $src.Resolve $s
}

function New-GampVersionNotFound {
    param([string] $Source, [string] $Spec, [string] $Hint)
    $msg = "Version introuvable pour ${Source} : $Spec. Versions disponibles : gamp download list $Source"
    if ($Hint) { $msg += ". $Hint" }
    New-GampError not_found $msg ([ordered]@{ source = $Source; spec = $Spec })
}

# La page a changé de format : l'analyse automatique n'est plus possible.
function New-GampSourceChanged {
    param([string] $Source, [string] $Url, [string] $Page)
    New-GampError source_invalid "Format inattendu pour $Source ($Url) : la source a sans doute changé. Téléchargement manuel depuis $Page ; merci de signaler le problème." ([ordered]@{ source = $Source; url = $Url; page = $Page })
}

# Somme SHA256 d'un fichier dans un texte publié : format Apache Lounge ("SHA256-Checksum for: f:" puis la somme),
# format sha256sum ("somme  f" ou "somme *f"), ou somme seule.
function Get-GampChecksumFromText {
    param([string] $Text, [Parameter(Mandatory)][string] $FileName)
    $esc = [regex]::Escape($FileName)
    $patterns = @(
        "SHA256-Checksum for:\s*${esc}:\s*([0-9a-fA-F]{64})"
        "(?m)^\s*([0-9a-fA-F]{64})\s+\*?${esc}\s*$"
        '^\s*([0-9a-fA-F]{64})\s*$'
    )
    foreach ($p in $patterns) {
        $m = [regex]::Match($Text, $p)
        if ($m.Success) { return $m.Groups[1].Value.ToLowerInvariant() }
    }
    $null
}
