# Numéros de version : tri numérique et sélection d'après une demande (branche ou version précise).
# Une demande "8.2" désigne la dernière 8.2.x, "8.2.30" cette version exactement, "8" la dernière 8.x.

# Clé de tri : chaque partie numérique sur 10 chiffres (8.2.10 passe après 8.2.9).
function ConvertTo-GampVersionKey {
    param([string] $Version)
    (($Version -split '[.-]') | ForEach-Object { if ($_ -match '^\d+$') { $_.PadLeft(10, '0') } else { $_ } }) -join '.'
}

function Sort-GampVersion {
    param([AllowEmptyCollection()][string[]] $Versions)
    , @($Versions | Where-Object { $_ } | Select-Object -Unique | Sort-Object { ConvertTo-GampVersionKey $_ })
}

function Test-GampVersionMatch {
    param([string] $Version, [string] $Spec)
    $Version -eq $Spec -or $Version.StartsWith("$Spec.")
}

# Plus haute version qui correspond à la demande (toutes si demande vide) ; $null si aucune.
function Select-GampVersion {
    param([AllowEmptyCollection()][string[]] $Versions, [string] $Spec)
    $matching = @((Sort-GampVersion $Versions) | Where-Object { -not $Spec -or (Test-GampVersionMatch $_ $Spec) })
    if ($matching.Count) { $matching[-1] } else { $null }
}

# Demande valide : un mot-clé accepté par la source (latest, lts) ou des nombres séparés par des points.
function Test-GampVersionSpec {
    param([string] $Spec, [string[]] $Keywords = @('latest'))
    ($Spec -in $Keywords) -or ($Spec -match '^\d+(\.\d+){0,3}$')
}
