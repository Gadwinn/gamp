# Analyse de la ligne de commande : options globales, mots de la commande, puis paramètres selon le registre.

# Options valables pour toutes les commandes. --elevated-result est interne (relais d'élévation).
function Split-GampGlobalOption {
    param([string[]] $Arguments = @())
    $globals = [ordered]@{ Json = $false; Quiet = $false; NoElevate = $false; Help = $false; ElevatedResult = $null }
    $rest = [System.Collections.Generic.List[string]]::new()
    $endOfOptions = $false
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        $a = $Arguments[$i]
        if ($endOfOptions) { $rest.Add($a); continue }
        switch -CaseSensitive ($a) {
            '--' { $endOfOptions = $true; $rest.Add($a) }
            '--json' { $globals.Json = $true }
            { $_ -in '--quiet', '-q' } { $globals.Quiet = $true }
            '--no-elevate' { $globals.NoElevate = $true }
            { $_ -in '--help', '-h', '/?' } { $globals.Help = $true }
            '--elevated-result' {
                if ($i + 1 -ge $Arguments.Count) { throw (New-GampError usage '--elevated-result attend un chemin') }
                $globals.ElevatedResult = $Arguments[++$i]
            }
            default { $rest.Add($a) }
        }
    }
    [pscustomobject]@{ Globals = $globals; Rest = @($rest) }
}

# Les premiers mots qui ne commencent pas par '-' désignent la commande.
function Get-GampCommandWords {
    param([string[]] $Tokens = @())
    $words = foreach ($t in $Tokens) { if ($t.StartsWith('-')) { break }; $t }
    @($words)
}

function ConvertTo-GampValue {
    param($Param, [string] $Raw)
    $value = switch ($Param.Type) {
        'int' {
            $n = 0
            if (-not [int]::TryParse($Raw, [ref] $n)) { throw (New-GampError invalid_argument "--$($Param.Name) attend un nombre entier, reçu '$Raw'") }
            $n
        }
        { $_ -in 'bool', 'switch' } {
            switch -Regex ($Raw) {
                '^(true|1|yes|on|oui)$' { $true; break }
                '^(false|0|no|off|non)$' { $false; break }
                default { throw (New-GampError invalid_argument "--$($Param.Name) attend true ou false, reçu '$Raw'") }
            }
        }
        default { $Raw }
    }
    if ($Param.Values.Count -and $value -notin $Param.Values) {
        throw (New-GampError invalid_argument "--$($Param.Name) : '$Raw' n'est pas une valeur possible ($($Param.Values -join ', '))")
    }
    $value
}

# Transforme les jetons restants (après les mots de la commande) en paramètres nommés.
function ConvertTo-GampParameter {
    param([Parameter(Mandatory)] $Command, [string[]] $Tokens = @())
    $byName = @{}
    foreach ($p in $Command.Parameters) { $byName[$p.Name] = $p }
    $positional = @($Command.Parameters | Where-Object Positional)
    $result = [ordered]@{}
    $posIndex = 0
    $endOfOptions = $false

    for ($i = 0; $i -lt $Tokens.Count; $i++) {
        $t = $Tokens[$i]
        if (-not $endOfOptions -and $t -eq '--') { $endOfOptions = $true; continue }
        if (-not $endOfOptions -and $t.StartsWith('--')) {
            $name, $inline = $t.Substring(2) -split '=', 2
            $p = $byName[$name]
            if (-not $p) { throw (New-GampError unknown_option "Option inconnue pour '$($Command.Name)' : --$name") }
            if ($p.Type -eq 'switch' -and $null -eq $inline) { $result[$p.Name] = $true; continue }
            if ($null -eq $inline) {
                if ($i + 1 -ge $Tokens.Count) { throw (New-GampError missing_argument "--$name attend une valeur") }
                $inline = $Tokens[++$i]
            }
            $result[$p.Name] = ConvertTo-GampValue $p $inline
            continue
        }
        if (-not $endOfOptions -and $t.StartsWith('-') -and $t.Length -gt 1) {
            throw (New-GampError unknown_option "Option inconnue pour '$($Command.Name)' : $t")
        }
        # Positionnel : le prochain paramètre positionnel pas encore fourni par son nom
        while ($posIndex -lt $positional.Count -and -not $positional[$posIndex].Variadic -and $result.Contains($positional[$posIndex].Name)) { $posIndex++ }
        if ($posIndex -ge $positional.Count) { throw (New-GampError usage "Argument en trop pour '$($Command.Name)' : $t") }
        $p = $positional[$posIndex]
        if ($p.Variadic) { $result[$p.Name] = @(@($result[$p.Name]) + @(ConvertTo-GampValue $p $t) | Where-Object { $null -ne $_ }); continue }
        $posIndex++
        $result[$p.Name] = ConvertTo-GampValue $p $t
    }

    foreach ($p in $Command.Parameters) {
        if ($result.Contains($p.Name)) { continue }
        if ($p.Required) { throw (New-GampError missing_argument "Argument manquant pour '$($Command.Name)' : $($p.Name)") }
        if ($null -ne $p.Default) { $result[$p.Name] = $p.Default }
        elseif ($p.Type -eq 'switch') { $result[$p.Name] = $false }
        elseif ($p.Variadic) { $result[$p.Name] = @() }
    }
    $result
}

# Citation d'un argument selon les règles de CommandLineToArgvW (relance de pwsh en admin).
function ConvertTo-GampQuotedArgument {
    param([AllowEmptyString()][string] $Value)
    if ($Value -ne '' -and $Value -notmatch '[\s"]') { return $Value }
    $sb = [System.Text.StringBuilder]::new('"')
    $backslashes = 0
    foreach ($c in $Value.ToCharArray()) {
        if ($c -eq '\') { $backslashes++; continue }
        if ($c -eq '"') { [void] $sb.Append('\', $backslashes * 2 + 1).Append('"') }
        else { [void] $sb.Append('\', $backslashes).Append($c) }
        $backslashes = 0
    }
    [void] $sb.Append('\', $backslashes * 2).Append('"')
    $sb.ToString()
}
