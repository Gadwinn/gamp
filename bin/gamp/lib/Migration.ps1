# Migrations : état de l'installation (gamp.state.json à la racine : version de gamp, migrations passées) et
# migrations numérotées (bin/gamp/migrations). À chaque lancement : une migration qui ne concerne pas cette
# installation est marquée, une migration automatique est appliquée, une migration manuelle (gamp migrate) est
# signalée ; après une mise à jour de gamp, gamp.ini reçoit les nouvelles options (config sync).

$script:GampMigrations = [ordered]@{}

function Register-GampMigration {
    param(
        [Parameter(Mandatory)][string] $Id,
        [Parameter(Mandatory)][string] $Summary,
        [Parameter(Mandatory)][scriptblock] $Test,
        [scriptblock] $Apply,
        [switch] $Manual
    )
    $script:GampMigrations[$Id] = [pscustomobject]@{ Id = $Id; Summary = $Summary; Test = $Test; Apply = $Apply; Manual = [bool] $Manual }
}

function Get-GampStatePath { Join-Path (Get-GampPath).Root 'gamp.state.json' }

function Get-GampState {
    $file = Get-GampStatePath
    $state = $null
    if (Test-Path -LiteralPath $file) {
        try { $state = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable }
        catch { throw (New-GampError config_invalid "Fichier illisible : $file" ([ordered]@{ path = $file })) }
    }
    if ($state -isnot [Collections.IDictionary]) { $state = [ordered]@{} }
    if ($state['migrations'] -isnot [Collections.IDictionary]) { $state['migrations'] = [ordered]@{} }
    $state
}

function Save-GampState {
    param([Parameter(Mandatory)][Collections.IDictionary] $State)
    $file = Get-GampStatePath
    $tmp = "$file.$PID.tmp"
    [IO.File]::WriteAllText($tmp, (ConvertTo-Json $State -Depth 8), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $tmp -Destination $file -Force
}

function Set-GampMigrationDone {
    param([Parameter(Mandatory)][string] $Id, [string] $Result = 'applied', [Collections.IDictionary] $Data)
    $state = Get-GampState
    $entry = [ordered]@{ result = $Result; at = (Get-Date).ToString('s') }
    if ($Data) { foreach ($k in $Data.Keys) { $entry[$k] = $Data[$k] } }
    $state['migrations'][$Id] = $entry
    Save-GampState $state
}

# Version de gamp : bin/gamp/VERSION, écrit dans le zip de la release (version du tag) ; absent du dépôt git.
function Get-GampVersionText {
    $file = (Get-GampPath).Version
    if (Test-Path -LiteralPath $file) { (Get-Content -LiteralPath $file -Raw).Trim() } else { '0.0.0-dev' }
}

# Lancement : migrations en attente, puis nouvelles options de gamp.ini si la version de gamp a changé.
# Ne bloque jamais la commande : une erreur devient un avertissement.
function Invoke-GampStartup {
    try {
        $state = Get-GampState
        $changed = $false
        foreach ($m in $script:GampMigrations.Values) {
            if ($state['migrations'].Contains($m.Id)) { continue }
            if (-not (& $m.Test)) {
                $state['migrations'][$m.Id] = [ordered]@{ result = 'not-needed'; at = (Get-Date).ToString('s') }
                $changed = $true
                continue
            }
            if ($m.Manual) {
                Add-GampWarning "Migration $($m.Id) en attente ($($m.Summary)) : gamp migrate --dry-run pour voir ce qui changera, puis gamp migrate."
                continue
            }
            & $m.Apply
            $state['migrations'][$m.Id] = [ordered]@{ result = 'applied'; at = (Get-Date).ToString('s') }
            $changed = $true
        }
        $version = Get-GampVersionText
        if ($state['version'] -ne $version) {
            $paths = Get-GampPath
            if ($state.Contains('version') -and (Test-Path -LiteralPath $paths.UserIni)) {
                $lines = [Collections.Generic.List[string]]::new([string[]] (Read-GampTextLine $paths.UserIni))
                [string[]] $added = Sync-GampIniFromTemplate $lines (Read-GampTextLine $paths.DistIni)
                if ($added.Count) {
                    Write-GampTextLine $paths.UserIni $lines.ToArray()
                    Add-GampWarning "gamp $version : nouvelles options ajoutées en commentaire à gamp.ini ($($added -join ', '))."
                }
            }
            # Nouvelle version : prévenir si elle génère une autre configuration d'Apache (rien n'est redémarré)
            if ($state.Contains('version') -and (Get-Command Test-GampApacheConfigCurrent -ErrorAction Ignore)) {
                try { if ((Test-GampApacheConfigCurrent) -eq $false) { Add-GampWarning "gamp $version : configuration d'Apache à régénérer pour appliquer cette version : gamp apache restart" } } catch { }
            }
            $state['version'] = $version
            $changed = $true
        }
        if ($changed) { Save-GampState $state }
    } catch {
        Add-GampWarning "Vérification des migrations impossible : $($_.Exception.Message)"
    }
}
