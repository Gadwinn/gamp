# Menu interactif (gamp sans argument) : trois colonnes générées depuis le registre (groupes, commandes, paramètres et
# résultat), souris et clavier, sans jamais quitter l'écran. Chaque action lance « gamp <commande> » dans un processus
# à part (même chemin que la ligne de commande) ; les commandes au premier plan s'ouvrent dans un onglet à part.

$script:GampMenuLabels = [ordered]@{
    general = 'Général'; apache = 'Apache'; php = 'PHP'; mariadb = 'MariaDB'; db = 'Bases'; site = 'Sites'; https = 'HTTPS'
    mailpit = 'Mailpit'; config = 'Configuration'; path = 'PATH'; download = 'Téléchargements'; vcredist = 'Visual C++'; mcp = 'Claude Desktop'
}
# Commandes rangées ailleurs que sous leur premier mot.
$script:GampMenuMove = @{ backup = 'db'; restore = 'db'; 'admin check' = 'general' }
$script:GampMenuGeneralOrder = @('status', 'start', 'stop', 'restart', 'doctor', 'upgrade', 'self-update', 'log', 'install', 'install system', 'migrate', 'version', 'admin check')
$script:GampMenuHidden = @('help', 'menu', 'mcp', 'migrate system')

function Test-GampMenuAvailable {
    [Environment]::UserInteractive -and -not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected
}

# Groupes du menu : @{ Key; Label; Items = @{ Label; Command } }, dans l'ordre d'affichage.
function Get-GampMenuGroup {
    $commands = @(Get-GampCommand | Where-Object { $_.Name -notin $script:GampMenuHidden })
    $multi = @($commands | Where-Object { $_.Words.Count -gt 1 } | ForEach-Object { $_.Words[0] } | Select-Object -Unique)
    $byKey = [ordered]@{}
    foreach ($c in $commands) {
        $key = if ($script:GampMenuMove.ContainsKey($c.Name)) { $script:GampMenuMove[$c.Name] }
               elseif ($c.Words.Count -gt 1 -and $c.Words[0] -in $multi -and $c.Name -ne 'install system') { $c.Words[0] }
               else { 'general' }
        $label = if ($key -eq 'general' -or $c.Words[0] -ne $key) { $c.Name } else { ($c.Words | Select-Object -Skip 1) -join ' ' }
        if (-not $byKey.Contains($key)) { $byKey[$key] = [Collections.Generic.List[object]]::new() }
        $byKey[$key].Add([pscustomobject]@{ Label = $label; Command = $c })
    }
    $keys = @($script:GampMenuLabels.Keys | Where-Object { $byKey.Contains($_) }) + @($byKey.Keys | Where-Object { -not $script:GampMenuLabels.Contains($_) } | Sort-Object)
    foreach ($k in $keys) {
        $items = @($byKey[$k])
        if ($k -eq 'general') {
            $items = @($items | Sort-Object { $i = [Array]::IndexOf($script:GampMenuGeneralOrder, $_.Command.Name); if ($i -lt 0) { 99 } else { $i } })
        }
        $label = if ($script:GampMenuLabels.Contains($k)) { $script:GampMenuLabels[$k] } else { $k.Substring(0, 1).ToUpperInvariant() + $k.Substring(1) }
        [pscustomobject]@{ Key = $k; Label = $label; Items = $items }
    }
}

# Formulaire d'une commande : un champ par paramètre ; Choices = propositions (←→), Values = seules valeurs possibles.
function New-GampMenuForm {
    param([Parameter(Mandatory)] $Command)
    $fields = foreach ($p in $Command.Parameters) {
        [pscustomobject]@{
            P       = $p
            Choices = @(Get-GampParameterChoice $p)
            Strict  = [bool] $p.Values.Count
            Value   = if ($p.Type -eq 'switch') { $false } else { '' }
        }
    }
    [pscustomobject]@{ Command = $Command; Fields = @($fields); Row = 0; Editing = $false; Backup = ''; Message = '' }
}

# Arguments de la ligne de commande : positionnels dans l'ordre tant qu'il n'y a pas de trou, puis par leur nom.
# Valeur "" = chaîne vide (site set x php "") ; paramètre variadique : valeurs séparées par des espaces ou des virgules.
function Get-GampMenuArgument {
    param([Parameter(Mandatory)] $Form)
    $list = [Collections.Generic.List[string]]::new()
    foreach ($w in $Form.Command.Words) { $list.Add($w) }
    $gap = $false
    foreach ($f in $Form.Fields) {
        $p = $f.P
        if ($p.Type -eq 'switch') { if ($f.Value) { $list.Add("--$($p.Name)") }; continue }
        $raw = "$($f.Value)".Trim()
        if ($raw -eq '') { if ($p.Positional) { $gap = $true }; continue }
        $value = if ($raw -eq '""' -or $raw -eq "''") { '' } else { $raw }
        if ($p.Variadic) {
            foreach ($v in ($raw -split '[\s,]+' | Where-Object { $_ })) { if ($gap) { $list.Add("--$($p.Name)") }; $list.Add($v) }
            continue
        }
        if ($p.Positional -and -not $gap) { $list.Add($value) } else { $list.Add("--$($p.Name)"); $list.Add($value) }
    }
    $list.ToArray()
}

