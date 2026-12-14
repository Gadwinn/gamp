# Commandes de base : aide, version, vérification des droits administrateur.

function Format-GampUsage {
    param([Parameter(Mandatory)] $Command)
    $parts = @("gamp $($Command.Name)")
    foreach ($p in $Command.Parameters) {
        $dots = if ($p.Variadic) { '...' } else { '' }
        if ($p.Positional) { $parts += $(if ($p.Required) { "<$($p.Name)$dots>" } else { "[$($p.Name)$dots]" }) }
        elseif ($p.Type -eq 'switch') { $parts += "[--$($p.Name)]" }
        else { $parts += $(if ($p.Required) { "--$($p.Name) <$($p.Type)>" } else { "[--$($p.Name) <$($p.Type)>]" }) }
    }
    $parts -join ' '
}

# Index de toutes les commandes en Markdown (bloc généré de AGENTS.md : tools/Update-AgentsMd.ps1).
function Format-GampCommandIndex {
    foreach ($c in (Get-GampCommand | Sort-Object Name)) {
        $flags = @()
        if ($c.ReadOnly) { $flags += 'lecture seule' }
        if ($c.RequiresAdmin) { $flags += 'admin' }
        $suffix = if ($flags.Count) { " *($($flags -join ', '))*" } else { '' }
        "- ``$(Format-GampUsage $c)`` : $($c.Summary)$suffix"
    }
}

Register-GampCommand -Name 'help' -ReadOnly `
    -Summary 'Liste les commandes ou décrit une commande' `
    -Description 'Sans argument : toutes les commandes ; un groupe (gamp php, gamp help php) : ses commandes ; -h, --help ou /? après une commande : son aide. Avec --json : description complète (paramètres, droits) pour les scripts et les agents.' `
    -Parameters @(
        @{ Name = 'command'; Variadic = $true; Description = 'Commande à décrire, ex : config get' }
    ) `
    -Examples @('gamp help', 'gamp help config set', 'gamp php', 'gamp php use -h', 'gamp help --json') `
    -Handler {
        param($p, $ctx)
        $words = @($p.command)
        if ($words.Count) {
            $resolved = Resolve-GampCommand $words
            if (-not $resolved -or $resolved.Consumed -ne $words.Count) {
                $group = @(Get-GampCommandGroup $words)
                if ($group.Count) {
                    $prefix = ($words -join ' ').ToLowerInvariant()
                    return [ordered]@{
                        usage    = "gamp $prefix <commande> [arguments] [options]"
                        group    = $prefix
                        commands = @($group | ForEach-Object { $info = ConvertTo-GampCommandInfo $_; $info.usage = Format-GampUsage $_; $info })
                    }
                }
                throw (New-GampError not_found "Commande inconnue : $($words -join ' '). Liste des commandes : gamp help")
            }
            $info = ConvertTo-GampCommandInfo $resolved.Command
            $info.usage = Format-GampUsage $resolved.Command
            return $info
        }
        [ordered]@{
            usage         = 'gamp <commande> [arguments] [options]'
            globalOptions = @(
                [ordered]@{ name = '--json'; description = 'Sortie JSON : { ok, command, data, warnings, error }' }
                [ordered]@{ name = '--quiet, -q'; description = 'Pas de sortie en cas de succès' }
                [ordered]@{ name = '--no-elevate'; description = 'Échoue (code 3) au lieu de demander les droits administrateur' }
                [ordered]@{ name = '--help, -h, /?'; description = 'Aide de la commande' }
            )
            exitCodes     = [ordered]@{ '0' = 'succès'; '1' = 'erreur'; '2' = 'utilisation incorrecte'; '3' = 'droits administrateur requis ou refusés'; '4' = 'introuvable' }
            commands      = @(Get-GampCommand | Where-Object Name -ne 'help' | Sort-Object Name | ForEach-Object { ConvertTo-GampCommandInfo $_ })
        }
    } `
    -Format {
        param($d)
        if ($d.Contains('name')) {
            "Usage : $($d.usage)"
            ''
            $d.summary
            if ($d.description) { $d.description }
            if ($d.requiresAdmin) { 'Demande les droits administrateur (fenêtre UAC si besoin).' }
            if ($d.parameters.Count) {
                ''
                'Paramètres :'
                foreach ($p in $d.parameters) {
                    $flags = @($(if ($p.required) { 'obligatoire' }), $(if ($p.Contains('default')) { "défaut : $($p.default)" }), $(if ($p.Contains('values')) { "valeurs : $($p.values -join ', ')" })) | Where-Object { $_ }
                    '  {0,-14} {1}{2}' -f $p.name, $p.description, $(if ($flags) { " ($($flags -join ' ; '))" })
                }
            }
            if ($d.examples.Count) { ''; 'Exemples :'; $d.examples | ForEach-Object { "  $_" } }
            return
        }
        if ($d.Contains('group')) {
            "Commandes de gamp $($d.group) :"
            ''
            foreach ($c in $d.commands) {
                $admin = if ($c.requiresAdmin) { ' [admin]' } else { '' }
                if ($c.usage.Length -le 38) { '  {0,-38}  {1}{2}' -f $c.usage, $c.summary, $admin }
                else { "  $($c.usage)"; '  {0,-38}  {1}{2}' -f '', $c.summary, $admin }
            }
            ''
            "Aide d'une commande : gamp $($d.group) <commande> -h"
            return
        }
        "Usage : $($d.usage)"
        ''
        'Commandes :'
        foreach ($c in $d.commands) { '  {0,-16} {1}{2}' -f $c.name, $c.summary, $(if ($c.requiresAdmin) { ' [admin]' }) }
        ''
        'Options globales :'
        foreach ($o in $d.globalOptions) { '  {0,-16} {1}' -f $o.name, $o.description }
        ''
        'Aide d''une commande : gamp help <commande>'
    }

Register-GampCommand -Name 'version' -ReadOnly `
    -Summary 'Affiche la version de gamp et son environnement' `
    -Handler {
        param($p, $ctx)
        $version = if (Test-Path -LiteralPath $ctx.Paths.Version) { (Get-Content -LiteralPath $ctx.Paths.Version -Raw).Trim() } else { 'inconnue' }
        [ordered]@{
            version    = $version
            root       = $ctx.Paths.Root
            powershell = $PSVersionTable.PSVersion.ToString()
            os         = [Environment]::OSVersion.VersionString
        }
    }

Register-GampCommand -Name 'admin check' -ReadOnly -RequiresAdmin `
    -Summary 'Vérifie que gamp obtient les droits administrateur' `
    -Description 'Relance gamp en administrateur si besoin (fenêtre UAC) et renvoie le résultat du processus élevé.' `
    -Handler {
        param($p, $ctx)
        [ordered]@{
            admin = Test-GampAdmin
            user  = [Security.Principal.WindowsIdentity]::GetCurrent().Name
            pid   = $PID
        }
    }
