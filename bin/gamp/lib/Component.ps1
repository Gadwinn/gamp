# Composants installés par gamp : un fichier gamp-component.json dans le dossier du composant le marque comme
# appartenant à gamp (gamp ne touche jamais un dossier sans ce fichier) et garde ce qui a été installé.

$script:GampMarkerName = 'gamp-component.json'

function Read-GampComponentMarker {
    param([Parameter(Mandatory)][string] $Dir)
    $file = Join-Path $Dir $script:GampMarkerName
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    try { Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable }
    catch { throw (New-GampError config_invalid "Fichier illisible : $file" ([ordered]@{ path = $file })) }
}

function Write-GampComponentMarker {
    param([Parameter(Mandatory)][string] $Dir, [Parameter(Mandatory)][System.Collections.IDictionary] $Data)
    [IO.File]::WriteAllText((Join-Path $Dir $script:GampMarkerName), (ConvertTo-Json $Data -Depth 8), [Text.UTF8Encoding]::new($false))
}

# Remplace un dossier de composant par un nouveau, avec retour arrière : l'ancien est mis de côté et renvoyé,
# à supprimer par l'appelant quand tout est vérifié (Complete) ou à remettre en place (Undo).
function Switch-GampComponentDir {
    param([Parameter(Mandatory)][string] $Dir, [Parameter(Mandatory)][string] $NewDir)
    $old = $null
    if (Test-Path -LiteralPath $Dir) {
        $old = "$Dir.old"
        if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force }
        try { Move-Item -LiteralPath $Dir -Destination $old }
        catch { throw (New-GampError error "Impossible de remplacer $Dir (fichiers utilisés par un programme en cours ?) : $($_.Exception.Message)" ([ordered]@{ path = $Dir })) }
    }
    Move-Item -LiteralPath $NewDir -Destination $Dir
    [pscustomobject]@{ Dir = $Dir; Old = $old }
}

function Complete-GampComponentSwitch {
    param([Parameter(Mandatory)] $Switch)
    if ($Switch.Old -and (Test-Path -LiteralPath $Switch.Old)) { Remove-Item -LiteralPath $Switch.Old -Recurse -Force }
}

function Undo-GampComponentSwitch {
    param([Parameter(Mandatory)] $Switch)
    if (Test-Path -LiteralPath $Switch.Dir) { Remove-Item -LiteralPath $Switch.Dir -Recurse -Force }
    if ($Switch.Old) { Move-Item -LiteralPath $Switch.Old -Destination $Switch.Dir }
}