function Format-GampMenuCommandLine {
    param([string[]] $Arguments)
    $parts = foreach ($a in $Arguments) {
        if ($a -eq '') { '""' } elseif ($a -match '[\s"''`$;&|<>()]') { "'" + $a.Replace("'", "''") + "'" } else { $a }
    }
    'gamp ' + ($parts -join ' ')
}

function Test-GampMenuForeground {
    param([Parameter(Mandatory)] $Form)
    $Form.Command.Foreground -or [bool] @($Form.Fields | Where-Object { $_.P.Foreground -and $_.Value }).Count
}

# Découpe un texte en lignes de $Width caractères au plus (aux espaces si possible).
function Split-GampMenuText {
    param([AllowEmptyString()][string] $Text, [int] $Width)
    if ($Width -lt 4) { $Width = 4 }
    foreach ($para in ($Text -split "`r?`n")) {
        $line = $para.Replace("`t", '    ')
        if ($line -eq '') { ''; continue }
        while ($line.Length -gt $Width) {
            $cut = $line.LastIndexOf(' ', $Width)
            if ($cut -lt $Width / 3) { $cut = $Width }
            $line.Substring(0, $cut).TrimEnd()
            $line = $line.Substring($cut).TrimStart()
        }
        $line = $line.TrimEnd()
        if ($line -ne '') { $line }
    }
}

# Texte coupé ou complété à la largeur, puis stylé (les codes couleur ne comptent pas dans la largeur).
function Format-GampMenuCell {
    param([AllowEmptyString()][string] $Text, [int] $Width, [string] $Style = '')
    if ($Width -le 0) { return '' }
    if ($Text.Length -gt $Width) { $Text = $Text.Substring(0, [Math]::Max(0, $Width - 1)) + '…' }
    $Text = $Text.PadRight($Width)
    if ($Style) { "$Style$Text$($PSStyle.Reset)" } else { $Text }
}

# ----- processus enfants ------------------------------------------------------------------------------------------

function Get-GampMenuProcessArgument {
    param([string[]] $Arguments)
    @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:GampHome 'gamp.ps1')) + @($Arguments)
}

