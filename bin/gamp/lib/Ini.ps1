# Format gamp.ini : sections imbriquées par des points, clés littérales, commentaires conservés à l'écriture.
#
#   [php.ini]                       section imbriquée : php > ini
#   [sites."www.mondomaine.com"]    segment entre guillemets : peut contenir des points
#   date.timezone = Europe/Paris    clé littérale (le point ne crée pas de niveau)
#   ;memory_limit = 512M            option commentée (pas d'espace après ;) : valeur par défaut documentée
#   ; texte                         commentaire (espace après ;) ou ligne commençant par #
#
# Pas de commentaire en fin de ligne : tout ce qui suit = fait partie de la valeur.

$script:GampIniSegment = '[A-Za-z0-9_\-]+'

function Split-GampIniSectionName {
    param([Parameter(Mandatory)][string] $Name)
    $segments = [System.Collections.Generic.List[string]]::new()
    $rest = $Name.Trim()
    while ($rest.Length) {
        if ($rest -match '^"(?<s>[^"]+)"(?<r>.*)$') { $segments.Add($Matches.s); $rest = $Matches.r }
        elseif ($rest -match "^(?<s>$script:GampIniSegment)(?<r>.*)$") { $segments.Add($Matches.s); $rest = $Matches.r }
        else { return $null }
        if ($rest.Length) {
            if (-not $rest.StartsWith('.')) { return $null }
            $rest = $rest.Substring(1)
            if (-not $rest.Length) { return $null }
        }
    }
    if (-not $segments.Count) { return $null }
    , $segments.ToArray()
}

