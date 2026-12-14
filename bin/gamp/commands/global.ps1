# Commandes globales : état de tout gamp, démarrage et arrêt des services, mises à jour, journaux, PATH.

# Exécute une action par composant ; une erreur n'empêche pas les suivantes. Renvoie @{ <composant> = résultat ou @{ error } }
# et lève une erreur à la fin si un composant a échoué. Action : bloc, ou @{ Block; Arg } (bloc appelé avec Arg).
# Les blocs voient les variables de l'appelant (portée dynamique) : pas de GetNewClosure, qui perdrait les fonctions de gamp.
function Invoke-GampEachComponent {
    param([Parameter(Mandatory)][System.Collections.IDictionary] $Actions, [string] $What = 'action')
    $results = [ordered]@{}
    $failed = @()
    foreach ($name in $Actions.Keys) {
        $a = $Actions[$name]
        try { $results[$name] = if ($a -is [System.Collections.IDictionary]) { & $a.Block $a.Arg } else { & $a } }
        catch {
            $e = Get-GampInnerError $_.Exception
            $results[$name] = [ordered]@{ error = if ($e) { $e.Message } else { $_.Exception.Message } }
            $failed += $name
        }
    }
    if ($failed.Count) { throw (New-GampError error "$What en échec pour : $($failed -join ', ')." $results) }
    $results
}

# ---------------------------------------------------------------------------------------------------------------
# État, démarrage, arrêt
# ---------------------------------------------------------------------------------------------------------------

Register-GampCommand -Name 'status' -ReadOnly `
    -Summary 'État de tous les composants : versions, services, adresses' `
    -Handler {
        param($p, $ctx)
        $apache = Invoke-GampCommandHandler 'apache status' -Context $ctx
        $phpDefault = Get-GampPhpDefault
        $mariadb = Invoke-GampCommandHandler 'mariadb status' -Context $ctx
        $mailpit = Invoke-GampCommandHandler 'mailpit status' -Context $ctx
        $ca = Get-GampHttpsCa
        $www = (Get-GampApachePath).Www
        [ordered]@{
            apache  = [ordered]@{
                installed = $apache.installed
                version   = if ($apache.installed) { $apache.version } else { $null }
                service   = if ($apache.installed) { $apache.service.state } else { $null }
                running   = $apache.installed -and $apache.processes -gt 0
                url       = if ($apache.installed) { $apache.url } else { $null }
            }
            php     = [ordered]@{
                default  = if ($phpDefault) { $phpDefault.Paths.Branch } else { $null }
                branches = @(Get-GampPhpInstalled | ForEach-Object { $_.Paths.Branch })
            }
            mariadb = [ordered]@{
                installed = $mariadb.installed
                branch    = $mariadb.branch
                version   = $mariadb.version
                service   = $mariadb.service.state
                running   = $mariadb.running
                port      = $mariadb.port
            }
            mailpit = [ordered]@{ installed = $mailpit.installed; version = $mailpit.version; running = $mailpit.running; url = $mailpit.url }
            https   = [ordered]@{ active = [bool] $ca; trusted = if ($ca) { Test-GampHttpsCaTrusted $ca } else { $false } }
            sites   = @(Get-GampSite $www -Quiet).Count
        }
    } `
    -Format {
        param($d)
        $on = { param($running) if ($running) { 'en marche' } else { 'arrêté' } }
        if ($d.apache.installed) { "Apache $($d.apache.version) : $(& $on $d.apache.running) (service : $($d.apache.service)) - $($d.apache.url)" } else { 'Apache : non installé (gamp install)' }
        if ($d.php.default) { "PHP : $($d.php.default) par défaut ($($d.php.branches -join ', '))" } else { 'PHP : non installé (gamp php install)' }
        if ($d.mariadb.installed) { "MariaDB $($d.mariadb.version) : $(& $on $d.mariadb.running), port $($d.mariadb.port) (service : $($d.mariadb.service))" } else { 'MariaDB : non installé' }
        if ($d.mailpit.installed) { "Mailpit $($d.mailpit.version) : $(if ($d.mailpit.running) { "en marche - $($d.mailpit.url)" } else { 'arrêté (gamp mailpit run)' })" } else { 'Mailpit : non installé' }
        "HTTPS : $(if (-not $d.https.active) { 'inactif (gamp https install)' } elseif ($d.https.trusted) { 'actif' } else { 'CA non reconnue par Windows (gamp https install)' })"
        "Sites : $($d.sites) (gamp site list)"
    }

# Action sur les services installés : apache, puis mariadb. Un composant sans service est signalé, pas en erreur.
function Invoke-GampServiceAction {
    param([Parameter(Mandatory)][ValidateSet('start', 'stop', 'restart')][string] $Action, $Context)
    $actions = [ordered]@{}
    $apache = Get-GampApacheInstalled
    if ($apache) {
        $actions.apache = {
            $info = Get-GampApacheServiceInfo $apache.Paths (Get-GampApacheSetting).Service
            if ($info.state -eq 'absent') { 'no-service' } else { (Invoke-GampCommandHandler "apache $Action" -Context $Context).result }
        }
    }
    if (Get-GampMariaDbActive) {
        $actions.mariadb = {
            $info = Get-GampMariaDbServiceInfo (Get-GampMariaDbSetting)
            if ($info.state -eq 'absent') { 'no-service' } else { (Invoke-GampCommandHandler "mariadb $Action" -Context $Context).result }
        }
    }
    if (-not $actions.Count) { throw (New-GampError not_found 'Rien n''est installé : gamp install') }
    Invoke-GampEachComponent $actions $Action
}

function Format-GampServiceResult {
    param($Data)
    $labels = @{ started = 'démarré'; already = 'déjà dans cet état'; stopped = 'arrêté'; restarted = 'redémarré'; absent = 'pas de service'; 'no-service' = 'pas de service (gamp <composant> service install)' }
    foreach ($k in $Data.Keys) { "${k} : $(if ($labels.ContainsKey([string] $Data[$k])) { $labels[[string] $Data[$k]] } else { $Data[$k] })" }
}

Register-GampCommand -Name 'start' `
    -Summary 'Démarre les services de gamp (Apache, MariaDB)' `
    -Description 'Mailpit se lance à part, au premier plan : gamp mailpit run.' `
    -Handler { param($p, $ctx) Invoke-GampServiceAction 'start' $ctx } `
    -Format { param($d) Format-GampServiceResult $d }

Register-GampCommand -Name 'stop' `
    -Summary 'Arrête les services de gamp (Apache, MariaDB)' `
    -Handler { param($p, $ctx) Invoke-GampServiceAction 'stop' $ctx } `
    -Format { param($d) Format-GampServiceResult $d }

