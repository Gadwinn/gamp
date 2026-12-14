# Sortie : enveloppe JSON stable pour les scripts et le MCP, texte lisible sinon.
# JSON : { ok, command, data, warnings, error: { code, message, details } }

$script:GampWarnings = [System.Collections.Generic.List[string]]::new()

function Add-GampWarning {
    param([Parameter(Mandatory)][string] $Message)
    $script:GampWarnings.Add($Message)
}

function New-GampEnvelope {
    param([string] $Command, [bool] $Ok, $Data, $ErrorInfo)
    [ordered]@{
        ok       = $Ok
        command  = $Command
        data     = $Data
        warnings = @($script:GampWarnings)
        error    = $ErrorInfo
    }
}

# Caractères non ASCII échappés (é devient é) : JSON lisible quel que soit l'encodage de la console appelante.
function ConvertTo-GampJson {
    param($Value)
    ConvertTo-Json -InputObject $Value -Depth 32 -EscapeHandling EscapeNonAscii
}

# Rendu texte générique : chaîne telle quelle, dictionnaire en "clé : valeur" (imbriqué), liste ligne par ligne.
function Format-GampText {
    param($Value, [int] $Indent = 0)
    $pad = ' ' * $Indent
    if ($null -eq $Value) { return }
    if ($Value -is [string] -or $Value -is [ValueType]) { return "$pad$Value" }
    if ($Value -is [System.Collections.IDictionary]) {
        foreach ($k in $Value.Keys) {
            $v = $Value[$k]
            if ($v -is [System.Collections.IDictionary] -or ($v -is [System.Collections.IEnumerable] -and $v -isnot [string])) {
                "$pad${k} :"
                Format-GampText $v ($Indent + 2)
            } else {
                "$pad${k} : $v"
            }
        }
        return
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        foreach ($item in $Value) {
            if ($item -is [System.Collections.IDictionary]) { Format-GampText $item $Indent; '' }
            else { Format-GampText $item $Indent }
        }
        return
    }
    if ($Value -is [psobject]) {
        $dict = [ordered]@{}
        foreach ($prop in $Value.PSObject.Properties) { $dict[$prop.Name] = $prop.Value }
        return Format-GampText $dict $Indent
    }
    "$pad$Value"
}

function Write-GampStdout { param([string] $Text) [Console]::Out.WriteLine($Text) }
function Write-GampStderr { param([string] $Text) [Console]::Error.WriteLine($Text) }

function Write-GampEnvelope {
    param([Parameter(Mandatory)] $Envelope, $Command, [hashtable] $Globals)
    if ($Globals.ElevatedResult) {
        # Processus relancé en admin : le résultat part dans le fichier lu par le processus parent
        [IO.File]::WriteAllText($Globals.ElevatedResult, (ConvertTo-GampJson $Envelope), [Text.UTF8Encoding]::new($false))
        return
    }
    if ($Globals.Json) { Write-GampStdout (ConvertTo-GampJson $Envelope); return }

    foreach ($w in $Envelope.warnings) { Write-GampStderr "ATTENTION : $w" }
    if (-not $Envelope.ok) {
        Write-GampStderr "ERREUR : $($Envelope.error.message)"
        return
    }
    if ($Globals.Quiet) { return }
    $lines = if ($Command -and $Command.Format) { & $Command.Format $Envelope.data } else { Format-GampText $Envelope.data }
    foreach ($l in $lines) { Write-GampStdout ([string] $l) }
}