function Format-GampIniSectionName {
    param([Parameter(Mandatory)][string[]] $Segments)
    ($Segments | ForEach-Object { if ($_ -match "^$script:GampIniSegment$") { $_ } else { "`"$_`"" } }) -join '.'
}

function ConvertFrom-GampIniValue {
    param([string] $Raw)
    $v = $Raw.Trim()
    if ($v.Length -ge 2 -and $v.StartsWith('"') -and $v.EndsWith('"')) { $v = $v.Substring(1, $v.Length - 2) }
    $v
}

# Analyse ligne par ligne. Type : blank, comment, section, option, commented.
function Read-GampIniLine {
    param([string[]] $Lines = @(), [string] $Source = 'gamp.ini')
    $section = $null
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $line = $Lines[$i]
        $t = $line.Trim()
        $entry = [ordered]@{ Index = $i; Type = $null; Section = $section; Key = $null; Value = $null }
        if ($t -eq '') { $entry.Type = 'blank' }
        elseif ($t -match '^\[(?<name>.+)\]$') {
            $segments = Split-GampIniSectionName $Matches.name
            if (-not $segments) { throw (New-GampError config_invalid "$Source ligne $($i + 1) : nom de section invalide '$t'") }
            $section = $segments
            $entry.Type = 'section'; $entry.Section = $segments
        }
        elseif ($t -match '^;(?<key>[A-Za-z0-9_][A-Za-z0-9_.\-]*)\s*=(?<value>.*)$') {
            $entry.Type = 'commented'; $entry.Key = $Matches.key; $entry.Value = ConvertFrom-GampIniValue $Matches.value
        }
        elseif ($t.StartsWith(';') -or $t.StartsWith('#')) { $entry.Type = 'comment' }
        elseif ($t -match '^(?<key>[^=\s][^=]*?)\s*=(?<value>.*)$') {
            if ($null -eq $section) { throw (New-GampError config_invalid "$Source ligne $($i + 1) : option hors de toute section '$t'") }
            $entry.Type = 'option'; $entry.Key = $Matches.key; $entry.Value = ConvertFrom-GampIniValue $Matches.value
        }
        else { throw (New-GampError config_invalid "$Source ligne $($i + 1) : ligne non reconnue '$t'") }
        [pscustomobject] $entry
    }
}

function Get-GampIniNode {
    param([System.Collections.IDictionary] $Root, [string[]] $Segments, [string] $Source)
    $node = $Root
    foreach ($s in $Segments) {
        if (-not $node.Contains($s)) { $node[$s] = [ordered]@{} }
        elseif ($node[$s] -isnot [System.Collections.IDictionary]) {
            throw (New-GampError config_invalid "$Source : '$s' est à la fois une option et une section")
        }
        $node = $node[$s]
    }
    $node
}

# Dictionnaire imbriqué des options actives ; -IncludeCommented ajoute les options commentées (valeurs par défaut).
function ConvertFrom-GampIni {
    param([string[]] $Lines = @(), [switch] $IncludeCommented, [string] $Source = 'gamp.ini')
    $root = [ordered]@{}
    foreach ($e in (Read-GampIniLine $Lines $Source)) {
        if ($e.Type -eq 'section') { [void] (Get-GampIniNode $root $e.Section $Source); continue }
        if ($e.Type -ne 'option' -and -not ($IncludeCommented -and $e.Type -eq 'commented' -and $e.Section)) { continue }
        $node = Get-GampIniNode $root $e.Section $Source
        if ($node.Contains($e.Key) -and $node[$e.Key] -is [System.Collections.IDictionary]) {
            throw (New-GampError config_invalid "$Source ligne $($e.Index + 1) : '$($e.Key)' est à la fois une option et une section")
        }
        $node[$e.Key] = $e.Value
    }
    $root
}

function Test-GampIniSameSection {
    param([string[]] $A, [string[]] $B)
    if ($null -eq $A -or $null -eq $B -or $A.Count -ne $B.Count) { return $false }
    for ($i = 0; $i -lt $A.Count; $i++) { if ($A[$i] -cne $B[$i]) { return $false } }
    $true
}

# Bornes d'une section : index de l'en-tête et de sa dernière ligne utile. Les commentaires collés à l'en-tête
# de la section suivante (sans ligne vide) documentent cette section-là et ne sont pas comptés.
function Find-GampIniSection {
    param([object[]] $Entries, [string[]] $Segments)
    $header = $Entries | Where-Object { $_.Type -eq 'section' -and (Test-GampIniSameSection $_.Section $Segments) } | Select-Object -First 1
    if (-not $header) { return $null }
    $next = $Entries | Where-Object { $_.Type -eq 'section' -and $_.Index -gt $header.Index } | Select-Object -First 1
    $last = if ($next) { $next.Index - 1 } else { $Entries.Count - 1 }
    if ($next) { while ($last -gt $header.Index -and $Entries[$last].Type -eq 'comment') { $last-- } }
    while ($last -gt $header.Index -and $Entries[$last].Type -eq 'blank') { $last-- }
    [pscustomobject]@{ Header = $header.Index; Last = $last }
}

# Écrit une valeur en conservant le reste du fichier : remplace l'option active, sinon décommente l'option
# commentée, sinon ajoute la ligne en fin de section (ou crée la section).
function Set-GampIniValue {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][System.Collections.Generic.List[string]] $Lines,
        [Parameter(Mandatory)][string[]] $Section,
        [Parameter(Mandatory)][string] $Key,
        [AllowEmptyString()][string] $Value
    )
    $text = if ($Value -ne '' -and ($Value -ne $Value.Trim())) { "$Key = `"$Value`"" } elseif ($Value -eq '') { "$Key =" } else { "$Key = $Value" }
    $entries = @(Read-GampIniLine $Lines.ToArray())
    $inSection = @($entries | Where-Object { $_.Type -in 'option', 'commented' -and (Test-GampIniSameSection $_.Section $Section) -and $_.Key -ceq $Key })
    $active = $inSection | Where-Object Type -eq 'option' | Select-Object -Last 1
    if ($active) { $Lines[$active.Index] = $text; return 'updated' }
    $commented = $inSection | Where-Object Type -eq 'commented' | Select-Object -First 1
    if ($commented) { $Lines[$commented.Index] = $text; return 'uncommented' }
    $bounds = Find-GampIniSection $entries $Section
    if ($bounds) { $Lines.Insert($bounds.Last + 1, $text); return 'added' }
    if ($Lines.Count -and $Lines[$Lines.Count - 1].Trim() -ne '') { $Lines.Add('') }
    $Lines.Add("[$(Format-GampIniSectionName $Section)]")
    $Lines.Add($text)
    'created'
}

# Retire une option active d'une section ; renvoie $true si une ligne a été retirée.
function Remove-GampIniValue {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][System.Collections.Generic.List[string]] $Lines,
        [Parameter(Mandatory)][string[]] $Section,
        [Parameter(Mandatory)][string] $Key
    )
    $entries = @(Read-GampIniLine $Lines.ToArray())
    $found = @($entries | Where-Object { $_.Type -eq 'option' -and (Test-GampIniSameSection $_.Section $Section) -and $_.Key -ceq $Key } | Sort-Object Index -Descending)
    foreach ($e in $found) { $Lines.RemoveAt($e.Index) }
    [bool] $found.Count
}

# Retire une section entière (en-tête et lignes jusqu'à la section suivante, ligne vide qui suit comprise).
function Remove-GampIniSection {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][System.Collections.Generic.List[string]] $Lines,
        [Parameter(Mandatory)][string[]] $Section
    )
    $bounds = Find-GampIniSection @(Read-GampIniLine $Lines.ToArray()) $Section
    if (-not $bounds) { return $false }
    $last = $bounds.Last
    if ($last + 1 -lt $Lines.Count -and $Lines[$last + 1].Trim() -eq '') { $last++ }
    $Lines.RemoveRange($bounds.Header, $last - $bounds.Header + 1)
    $true
}

