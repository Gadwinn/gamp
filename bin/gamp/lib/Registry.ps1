# Registre des commandes : source unique pour la ligne de commande, l'aide, le menu et le MCP.

$script:GampCommands = [ordered]@{}

# Paramètre : @{ Name; Type = string|int|bool|switch; Required; Positional; Variadic; Description; Default; Values }
# Variadic : dernier paramètre positionnel, reçoit tous les arguments restants (tableau).
function Register-GampCommand {
    param(
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)][string] $Summary,
        [string] $Description = '',
        [hashtable[]] $Parameters = @(),
        [switch] $RequiresAdmin,
        [switch] $ReadOnly,
        [string[]] $Examples = @(),
        [Parameter(Mandatory)][scriptblock] $Handler,
        [scriptblock] $Format
    )
    $params = foreach ($p in $Parameters) {
        if (-not $p['Name']) { throw "Commande '$Name' : paramètre sans nom" }
        [pscustomobject]@{
            Name        = $p['Name']
            Type        = if ($p['Type']) { $p['Type'] } else { 'string' }
            Required    = [bool] $p['Required']
            Positional  = [bool] ($p['Positional'] -or $p['Variadic'])
            Variadic    = [bool] $p['Variadic']
            Description = [string] $p['Description']
            Default     = $p['Default']
            Values      = @($p['Values'] | Where-Object { $null -ne $_ })
        }
    }
    $script:GampCommands[$Name] = [pscustomobject]@{
        Name          = $Name
        Words         = @($Name -split ' ')
        Summary       = $Summary
        Description   = $Description
        Parameters    = @($params)
        RequiresAdmin = [bool] $RequiresAdmin
        ReadOnly      = [bool] $ReadOnly
        Examples      = $Examples
        Handler       = $Handler
        Format        = $Format
    }
}

function Get-GampCommand {
    param([string] $Name)
    if ($Name) { return $script:GampCommands[$Name] }
    $script:GampCommands.Values
}

# Trouve la commande la plus longue qui correspond aux premiers mots ; renvoie la commande et le nombre de mots utilisés.
function Resolve-GampCommand {
    param([string[]] $Words)
    for ($n = $Words.Count; $n -gt 0; $n--) {
        $name = ($Words[0..($n - 1)] -join ' ').ToLowerInvariant()
        if ($script:GampCommands.Contains($name)) {
            return [pscustomobject]@{ Command = $script:GampCommands[$name]; Consumed = $n }
        }
    }
    $null
}

# Description sérialisable d'une commande (aide JSON, MCP).
function ConvertTo-GampCommandInfo {
    param([Parameter(Mandatory)] $Command)
    [ordered]@{
        name          = $Command.Name
        summary       = $Command.Summary
        description   = $Command.Description
        requiresAdmin = $Command.RequiresAdmin
        readOnly      = $Command.ReadOnly
        parameters    = @($Command.Parameters | ForEach-Object {
                $info = [ordered]@{
                    name        = $_.Name
                    type        = $_.Type
                    required    = $_.Required
                    positional  = $_.Positional
                    variadic    = $_.Variadic
                    description = $_.Description
                }
                if ($null -ne $_.Default) { $info.default = $_.Default }
                if ($_.Values.Count) { $info.values = $_.Values }
                $info
            })
        examples      = @($Command.Examples)
    }
}

# Appelle le gestionnaire d'une autre commande (commandes globales : start, status...) avec ses valeurs par défaut.
function Invoke-GampCommandHandler {
    param([Parameter(Mandatory)][string] $Name, [System.Collections.IDictionary] $Params = @{}, $Context)
    $c = Get-GampCommand $Name
    if (-not $c) { throw (New-GampError internal "Commande inconnue : $Name") }
    $p = ConvertTo-GampParameter $c @()
    foreach ($k in $Params.Keys) { $p[$k] = $Params[$k] }
    & $c.Handler $p $Context
}