Register-GampCommand -Name 'restart' `
    -Summary 'Redémarre les services de gamp (Apache, MariaDB)' `
    -Description 'La configuration d''Apache est régénérée (sites, certificat) avant le redémarrage.' `
    -Handler { param($p, $ctx) Invoke-GampServiceAction 'restart' $ctx } `
    -Format { param($d) Format-GampServiceResult $d }

# ---------------------------------------------------------------------------------------------------------------
# Mises à jour
# ---------------------------------------------------------------------------------------------------------------

# Composants installés et dernière version de leur branche : @{ component; branch; current; latest; update; error }
function Get-GampUpgradePlan {
    param([string] $Component)
    $items = [System.Collections.Generic.List[object]]::new()
    $add = {
        param($comp, $branch, $current, [scriptblock] $latest)
        $item = [ordered]@{ component = $comp; branch = $branch; current = $current; latest = $null; update = $false; error = $null }
        try { $item.latest = & $latest; $item.update = $item.latest -ne $current }
        catch { $e = Get-GampInnerError $_.Exception; $item.error = if ($e) { $e.Message } else { $_.Exception.Message } }
        $items.Add($item)
    }
    if (-not $Component -or $Component -eq 'apache') {
        $a = Get-GampApacheInstalled
        if ($a) {
            & $add 'apache' $a.Paths.Branch "$($a.Marker['version']) + mod_fcgid $($a.Marker['fcgid'])" {
                "$((Resolve-GampRelease 'apache' $a.Paths.Branch).version) + mod_fcgid $((Resolve-GampRelease 'mod_fcgid').version)"
            }
        }
    }
    if (-not $Component -or $Component -eq 'php') {
        foreach ($i in Get-GampPhpInstalled) { & $add 'php' $i.Paths.Branch ([string] $i.Marker['version']) { (Resolve-GampRelease 'php' $i.Paths.Branch).version } }
    }
    if (-not $Component -or $Component -eq 'mariadb') {
        foreach ($i in Get-GampMariaDbInstalled) { & $add 'mariadb' $i.Paths.Branch ([string] $i.Marker['version']) { (Resolve-GampRelease 'mariadb' $i.Paths.Branch).version } }
    }
    if (-not $Component -or $Component -eq 'mailpit') {
        $m = Get-GampMailpitInstalled
        if ($m) { & $add 'mailpit' $null ([string] $m.Marker['version']) { (Resolve-GampRelease 'mailpit').version } }
    }
    $items.ToArray()
}