# Lance gamp dans un processus caché ; sa sortie est lue au fil de l'eau par Update-GampMenuJob.
function Start-GampMenuJob {
    param([string[]] $Arguments, [string] $Kind = 'command')
    $psi = [Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
    foreach ($a in (Get-GampMenuProcessArgument $Arguments)) { $psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true     # entrée fermée : gamp sait que personne ne répondra à une question
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $psi.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    $psi.WorkingDirectory = (Get-GampPath).Root
    $proc = [Diagnostics.Process]::Start($psi)
    $proc.StandardInput.Close()
    [pscustomobject]@{
        Kind = $Kind; Arguments = $Arguments; Process = $proc
        OutTask = $proc.StandardOutput.ReadLineAsync(); ErrTask = $proc.StandardError.ReadLineAsync()
        OutDone = $false; ErrDone = $false
        Lines = [Collections.Generic.List[object]]::new(); Out = [Text.StringBuilder]::new()
        Started = [DateTime]::UtcNow; Ended = $null; ExitCode = $null
    }
}

# Relève la sortie disponible ; renvoie $true si quelque chose a changé.
function Update-GampMenuJob {
    param($Job)
    if (-not $Job -or $Job.Ended) { return $false }
    $changed = $false
    while (-not $Job.OutDone -and $Job.OutTask.IsCompleted) {
        $line = $Job.OutTask.Result
        if ($null -eq $line) { $Job.OutDone = $true; break }
        [void] $Job.Out.AppendLine($line)
        $Job.Lines.Add([pscustomobject]@{ Text = ($line -replace "\x1b\[[0-9;?]*[A-Za-z]", ''); Err = $false })
        $Job.OutTask = $Job.Process.StandardOutput.ReadLineAsync(); $changed = $true
    }
    while (-not $Job.ErrDone -and $Job.ErrTask.IsCompleted) {
        $line = $Job.ErrTask.Result
        if ($null -eq $line) { $Job.ErrDone = $true; break }
        $Job.Lines.Add([pscustomobject]@{ Text = ($line -replace "\x1b\[[0-9;?]*[A-Za-z]", ''); Err = $true })
        $Job.ErrTask = $Job.Process.StandardError.ReadLineAsync(); $changed = $true
    }
    if ($Job.OutDone -and $Job.ErrDone -and $Job.Process.HasExited) {
        $Job.Process.WaitForExit()
        $Job.ExitCode = $Job.Process.ExitCode
        $Job.Ended = [DateTime]::UtcNow
        $Job.Process.Dispose()
        $changed = $true
    }
    $changed
}

# Commande au premier plan : nouvel onglet de Windows Terminal, sinon nouvelle fenêtre.
function Start-GampMenuTab {
    param([string[]] $Arguments)
    $pwsh = (Get-Process -Id $PID).Path
    $root = (Get-GampPath).Root
    $inner = @($pwsh) + @(Get-GampMenuProcessArgument $Arguments)
    $wt = Get-Command wt.exe -ErrorAction SilentlyContinue
    if ($env:WT_SESSION -and $wt) {
        $wtArgs = @('-w', '0', 'new-tab', '--title', "gamp $($Arguments -join ' ')", '-d', $root) + $inner
        # « ; » sépare les commandes de wt : à échapper dans les arguments
        Start-Process -FilePath $wt.Source -ArgumentList (($wtArgs | ForEach-Object { ConvertTo-GampQuotedArgument ($_ -replace ';', '\;') }) -join ' ')
        return 'onglet'
    }
    Start-Process -FilePath $pwsh -WorkingDirectory $root -ArgumentList ((@($inner | Select-Object -Skip 1) | ForEach-Object { ConvertTo-GampQuotedArgument $_ }) -join ' ')
    'fenêtre'
}

# ----- console ----------------------------------------------------------------------------------------------------

function Initialize-GampMenuConsole {
    if (-not ('Gamp.MenuConsole' -as [type])) {
        Add-Type -Namespace Gamp -Name MenuConsole -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int h);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr h, out uint m);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr h, uint m);
'@
    }
    [Gamp.MenuConsole]::GetStdHandle(-10)
}

# Souris : entrée VT (0x200), drapeaux étendus (0x80) sans sélection rapide (0x40), puis signalement SGR des clics.
function Enable-GampMenuMouse {
    param($State)
    if ($State.NoMouse) { return }
    $mode = [uint32] 0; [void] [Gamp.MenuConsole]::GetConsoleMode($State.Handle, [ref] $mode)
    [void] [Gamp.MenuConsole]::SetConsoleMode($State.Handle, (($mode -bor 0x200 -bor 0x80) -band (-bnot 0x40)))
    [Console]::Write("$([char]27)[?1000h$([char]27)[?1006h")
}

function Read-GampMenuInput {
    $e = [char] 27
    $k = [Console]::ReadKey($true)
    switch ($k.Key) {
        'UpArrow' { return 'up' } 'DownArrow' { return 'down' } 'LeftArrow' { return 'left' } 'RightArrow' { return 'right' }
        'Enter' { return 'enter' } 'Backspace' { return 'backspace' } 'Tab' { return 'tab' } 'Spacebar' { return 'space' }
        'PageUp' { return 'pageup' } 'PageDown' { return 'pagedown' }
    }
    switch ([int] $k.KeyChar) { 3 { return 'quit' } 13 { return 'enter' } 8 { return 'backspace' } 127 { return 'backspace' } 9 { return 'tab' } 32 { return 'space' } }
    if ($k.KeyChar -ne $e) { return [string] $k.KeyChar }
    Start-Sleep -Milliseconds 5
    if (-not [Console]::KeyAvailable) { return 'esc' }
    $seq = ''
    while ([Console]::KeyAvailable) {
        $ch = [Console]::ReadKey($true).KeyChar; $seq += $ch
        if ($seq.Length -gt 1 -and $ch -match '[A-Za-z~]') { break }
    }
    switch -Regex -CaseSensitive ($seq) {
        '^\[A$' { return 'up' } '^\[B$' { return 'down' } '^\[C$' { return 'right' } '^\[D$' { return 'left' }
        '^\[5~$' { return 'pageup' } '^\[6~$' { return 'pagedown' }
        # M = appui (le relâchement, m, est ignoré : un clic = une action)
        '^\[<(\d+);(\d+);(\d+)M$' { return [pscustomobject]@{ Button = [int] $Matches[1]; X = [int] $Matches[2]; Y = [int] $Matches[3] } }
    }
    $null
}

# ----- affichage --------------------------------------------------------------------------------------------------

