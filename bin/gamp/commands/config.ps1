# Commandes de configuration : lecture et écriture de gamp.ini.
# Une section se désigne par son nom tel qu'écrit dans le fichier (php.ini, sites."www.exemple.com") ;
# la clé est passée à part, car une clé peut contenir des points (date.timezone).

function Get-GampSectionSegments {
    param([Parameter(Mandatory)][string] $Section)
    $segments = Split-GampIniSectionName $Section
    if (-not $segments) { throw (New-GampError invalid_argument "Nom de section invalide : $Section") }
    , $segments
}

Register-GampCommand -Name 'config path' -ReadOnly `
    -Summary 'Chemins de gamp.ini et de sa référence' `
    -Handler {
        param($p, $ctx)
        [ordered]@{
            user       = $ctx.Paths.UserIni
            userExists = Test-Path -LiteralPath $ctx.Paths.UserIni
            reference  = $ctx.Paths.DistIni
        }
    }

Register-GampCommand -Name 'config get' -ReadOnly `
    -Summary 'Lit la configuration effective (gamp.ini, sinon valeur par défaut)' `
    -Parameters @(
        @{ Name = 'section'; Positional = $true; Description = 'Section, ex : php.ini ou sites."www.exemple.com" (toute la configuration si absent)' }
        @{ Name = 'key'; Positional = $true; Description = 'Clé dans la section, ex : date.timezone' }
    ) `
    -Examples @('gamp config get', 'gamp config get php.ini', 'gamp config get php.ini memory_limit --json') `
    -Handler {
        param($p, $ctx)
        $config = Get-GampConfig
        if (-not $p.Contains('section')) { return $config }
        $segments = Get-GampSectionSegments $p.section
        $node = Get-GampConfigNode $config $segments
        if ($null -eq $node -or $node -isnot [System.Collections.IDictionary]) {
            throw (New-GampError not_found "Section introuvable : [$($p.section)]")
        }
        if (-not $p.Contains('key')) { return $node }
        if (-not $node.Contains($p.key) -or $node[$p.key] -is [System.Collections.IDictionary]) {
            throw (New-GampError not_found "Option introuvable : [$($p.section)] $($p.key)")
        }
        $user = Get-GampConfigNode (Get-GampUserConfig) $segments
        $fromUser = $user -is [System.Collections.IDictionary] -and $user.Contains($p.key)
        [ordered]@{
            section = Format-GampIniSectionName $segments
            key     = $p.key
            value   = $node[$p.key]
            source  = if ($fromUser) { 'user' } else { 'default' }
        }
    } `
    -Format {
        param($d)
        if ($d -is [System.Collections.IDictionary] -and $d.Contains('source') -and $d.Contains('value')) {
            "$($d.value)"
            return
        }
        Format-GampText $d
    }

Register-GampCommand -Name 'config set' `
    -Summary 'Écrit une option dans gamp.ini (créé depuis la référence si besoin)' `
    -Description 'Les commentaires et le reste du fichier sont conservés. Une option commentée est décommentée à sa place.' `
    -Parameters @(
        @{ Name = 'section'; Positional = $true; Required = $true; Description = 'Section, ex : php.ini' }
        @{ Name = 'key'; Positional = $true; Required = $true; Description = 'Clé, ex : memory_limit' }
        @{ Name = 'value'; Positional = $true; Required = $true; Description = 'Valeur (chaîne vide acceptée)' }
    ) `
    -Examples @('gamp config set php.ini memory_limit 1G', 'gamp config set php default 8.2') `
    -Handler {
        param($p, $ctx)
        $segments = Get-GampSectionSegments $p.section
        if ($p.key -notmatch '^[^=\s;#\[][^=]*$' -or $p.key -ne $p.key.Trim()) {
            throw (New-GampError invalid_argument "Clé invalide : '$($p.key)'")
        }
        $created = Initialize-GampUserIni
        $lines = [System.Collections.Generic.List[string]]::new([string[]] (Read-GampTextLine $ctx.Paths.UserIni))
        $action = Set-GampIniValue $lines $segments $p.key $p.value
        # Le fichier doit rester lisible : on vérifie avant d'écrire
        [void] (ConvertFrom-GampIni $lines.ToArray())
        Write-GampTextLine $ctx.Paths.UserIni $lines.ToArray()
        # Sections ouvertes : toute directive php.ini (commune ou d'une branche) et tout site sont attendus, pas d'avertissement
        $open = ($segments[0] -eq 'sites') -or ($segments.Count -ge 2 -and $segments[0] -eq 'php' -and $segments[1] -eq 'ini') -or
            ($segments.Count -eq 3 -and $segments[0] -eq 'php' -and $segments[1] -eq 'extensions')
        $defaults = Get-GampConfigNode (Get-GampDefaultConfig) $segments
        if (-not $open -and -not ($defaults -is [System.Collections.IDictionary] -and $defaults.Contains($p.key))) {
            Add-GampWarning "[$(Format-GampIniSectionName $segments)] $($p.key) n'existe pas dans la référence : option ajoutée telle quelle."
        }
        [ordered]@{
            section     = Format-GampIniSectionName $segments
            key         = $p.key
            value       = $p.value
            action      = $action
            fileCreated = $created
        }
    } `
    -Format { param($d) "[$($d.section)] $($d.key) = $($d.value)" }

Register-GampCommand -Name 'config sync' `
    -Summary 'Ajoute à gamp.ini, en commentaire, les nouvelles options de la référence' `
    -Description 'À lancer après une mise à jour de gamp. Les valeurs existantes ne sont jamais modifiées.' `
    -Handler {
        param($p, $ctx)
        $created = Initialize-GampUserIni
        $lines = [System.Collections.Generic.List[string]]::new([string[]] (Read-GampTextLine $ctx.Paths.UserIni))
        [string[]] $added = Sync-GampIniFromTemplate $lines (Read-GampTextLine $ctx.Paths.DistIni)
        if ($added.Count) { Write-GampTextLine $ctx.Paths.UserIni $lines.ToArray() }
        [ordered]@{ fileCreated = $created; added = $added }
    } `
    -Format {
        param($d)
        if ($d.fileCreated) { 'gamp.ini créé depuis la référence.'; return }
        if (-not $d.added.Count) { 'gamp.ini est à jour.'; return }
        "Ajouté à gamp.ini ($($d.added.Count)) :"
        $d.added | ForEach-Object { "  $_" }
    }