Register-GampCommand -Name 'upgrade' `
    -Summary 'Met à jour les composants installés (dernier correctif de chaque branche)' `
    -Description 'Relance l''installation de chaque composant qui a une version plus récente dans sa branche : Apache, chaque branche de PHP et de MariaDB, Mailpit. Les données et réglages sont gardés. --dry-run : liste seulement.' `
    -Parameters @(
        @{ Name = 'component'; Positional = $true; Values = @('apache', 'php', 'mariadb', 'mailpit'); Description = 'Un seul composant (défaut : tous)' }
        @{ Name = 'dry-run'; Type = 'switch'; Description = 'Lister les mises à jour disponibles sans rien installer' }
    ) `
    -Examples @('gamp upgrade --dry-run', 'gamp upgrade php') `
    -Handler {
        param($p, $ctx)
        $plan = @(Get-GampUpgradePlan $(if ($p.Contains('component')) { $p.component }))
        if (-not $plan.Count) { throw (New-GampError not_found 'Aucun composant installé à mettre à jour.') }
        if ($p['dry-run']) { return [ordered]@{ dryRun = $true; components = $plan } }
        $interactive = Test-GampInteractive $ctx.Globals
        # Apache en dernier : les mises à jour de PHP l'arrêtent et le relancent déjà
        $order = @('mailpit', 'mariadb', 'php', 'apache')
        $actions = [ordered]@{}
        foreach ($c in $order) {
            foreach ($item in @($plan | Where-Object { $_.component -eq $c -and $_.update -and -not $_.error })) {
                $key = if ($item.branch) { "$c $($item.branch)" } else { $c }
                $block = switch ($c) {
                    'apache' { { param($b) (Install-GampApache -Version $b -Interactive:$interactive).action } }
                    'php' { { param($b) (Install-GampPhp -Version $b -Interactive:$interactive).action } }
                    'mariadb' { { param($b) (Install-GampMariaDb -Version $b -Interactive:$interactive).action } }
                    'mailpit' { { param($b) (Install-GampMailpit -Interactive:$interactive).action } }
                }
                $actions[$key] = @{ Block = $block; Arg = $item.branch }
            }
        }
        foreach ($item in @($plan | Where-Object error)) { Add-GampWarning "$($item.component) $($item.branch) : dernière version inconnue ($($item.error))." }
        $done = if ($actions.Count) { Invoke-GampEachComponent $actions 'Mise à jour' } else { [ordered]@{} }
        [ordered]@{ dryRun = $false; components = $plan; upgraded = $done }
    } `
    -Format {
        param($d)
        foreach ($c in $d.components) {
            $name = if ($c.branch) { "$($c.component) $($c.branch)" } else { $c.component }
            if ($c.error) { "$name : $($c.current) (vérification impossible)" }
            elseif ($c.update) { "$name : $($c.current) -> $($c.latest)$(if ($d.dryRun) { ' (disponible)' } else { '' })" }
            else { "$name : $($c.current) (à jour)" }
        }
        if ($d.dryRun -and @($d.components | Where-Object update).Count) { 'Installer : gamp upgrade' }
    }

# ---------------------------------------------------------------------------------------------------------------
# Journaux
# ---------------------------------------------------------------------------------------------------------------

function Get-GampLogFile {
    param([Parameter(Mandatory)][string] $Name, [string] $Branch)
    $root = (Get-GampPath).Root
    switch ($Name) {
        'apache' { (Get-GampApachePath).ErrorLog }
        'access' { Join-Path $root 'logs\apache-access.log' }
        'mariadb' { Join-Path $root 'logs\mariadb-error.log' }
        'php' {
            if (-not $Branch) {
                $d = Get-GampPhpDefault
                if (-not $d) { throw (New-GampError not_found 'PHP n''est pas installé : gamp php install') }
                $Branch = $d.Paths.Branch
            }
            $file = (Get-GampPhpIniDirective $Branch)['error_log']
            if (-not $file) { throw (New-GampError not_found "PHP $Branch : pas de error_log dans [php.ini] (erreurs envoyées au journal d'Apache : gamp log apache).") }
            [IO.Path]::GetFullPath($file.Trim('"'))
        }
    }
}