function Format-GampMenuStatus {
    param($Status)
    $s = $PSStyle; $r = $s.Reset; $dim = $s.Foreground.BrightBlack
    if (-not $Status) { return "$dim état…$r" }
    $dot = { param($installed, $running) if (-not $installed) { "$dim–$r" } elseif ($running) { "$($s.Foreground.Green)●$r" } else { "$($s.Foreground.Red)○$r" } }
    $parts = @(
        "Apache $(& $dot $Status.apache.installed $Status.apache.running)"
        "MariaDB $(& $dot $Status.mariadb.installed $Status.mariadb.running)$(if ($Status.mariadb.installed) { " $($Status.mariadb.branch)" })"
        "Mailpit $(& $dot $Status.mailpit.installed $Status.mailpit.running)"
        "PHP $(if ($Status.php.default) { $Status.php.default } else { "$dim–$r" })"
        "HTTPS $(if ($Status.https.trusted) { "$($s.Foreground.Green)●$r" } else { "$dim–$r" })"
        "$($Status.sites) site$(if ($Status.sites -gt 1) { 's' })"
    )
    ' ' + ($parts -join '   ')
}

function Show-GampMenu {
    param($State)
    $s = $PSStyle; $r = $s.Reset; $dim = $s.Foreground.BrightBlack; $rev = $s.Reverse; $bold = $s.Bold
    $size = Get-GampMenuSize
    $State.Size = "$($size.Width) x $($size.Height)"
    $w = [Math]::Max(60, $size.Width)
    $h = [Math]::Max(12, $size.Height)
    $W1 = $State.W1; $W2 = $State.W2; $W3 = $w - $W1 - $W2 - 6
    $groups = $State.Groups
    $group = $groups[$State.G]
    $items = $group.Items
    # Touches (en bas) : coupées entre deux « · » sur autant de lignes que la largeur l'exige
    $editing = $State.Form -and $State.Form.Editing
    $help = switch ($State.Focus) {
            1 { , 'clic ou ↑↓ choisir · → ouvrir · q quitter' }
            2 { , "↑↓ choisir · → ou Entrée : paramètres · ← revenir · q quitter   $dim⚑ admin (UAC)  ↗ onglet à part$r" }
            3 {
                if ($editing) { , 'tape la valeur ("" = vide) · Entrée valider · Échap annuler' }
                else {
                    # La souris de gamp empêche la sélection du terminal, sauf avec Maj (Windows Terminal)
                    $keys = @('↑↓ champ', '←→ choix', 'Espace cocher', 'Entrée modifier / lancer', 'Échap revenir')
                    if (-not $State.NoMouse) { $keys += 'molette : résultat', 'Maj+glisser : sélectionner' }
                    $keyLines = [Collections.Generic.List[string]]::new(); $cur = ''
                    foreach ($k in $keys) {
                        $next = if ($cur) { "$cur · $k" } else { $k }
                        if ($cur -and $next.Length -gt $w - 2) { $keyLines.Add($cur); $cur = $k } else { $cur = $next }
                    }
                    $keyLines.Add($cur)
                    , $keyLines.ToArray()
                }
            }
    }
    $help = @($help | ForEach-Object { $_ })
    $rows = $h - 5 - $help.Count   # en-tête (3 lignes) ; en bas : séparateur, ligne d'aide, touches

    # Colonne 3 : description, champs, bouton, puis résultat (défilable).
    $col3 = [Collections.Generic.List[string]]::new()
    $hit = @{}
    $form = $State.Form
    if ($form) {
        $c = $form.Command
        foreach ($l in (Split-GampMenuText $c.Summary $W3)) { $col3.Add((Format-GampMenuCell $l $W3 $bold)) }
        if ($c.Description) { foreach ($l in (Split-GampMenuText $c.Description $W3)) { $col3.Add((Format-GampMenuCell $l $W3 $dim)) } }
        $col3.Add('')
        $nameWidth = [Math]::Min(18, 2 + (@($form.Fields | ForEach-Object { $_.P.Name.Length }) + 6 | Measure-Object -Maximum).Maximum)
        for ($i = 0; $i -lt $form.Fields.Count; $i++) {
            $f = $form.Fields[$i]
            $selected = $State.Focus -eq 3 -and $i -eq $form.Row
            $name = ($f.P.Name + $(if ($f.P.Required) { ' *' } else { '' })).PadRight($nameWidth)
            $val = if ($f.P.Type -eq 'switch') { if ($f.Value) { '[x]' } else { '[ ]' } }
                   elseif ($form.Editing -and $selected) { "$($f.Value)▏" }
                   elseif ($f.Choices.Count) { "‹ $(if ($f.Value) { $f.Value } else { '—' }) ›" }
                   elseif ($f.Value) { $f.Value }
                   elseif ($null -ne $f.P.Default) { "(défaut : $($f.P.Default))" }
                   else { '…' }
            $hit[$col3.Count] = "field:$i"
            $col3.Add((Format-GampMenuCell "$name $val" $W3 $(if ($selected) { $rev } else { '' })))
        }
        if ($form.Fields.Count) { $col3.Add('') }
        $label = if (Test-GampMenuForeground $form) { '[ Ouvrir dans un onglet ]' } elseif ($c.RequiresAdmin) { '[ Lancer (admin) ]' } else { '[ Lancer ]' }
        $hit[$col3.Count] = 'run'
        $col3.Add((Format-GampMenuCell $label $W3 $(if ($State.Focus -eq 3 -and $form.Row -eq $form.Fields.Count) { $rev } else { $bold })))
        $col3.Add((Format-GampMenuCell (Format-GampMenuCommandLine (Get-GampMenuArgument $form)) $W3 $s.Foreground.Cyan))
    }
    $job = $State.Job
    if ($job) {
        $col3.Add('')
        $out = [Collections.Generic.List[string]]::new()
        $out.Add((Format-GampMenuCell ('> ' + (Format-GampMenuCommandLine $job.Arguments)) $W3 $s.Foreground.Cyan))
        foreach ($line in $job.Lines) {
            $style = if (-not $line.Err) { '' } elseif ($line.Text.StartsWith('ERREUR')) { $s.Foreground.Red } else { $s.Foreground.Yellow }
            foreach ($l in (Split-GampMenuText $line.Text $W3)) { $out.Add((Format-GampMenuCell $l $W3 $style)) }
        }
        if ($job.Ended) {
            $secs = ($job.Ended - $job.Started).TotalSeconds.ToString('0.0')
            $out.Add($(if ($job.ExitCode -eq 0) { Format-GampMenuCell "✓ terminé ($secs s)" $W3 $s.Foreground.Green } else { Format-GampMenuCell "✗ échec, code $($job.ExitCode) ($secs s)" $W3 $s.Foreground.Red }))
        } else {
            $spin = '⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'[[int](([DateTime]::UtcNow - $job.Started).TotalMilliseconds / 100) % 10]
            $out.Add((Format-GampMenuCell "$spin en cours… $([int]([DateTime]::UtcNow - $job.Started).TotalSeconds) s" $W3 $dim))
        }
        # Défilement : la fin reste visible, sauf si l'utilisateur remonte (molette, Page préc.).
        $room = [Math]::Max(3, $rows - $col3.Count)
        $maxScroll = [Math]::Max(0, $out.Count - $room)
        if ($State.Scroll -gt $maxScroll) { $State.Scroll = $maxScroll }
        $start = $out.Count - $room - $State.Scroll
        if ($start -lt 0) { $start = 0 }
        if ($start -gt 0) { $out[$start] = Format-GampMenuCell "↑ $start ligne$(if ($start -gt 1) { 's' }) plus haut (molette)" $W3 $dim }
        for ($i = $start; $i -lt [Math]::Min($out.Count, $start + $room); $i++) { $col3.Add($out[$i]) }
        if ($State.Scroll -gt 0 -and $col3.Count) { $col3[$col3.Count - 1] = Format-GampMenuCell "↓ $($State.Scroll) ligne$(if ($State.Scroll -gt 1) { 's' }) plus bas" $W3 $dim }
    } elseif (-not $form) {
        $col3.Add((Format-GampMenuCell "$($items.Count) commande$(if ($items.Count -gt 1) { 's' })" $W3 $dim))
    }
    $State.Hit = $hit

    $lines = [Collections.Generic.List[string]]::new()
    $title = " $bold" + 'gamp' + "$r " + (Format-GampMenuStatus $State.Status)
    $lines.Add($title)
    $lines.Add(' ' + ('─' * ($w - 2)))
    $lines.Add('')
    for ($i = 0; $i -lt $rows; $i++) {
        $c1 = if ($i -lt $groups.Count) {
            $st = if ($i -eq $State.G) { if ($State.Focus -eq 1) { $rev } else { $bold } } else { '' }
            Format-GampMenuCell " $($groups[$i].Label)" $W1 $st
        } else { ' ' * $W1 }
        $c2 = if ($i -lt $items.Count) {
            $it = $items[$i]
            $st = if ($i -eq $State.C -and $State.Focus -ge 2) { if ($State.Focus -eq 2) { $rev } else { $bold } } else { '' }
            $mark = if ($it.Command.Foreground) { ' ↗' } elseif ($it.Command.RequiresAdmin) { ' ⚑' } else { '' }
            Format-GampMenuCell " $($it.Label)$mark" $W2 $st
        } else { ' ' * $W2 }
        $c3 = if ($i -lt $col3.Count) { $col3[$i] } else { '' }
        $lines.Add("$c1 │ $c2 │ $c3")
    }
    $lines.Add(' ' + ('─' * ($w - 2)))
    # Ligne d'aide fixe : message, sinon ce qui est sélectionné (le reste de l'écran ne bouge pas).
    $context = if ($State.Message) { Format-GampMenuCell " $($State.Message)" ($w - 1) $s.Foreground.Yellow }
               elseif ($form -and $form.Message) { Format-GampMenuCell " $($form.Message)" ($w - 1) $s.Foreground.Yellow }
               else { Format-GampMenuCell " $(Get-GampMenuContext $State)" ($w - 1) }
    $lines.Add($context)
    foreach ($l in $help) { $lines.Add(" $dim$l$r") }
    # Une seule écriture sans effacer l'écran : chaque ligne écrase l'ancienne (pas de clignotement).
    $e = [char] 27
    Write-GampMenuFrame ("$e[?2026h$e[?25l$e[H" + (($lines | ForEach-Object { "$_$e[K" }) -join "`r`n") + "$e[J$e[?2026l")
}