# Ajoute au fichier utilisateur, en commentaire, les options et sections du modèle qui lui manquent
# (avec les lignes de documentation qui les précèdent). Les valeurs de l'utilisateur ne sont jamais modifiées.
function Sync-GampIniFromTemplate {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][System.Collections.Generic.List[string]] $Lines,
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]] $Template
    )
    $added = [System.Collections.Generic.List[string]]::new()
    $tEntries = @(Read-GampIniLine $Template 'gamp.ini.dist')

    # Sections absentes : bloc complet du modèle (commentaires de tête compris)
    foreach ($h in ($tEntries | Where-Object Type -eq 'section')) {
        $uEntries = @(Read-GampIniLine $Lines.ToArray())
        if (Find-GampIniSection $uEntries $h.Section) { continue }
        $start = $h.Index
        while ($start -gt 0 -and $tEntries[$start - 1].Type -eq 'comment') { $start-- }
        # Fin du bloc : avant la section suivante et avant les commentaires collés à son en-tête (sa documentation)
        $next = $tEntries | Where-Object { $_.Type -eq 'section' -and $_.Index -gt $h.Index } | Select-Object -First 1
        $end = if ($next) { $next.Index - 1 } else { $tEntries.Count - 1 }
        if ($next) { while ($end -gt $h.Index -and $tEntries[$end].Type -eq 'comment') { $end-- } }
        while ($end -gt $h.Index -and $tEntries[$end].Type -eq 'blank') { $end-- }
        if ($Lines.Count -and $Lines[$Lines.Count - 1].Trim() -ne '') { $Lines.Add('') }
        for ($i = $start; $i -le $end; $i++) { $Lines.Add($Template[$i]) }
        $added.Add("[$(Format-GampIniSectionName $h.Section)]")
    }

    # Options absentes d'une section existante : ajoutées commentées, avec leur documentation
    foreach ($o in ($tEntries | Where-Object { $_.Type -in 'option', 'commented' })) {
        $uEntries = @(Read-GampIniLine $Lines.ToArray())
        $exists = $uEntries | Where-Object { $_.Type -in 'option', 'commented' -and $_.Key -ceq $o.Key -and (Test-GampIniSameSection $_.Section $o.Section) }
        if ($exists) { continue }
        $bounds = Find-GampIniSection $uEntries $o.Section
        if (-not $bounds) { continue }
        $doc = @()
        $j = $o.Index - 1
        while ($j -ge 0 -and $tEntries[$j].Type -eq 'comment') { $doc = , $Template[$j] + $doc; $j-- }
        $line = $Template[$o.Index].Trim()
        $block = @($doc) + $(if ($o.Type -eq 'commented') { $line } else { ";$line" })
        $Lines.InsertRange($bounds.Last + 1, [string[]] $block)
        $added.Add("[$(Format-GampIniSectionName $o.Section)] $($o.Key)")
    }
    , $added.ToArray()
}
