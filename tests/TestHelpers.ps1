# Fonctions communes aux tests Pester.

$script:RepoRoot = (Resolve-Path "$PSScriptRoot\..").Path

# Fichiers de bin/gamp/lib (et des composants, des commandes si demandé) à charger par l'appelant avec  . $_.FullName
function Get-GampLibFile {
    param([switch] $WithComponents, [switch] $WithCommands)
    $script:GampHome = Join-Path $script:RepoRoot 'bin\gamp'
    $files = @(Get-ChildItem "$script:GampHome\lib\*.ps1" | Sort-Object Name)
    if ($WithComponents -or $WithCommands) { $files += Get-ChildItem "$script:GampHome\components" -Filter '*.ps1' -Recurse | Sort-Object FullName }
    if ($WithCommands) { $files += Get-ChildItem "$script:GampHome\commands\*.ps1" | Sort-Object Name; $files += Get-ChildItem "$script:GampHome\migrations\*.ps1" -ErrorAction Ignore | Sort-Object Name }
    $files
}

# Copie gamp dans un dossier temporaire (racine jetable) et renvoie son chemin.
# WithSpace : chemin avec un espace, pour vérifier les guillemets dans les fichiers générés.
function New-GampTestRoot {
    param([switch] $WithSpace)
    $name = if ($WithSpace) { 'gamp test ' } else { 'gamp-test-' }
    $root = Join-Path ([IO.Path]::GetTempPath()) "$name$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path "$root\bin" | Out-Null
    Copy-Item -Recurse -LiteralPath (Join-Path $script:RepoRoot 'bin\gamp') -Destination "$root\bin\gamp"
    Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'gamp.cmd') -Destination $root
    $root
}

# Lance gamp.ps1 dans une racine de test ; renvoie l'enveloppe JSON, le code de sortie et les sorties brutes.
function Invoke-GampProcess {
    param([Parameter(Mandatory)][string] $Root, [string[]] $Arguments = @(), [switch] $Raw)
    $script = Join-Path $Root 'bin\gamp\gamp.ps1'
    $all = @($Arguments) + $(if ($Raw) { @() } else { @('--json') })
    $stderrFile = [IO.Path]::GetTempFileName()
    $stdout = & ([Environment]::ProcessPath) -NoLogo -NoProfile -File $script @all 2> $stderrFile
    $exit = $LASTEXITCODE
    $stderr = Get-Content -LiteralPath $stderrFile -Raw
    Remove-Item -LiteralPath $stderrFile -Force
    $text = ($stdout -join "`n")
    [pscustomobject]@{
        ExitCode = $exit
        Stdout   = $text
        Stderr   = $stderr
        Json     = if (-not $Raw -and $text) { $text | ConvertFrom-Json -AsHashtable } else { $null }
    }
}