# Texte de la ligne d'aide : groupe, commande, champ ou bouton sélectionné.
function Get-GampMenuContext {
    param($State)
    $group = $State.Groups[$State.G]
    switch ($State.Focus) {
        1 { return "$($group.Label) : $($group.Items.Count) commande$(if ($group.Items.Count -gt 1) { 's' })" }
        2 {
            $c = $group.Items[$State.C].Command
            $extra = if ($c.Foreground) { ' (s''ouvre dans un onglet à part)' } elseif ($c.RequiresAdmin) { ' (admin : fenêtre UAC)' } else { '' }
            return "$($c.Summary)$extra"
        }
    }
    $form = $State.Form
    if (-not $form) { return '' }
    if ($form.Row -ge $form.Fields.Count) {
        if (Test-GampMenuForeground $form) { return 'Ouvre la commande dans un onglet à part (Ctrl+C dans l''onglet pour l''arrêter)' }
        if ($form.Command.RequiresAdmin) { return 'Lance la commande ; Windows demande les droits administrateur (fenêtre UAC)' }
        return 'Lance la commande ; le résultat s''affiche dessous'
    }
    $p = $form.Fields[$form.Row].P
    $parts = @("$($p.Name) : $($p.Description)")
    if ($p.Required) { $parts += 'obligatoire' }
    if ($null -ne $p.Default -and $p.Type -ne 'switch') { $parts += "défaut : $($p.Default)" }
    $parts -join ' · '
}

