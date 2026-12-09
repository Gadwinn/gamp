# Configuration : gamp.ini.dist (référence livrée, écrasée à chaque mise à jour) + gamp.ini (utilisateur, jamais livré).
# Valeur effective = option active de gamp.ini, sinon valeur de gamp.ini.dist (active ou commentée).

function Get-GampPath {
    $home_ = $script:GampHome
    $root = [IO.Path]::GetFullPath((Join-Path $home_ '..\..'))
    [pscustomobject]@{
        Root     = $root.TrimEnd('\')
        Home     = $home_
        UserIni  = Join-Path $root 'gamp.ini'
        DistIni  = Join-Path $home_ 'gamp.ini.dist'
        Version  = Join-Path $home_ 'VERSION'
    }
}

function Read-GampTextLine {
    param([Parameter(Mandatory)][string] $Path)
    # Fichier vide => aucune ligne ; fin de ligne finale ignorée
    $text = [IO.File]::ReadAllText($Path)
    if ($text -eq '') { return , @() }
    , @($text -split '\r?\n' | Select-Object -SkipLast ([int] ($text -match '\r?\n$')))
}

function Write-GampTextLine {
    param([Parameter(Mandatory)][string] $Path, [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]] $Lines)
    # CRLF : fichier destiné à être ouvert dans les éditeurs Windows
    [IO.File]::WriteAllText($Path, (($Lines -join "`r`n") + "`r`n"), [Text.UTF8Encoding]::new($false))
}

function Merge-GampConfig {
    param([System.Collections.IDictionary] $Base, [System.Collections.IDictionary] $Override)
    foreach ($k in $Override.Keys) {
        if ($Base.Contains($k) -and $Base[$k] -is [System.Collections.IDictionary] -and $Override[$k] -is [System.Collections.IDictionary]) {
            Merge-GampConfig $Base[$k] $Override[$k]
        } else {
            $Base[$k] = $Override[$k]
        }
    }
}

function Get-GampDefaultConfig {
    $paths = Get-GampPath
    ConvertFrom-GampIni (Read-GampTextLine $paths.DistIni) -IncludeCommented -Source 'gamp.ini.dist'
}

function Get-GampUserConfig {
    $paths = Get-GampPath
    if (-not (Test-Path -LiteralPath $paths.UserIni)) { return [ordered]@{} }
    ConvertFrom-GampIni (Read-GampTextLine $paths.UserIni) -Source 'gamp.ini'
}

function Get-GampConfig {
    $config = Get-GampDefaultConfig
    Merge-GampConfig $config (Get-GampUserConfig)
    $config
}

function Get-GampConfigNode {
    param([System.Collections.IDictionary] $Config, [string[]] $Segments)
    $node = $Config
    foreach ($s in $Segments) {
        if ($node -isnot [System.Collections.IDictionary] -or -not $node.Contains($s)) { return $null }
        $node = $node[$s]
    }
    , $node
}

# Crée gamp.ini à partir de la référence s'il n'existe pas ; renvoie $true si créé.
function Initialize-GampUserIni {
    $paths = Get-GampPath
    if (Test-Path -LiteralPath $paths.UserIni) { return $false }
    Copy-Item -LiteralPath $paths.DistIni -Destination $paths.UserIni
    $true
}

# Liste séparée par des virgules -> tableau sans éléments vides.
function ConvertTo-GampList {
    param([string] $Value)
    , @($Value -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}