Register-GampCommand -Name 'log' -ReadOnly `
    -Summary 'Dernières lignes d''un journal (Apache, accès, PHP, MariaDB)' `
    -Parameters @(
        @{ Name = 'name'; Positional = $true; Required = $true; Values = @('apache', 'access', 'php', 'mariadb'); Description = 'apache (erreurs), access (requêtes), php, mariadb' }
        @{ Name = 'lines'; Type = 'int'; Default = 50; Description = 'Nombre de lignes (50)' }
        @{ Name = 'branch'; Choices = { Get-GampPhpBranchName }; Description = 'Branche de PHP (défaut : branche par défaut)' }
        @{ Name = 'follow'; Type = 'switch'; Foreground = $true; Description = 'Suivre le journal en continu (console seulement, Ctrl+C pour arrêter)' }
    ) `
    -Examples @('gamp log php', 'gamp log apache --lines 200', 'gamp log mariadb --follow') `
    -Handler {
        param($p, $ctx)
        $file = Get-GampLogFile $p.name $(if ($p.Contains('branch')) { $p.branch })
        if ($p.follow) {
            if ($ctx.Globals.Json) { throw (New-GampError invalid_argument '--follow ne s''utilise pas avec --json.') }
            if (-not (Test-Path -LiteralPath $file)) { New-Item -ItemType File -Path $file -Force | Out-Null }
            Write-GampStderr "$file (Ctrl+C pour arrêter)"
            Get-Content -LiteralPath $file -Tail $p.lines -Wait | ForEach-Object { Write-GampStdout $_ }
            return $null
        }
        [ordered]@{ name = $p.name; file = $file; exists = (Test-Path -LiteralPath $file); lines = @(Get-GampLogTail $file $p.lines) }
    } `
    -Format {
        param($d)
        if (-not $d) { return }
        if (-not $d.exists) { return "Journal vide ou absent : $($d.file)" }
        $d.lines
    }

# ---------------------------------------------------------------------------------------------------------------
# PATH de l'utilisateur
# ---------------------------------------------------------------------------------------------------------------

# Dossiers que gamp ajoute au PATH de l'utilisateur : gamp lui-même, php de la branche par défaut, client MariaDB actif.
function Get-GampPathEntry {
    $root = (Get-GampPath).Root
    @($root, (Join-Path $root 'bin\php\current'), (Join-Path $root 'bin\mariadb\current\bin'))
}

function Split-GampPathValue {
    param([AllowEmptyString()][string] $Value)
    @($Value -split ';' | Where-Object { $_.Trim() })
}

function Test-GampSamePath {
    param([string] $A, [string] $B)
    [string]::Equals($A.Trim().TrimEnd('\'), $B.Trim().TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)
}

# Ajoute les dossiers absents à la fin d'une valeur de PATH, sans rien réordonner ni réécrire.
function Add-GampPathValue {
    param([AllowEmptyString()][string] $Value, [Parameter(Mandatory)][string[]] $Entries)
    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($x in Split-GampPathValue $Value) { $parts.Add($x) }
    foreach ($e in $Entries) { if (-not @($parts | Where-Object { Test-GampSamePath $_ $e }).Count) { $parts.Add($e) } }
    $parts -join ';'
}

function Remove-GampPathValue {
    param([AllowEmptyString()][string] $Value, [Parameter(Mandatory)][string[]] $Entries)
    @(Split-GampPathValue $Value | Where-Object { $p = $_; -not @($Entries | Where-Object { Test-GampSamePath $p $_ }).Count }) -join ';'
}

# PATH de l'utilisateur tel qu'enregistré (variables %...% non développées).
function Get-GampUserPath {
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
    try { [string] $key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) } finally { $key.Close() }
}

# Écrit le PATH de l'utilisateur (type REG_EXPAND_SZ gardé) et prévient Windows : nouvelles consoles seulement.
function Set-GampUserPath {
    param([AllowEmptyString()][string] $Value)
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    try { $key.SetValue('Path', $Value, [Microsoft.Win32.RegistryValueKind]::ExpandString) } finally { $key.Close() }
    if (-not ('GampNative.Env' -as [type])) {
        Add-Type -Namespace GampNative -Name Env -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
'@
    }
    $r = [UIntPtr]::Zero
    [void] [GampNative.Env]::SendMessageTimeout([IntPtr] 0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref] $r)
}

# Premier programme trouvé dans le PATH effectif (système puis utilisateur, tel que le verra une nouvelle console).
function Find-GampInPath {
    param([Parameter(Mandatory)][string] $Exe)
    $machine = [string] (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -Name Path -ErrorAction SilentlyContinue).Path
    foreach ($dir in (Split-GampPathValue ($machine + ';' + [Environment]::ExpandEnvironmentVariables((Get-GampUserPath))))) {
        $f = Join-Path ([Environment]::ExpandEnvironmentVariables($dir.Trim())) $Exe
        if (Test-Path -LiteralPath $f -PathType Leaf) { return $f }
    }
    $null
}

function Get-GampPathStatus {
    $user = Get-GampUserPath
    $root = (Get-GampPath).Root
    $entries = @(Get-GampPathEntry | ForEach-Object { $e = $_; [ordered]@{ path = $e; inPath = [bool] @(Split-GampPathValue $user | Where-Object { Test-GampSamePath $_ $e }).Count } })
    $tools = [ordered]@{}
    foreach ($exe in 'gamp.cmd', 'php.exe', 'mariadb.exe') {
        $found = Find-GampInPath $exe
        $tools[$exe] = [ordered]@{ found = $found; gamp = [bool] ($found -and $found.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) }
    }
    [ordered]@{ entries = $entries; tools = $tools }
}

Register-GampCommand -Name 'path status' -ReadOnly `
    -Summary 'Dossiers de gamp dans le PATH de l''utilisateur, et quel php / mariadb une console trouve' `
    -Handler { param($p, $ctx) Get-GampPathStatus } `
    -Format {
        param($d)
        foreach ($e in $d.entries) { "$(if ($e.inPath) { 'oui' } else { 'non' })  $($e.path)" }
        foreach ($k in $d.tools.Keys) {
            $t = $d.tools[$k]
            if (-not $t.found) { "$k : introuvable dans le PATH" }
            elseif ($t.gamp) { "$k : $($t.found)" }
            else { "$k : $($t.found) (pas celui de gamp : placé avant dans le PATH)" }
        }
    }