function Get-GampMenuSize { [pscustomobject]@{ Width = [Console]::WindowWidth; Height = [Console]::WindowHeight } }
function Write-GampMenuFrame { param([string] $Frame) [Console]::Write($Frame) }

# ----- actions ----------------------------------------------------------------------------------------------------

function Open-GampMenuForm {
    param($State)
    $State.Form = New-GampMenuForm $State.Groups[$State.G].Items[$State.C].Command
    $State.Focus = 3
    if ($State.Job -and $State.Job.Ended) { $State.Job = $null }   # le résultat précédent ne reste pas sous une autre commande
}

function Move-GampMenuChoice {
    param($Field, [int] $Delta)
    $list = @('') + @($Field.Choices)
    $i = [Array]::IndexOf($list, [string] $Field.Value); if ($i -lt 0) { $i = 0 }
    $Field.Value = $list[($i + $Delta + $list.Count) % $list.Count]
}

function Invoke-GampMenuRun {
    param($State)
    $form = $State.Form
    $form.Message = ''
    $missing = @($form.Fields | Where-Object { $_.P.Required -and "$($_.Value)".Trim() -eq '' } | ForEach-Object { $_.P.Name })
    if ($missing.Count) { $form.Message = "À remplir : $($missing -join ', ')"; return }
    $arguments = Get-GampMenuArgument $form
    if (Test-GampMenuForeground $form) {
        try { $where = Start-GampMenuTab $arguments; $form.Message = "Ouvert dans un $where à part (Ctrl+C pour l'arrêter)." }
        catch { $form.Message = "Ouverture impossible : $($_.Exception.Message)" }
        return
    }
    if ($State.Job -and -not $State.Job.Ended) { $form.Message = 'Une commande est déjà en cours.'; return }
    $State.Scroll = 0
    $State.Job = Start-GampMenuJob $arguments
}

