# Registre des commandes : source unique pour la ligne de commande, l'aide, le menu et le MCP.

$script:GampCommands = [ordered]@{}

# Paramètre : @{ Name; Type = string|int|bool|switch; Required; Positional; Variadic; Description; Default; Values; Choices; Foreground }
# Variadic : dernier paramètre positionnel, reçoit tous les arguments restants (tableau).
# Choices : bloc qui renvoie les valeurs du moment (branches installées, sites...) ; suggestions pour le menu, sans contrôle.
# Foreground (switch) : coché, la commande reste au premier plan comme une commande -Foreground.
# -Foreground : la commande ne rend pas la main avant Ctrl+C (run, shell) : onglet à part dans le menu, absente du MCP.
function Register-GampCommand {
    param(
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)][string] $Summary,
        [string] $Description = '',
        [hashtable[]] $Parameters = @(),
        [switch] $RequiresAdmin,
        [switch] $ReadOnly,
        [switch] $Foreground,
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
            Choices     = [scriptblock] $p['Choices']
            Foreground  = [bool] $p['Foreground']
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
        Foreground    = [bool] $Foreground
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
        foreground    = $Command.Foreground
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
                if ($_.Foreground) { $info.foreground = $true }
                $info
            })
        examples      = @($Command.Examples)
    }
}

# Valeurs proposées pour un paramètre : Values, sinon Choices (erreur = aucune proposition).
function Get-GampParameterChoice {
    param([Parameter(Mandatory)] $Parameter)
    if ($Parameter.Values.Count) { return @($Parameter.Values) }
    if (-not $Parameter.Choices) { return @() }
    try { @(& $Parameter.Choices | Where-Object { $null -ne $_ -and "$_" -ne '' } | ForEach-Object { "$_" }) } catch { @() }
}

# Commandes dont le nom commence par ces mots (gamp php : commandes de PHP).
function Get-GampCommandGroup {
    param([string[]] $Words = @())
    if (-not $Words.Count) { return @() }
    $prefix = ($Words -join ' ').ToLowerInvariant() + ' '
    @(Get-GampCommand | Where-Object { $_.Name.StartsWith($prefix) } | Sort-Object Name)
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