Register-GampCommand -Name 'path install' `
    -Summary 'Ajoute gamp, php et mariadb au PATH de l''utilisateur' `
    -Description 'Ajoute à la fin du PATH de l''utilisateur (pas celui du système) : la racine de gamp (commande gamp), bin/php/current (branche par défaut) et bin/mariadb/current/bin (branche active). Rien d''autre n''est modifié. Effet dans les nouvelles consoles.' `
    -Handler {
        param($p, $ctx)
        $before = Get-GampUserPath
        $after = Add-GampPathValue $before (Get-GampPathEntry)
        if ($after -ne $before) { Set-GampUserPath $after }
        $status = Get-GampPathStatus
        foreach ($k in $status.tools.Keys) {
            $t = $status.tools[$k]
            if ($t.found -and -not $t.gamp) { Add-GampWarning "$k : $($t.found) passe avant celui de gamp (PATH du système, ou placé plus tôt) : le retirer du PATH pour utiliser celui de gamp." }
        }
        [ordered]@{ changed = $after -ne $before; status = $status }
    } `
    -Format { param($d) if ($d.changed) { 'PATH de l''utilisateur complété : ouvrir une nouvelle console.' } else { 'PATH déjà complet.' } }

Register-GampCommand -Name 'path remove' `
    -Summary 'Retire du PATH de l''utilisateur les dossiers ajoutés par gamp' `
    -Handler {
        param($p, $ctx)
        $before = Get-GampUserPath
        $after = Remove-GampPathValue $before (Get-GampPathEntry)
        if ($after -ne $before) { Set-GampUserPath $after }
        [ordered]@{ changed = $after -ne $before }
    } `
    -Format { param($d) if ($d.changed) { 'Dossiers de gamp retirés du PATH de l''utilisateur.' } else { 'Aucun dossier de gamp dans le PATH de l''utilisateur.' } }