function Start-GampMenuStatus {
    param($State)
    if ($State.StatusJob -and -not $State.StatusJob.Ended) { return }
    $State.StatusJob = Start-GampMenuJob @('status', '--json') 'status'
    $State.StatusAt = [DateTime]::UtcNow
}

function Update-GampMenuStatus {
    param($State)
    $job = $State.StatusJob
    if (-not $job -or $job.Ended) { return $false }
    [void] (Update-GampMenuJob $job)
    if (-not $job.Ended) { return $false }
    try { $State.Status = (ConvertFrom-Json $job.Out.ToString() -AsHashtable).data } catch { }
    $true
}

function Invoke-GampMenuFormKey {
    param($State, $In)
    $form = $State.Form
    $onButton = $form.Row -ge $form.Fields.Count
    $f = if ($onButton) { $null } else { $form.Fields[$form.Row] }
    if ($form.Editing) {
        switch ($In) {
            'enter' { $form.Editing = $false }
            'tab' { $form.Editing = $false; $form.Row = [Math]::Min($form.Fields.Count, $form.Row + 1) }
            'esc' { $form.Editing = $false; $f.Value = $form.Backup }
            'backspace' { if ($f.Value.Length) { $f.Value = $f.Value.Substring(0, $f.Value.Length - 1) } }
            'space' { $f.Value += ' ' }
            default { if ($In -is [string] -and $In.Length -eq 1) { $f.Value += $In } }
        }
        return
    }
    switch ($In) {
        'up' { $form.Row = [Math]::Max(0, $form.Row - 1) }
        { $_ -in 'down', 'tab' } { $form.Row = [Math]::Min($form.Fields.Count, $form.Row + 1) }
        { $_ -in 'esc', 'backspace' } { $State.Focus = 2 }
        'left' { if ($f -and $f.Choices.Count) { Move-GampMenuChoice $f -1 } else { $State.Focus = 2 } }
        'right' { if ($f -and $f.Choices.Count) { Move-GampMenuChoice $f 1 } }
        'space' { if ($f -and $f.P.Type -eq 'switch') { $f.Value = -not $f.Value } elseif ($f -and $f.Choices.Count) { Move-GampMenuChoice $f 1 } }
        'pageup' { $State.Scroll += 5 }
        'pagedown' { $State.Scroll = [Math]::Max(0, $State.Scroll - 5) }
        'enter' {
            if ($onButton) { Invoke-GampMenuRun $State }
            elseif ($f.P.Type -eq 'switch') { $f.Value = -not $f.Value }
            elseif ($f.Strict) { Move-GampMenuChoice $f 1 }
            else { $form.Backup = $f.Value; $form.Editing = $true }   # texte libre, même avec des propositions
        }
    }
}

function Invoke-GampMenuClick {
    param($State, $Click)
    $row = $Click.Y - 4   # 3 lignes d'en-tête, coordonnées à partir de 1
    $W1 = $State.W1; $W2 = $State.W2
    $inCol3 = $Click.X -gt $W1 + $W2 + 5
    if ($Click.Button -in 64, 65) {
        if ($inCol3) { if ($Click.Button -eq 64) { $State.Scroll += 3 } else { $State.Scroll = [Math]::Max(0, $State.Scroll - 3) } }
        else { Invoke-GampMenuKey $State $(if ($Click.Button -eq 64) { 'up' } else { 'down' }) }
        return
    }
    if ($Click.Button -ne 0 -or $row -lt 0) { return }
    if ($State.Form) { $State.Form.Editing = $false }
    if ($Click.X -le $W1 + 1) {
        if ($row -lt $State.Groups.Count) { $State.G = $row; $State.C = 0; $State.Form = $null; $State.Focus = 2 }
    } elseif (-not $inCol3) {
        if ($row -lt $State.Groups[$State.G].Items.Count) { $State.C = $row; Open-GampMenuForm $State }
    } elseif ($State.Form -and $State.Hit.ContainsKey($row)) {
        $State.Focus = 3
        $action = $State.Hit[$row]
        if ($action -eq 'run') { $State.Form.Row = $State.Form.Fields.Count; Invoke-GampMenuRun $State }
        else { $State.Form.Row = [int] $action.Substring(6); Invoke-GampMenuFormKey $State 'enter' }
    }
}

function Invoke-GampMenuKey {
    param($State, $In)
    $items = $State.Groups[$State.G].Items
    switch ($State.Focus) {
        1 {
            switch ($In) {
                'up' { $State.G = ($State.G - 1 + $State.Groups.Count) % $State.Groups.Count; $State.C = 0; $State.Form = $null }
                'down' { $State.G = ($State.G + 1) % $State.Groups.Count; $State.C = 0; $State.Form = $null }
                { $_ -in 'right', 'enter', 'tab' } { $State.Focus = 2 }
            }
        }
        2 {
            switch ($In) {
                'up' { $State.C = ($State.C - 1 + $items.Count) % $items.Count; $State.Form = $null }
                'down' { $State.C = ($State.C + 1) % $items.Count; $State.Form = $null }
                { $_ -in 'right', 'enter', 'tab' } { Open-GampMenuForm $State }
                { $_ -in 'left', 'esc', 'backspace' } { $State.Focus = 1; $State.Form = $null }
            }
        }
        3 { Invoke-GampMenuFormKey $State $In }
    }
}

function Invoke-GampMenu {
    param([switch] $NoMouse)
    $e = [char] 27
    $state = [pscustomobject]@{
        Groups = @(Get-GampMenuGroup); G = 0; C = 0; Focus = 1; Form = $null; Job = $null; StatusJob = $null; Status = $null
        Scroll = 0; Hit = @{}; Message = ''; Size = ''; W1 = 18; W2 = 26; NoMouse = [bool] $NoMouse; Handle = [IntPtr]::Zero
        StatusAt = [DateTime]::MinValue
    }
    $state.Handle = Initialize-GampMenuConsole
    $originalMode = [uint32] 0
    [void] [Gamp.MenuConsole]::GetConsoleMode($state.Handle, [ref] $originalMode)
    $treatCtrlC = [Console]::TreatControlCAsInput
    [Console]::TreatControlCAsInput = $true
    [Console]::Write("$e[?1049h$e[2J")
    try {
        Enable-GampMenuMouse $state
        Start-GampMenuStatus $state
        Show-GampMenu $state
        while ($true) {
            # Attente d'une touche, en suivant la commande en cours, l'état et la taille de la fenêtre.
            while (-not [Console]::KeyAvailable) {
                $redraw = $false
                if (Update-GampMenuJob $state.Job) {
                    $redraw = $true
                    if ($state.Job.Ended) { Start-GampMenuStatus $state }
                }
                if (Update-GampMenuStatus $state) { $redraw = $true }
                if ($state.Job -and -not $state.Job.Ended) { $redraw = $true }   # compteur de secondes
                $size = Get-GampMenuSize
                if ($state.Size -ne "$($size.Width) x $($size.Height)") { [Console]::Write("$e[2J"); $redraw = $true }
                if ($redraw) { Show-GampMenu $state }
                Start-Sleep -Milliseconds 40
            }
            $in = Read-GampMenuInput
            if ($null -eq $in) { continue }
            $state.Message = ''
            if ($state.Form) { $state.Form.Message = '' }
            # État rafraîchi après chaque commande, et à la première touche passé 10 s (services changés ailleurs)
            if (([DateTime]::UtcNow - $state.StatusAt).TotalSeconds -gt 10) { Start-GampMenuStatus $state }
            $quit = $in -eq 'quit' -or ($in -eq 'q' -and $state.Focus -lt 3) -or ($in -eq 'esc' -and $state.Focus -eq 1)
            if ($quit) {
                if ($state.Job -and -not $state.Job.Ended) { $state.Message = 'Une commande est en cours : attends la fin avant de quitter.' }
                else { return }
            } elseif ($in -is [pscustomobject]) {
                Invoke-GampMenuClick $state $in
            } else {
                Invoke-GampMenuKey $state $in
            }
            Show-GampMenu $state
        }
    } finally {
        [Console]::Write("$e[?1000l$e[?1006l$e[?25h$e[?1049l")
        [void] [Gamp.MenuConsole]::SetConsoleMode($state.Handle, $originalMode)
        [Console]::TreatControlCAsInput = $treatCtrlC
        if ($state.StatusJob -and -not $state.StatusJob.Ended) { try { $state.StatusJob.Process.Kill() } catch { } }
    }
}

Register-GampCommand -Name 'menu' -Foreground `
    -Summary 'Menu interactif : toutes les commandes à la souris ou au clavier (gamp sans argument)' `
    -Description 'Trois colonnes : groupes, commandes, puis paramètres et résultat. Chaque action lance la commande gamp équivalente, affichée sous le bouton.' `
    -Parameters @(@{ Name = 'no-mouse'; Type = 'switch'; Description = 'Clavier seulement (si la souris pose problème dans ce terminal)' }) `
    -Handler {
        param($p, $ctx)
        if ($ctx.Globals.Json -or -not (Test-GampMenuAvailable)) { throw (New-GampError usage 'Le menu demande une console (pas de redirection ni --json).') }
        Invoke-GampMenu -NoMouse:$p['no-mouse']
        $null
    }
