# Exécution d'une ligne de commande : analyse, élévation si besoin, appel du gestionnaire, sortie et code de sortie.

function Get-GampInnerError {
    param([Exception] $Exception)
    $e = $Exception
    while ($e) {
        if ($e -is [GampError]) { return $e }
        $e = $e.InnerException
    }
    $null
}

function Invoke-Gamp {
    param([string[]] $Arguments = @())
    $script:GampWarnings.Clear()
    $globals = @{ Json = ($Arguments -contains '--json'); Quiet = $false; NoElevate = $false; Help = $false; ElevatedResult = $null }
    $command = $null
    try {
        $split = Split-GampGlobalOption $Arguments
        $globals = $split.Globals
        $words = @(Get-GampCommandWords $split.Rest)
        $tokens = @($split.Rest)
        if (-not $words.Count) {
            # gamp seul : le menu pour quelqu'un devant une console, l'aide sinon (script, IA)
            $words = @(if (-not $globals.Json -and -not $globals.Help -and -not $split.Rest.Count -and (Test-GampMenuAvailable)) { 'menu' } else { 'help' })
            $tokens = $words
        }

        $resolved = Resolve-GampCommand $words
        if ((-not $resolved -or $resolved.Consumed -lt $words.Count) -and @(Get-GampCommandGroup $words).Count) {
            # gamp php, gamp mariadb service : liste des commandes du groupe
            $resolved = [pscustomobject]@{ Command = (Get-GampCommand 'help'); Consumed = 0 }
            $tokens = @($words)
        }
        if (-not $resolved) {
            throw (New-GampError unknown_command "Commande inconnue : $($words -join ' '). Liste des commandes : gamp help")
        }
        $command = $resolved.Command
        $rest = @($tokens | Select-Object -Skip $resolved.Consumed)
        if ($globals.Help -and $command.Name -ne 'help') {
            $command = Get-GampCommand 'help'
            $rest = @($resolved.Command.Words)
        }
        $params = ConvertTo-GampParameter $command $rest
        # Migrations et options nouvelles : une fois par lancement, pas dans le processus relancé en administrateur
        if (-not $globals.ElevatedResult -and $command.Words[0] -notin 'help', 'mcp', 'migrate') { Invoke-GampStartup }

        if ($command.RequiresAdmin -and -not (Test-GampAdmin)) {
            if ($globals.ElevatedResult) { throw (New-GampError admin_required 'Le processus relancé n''a pas obtenu les droits administrateur.') }
            if ($globals.NoElevate) {
                throw (New-GampError admin_required "La commande '$($command.Name)' demande les droits administrateur (relancer sans --no-elevate pour accepter la fenêtre UAC).")
            }
            $elevated = Invoke-GampElevated $Arguments
            Write-GampEnvelope $elevated.Envelope $command $globals
            return $elevated.ExitCode
        }

        $context = [pscustomobject]@{ Paths = Get-GampPath; Globals = $globals; Arguments = $Arguments }
        $data = & $command.Handler $params $context
        Write-GampEnvelope (New-GampEnvelope $command.Name $true $data $null) $command $globals
        return 0
    } catch {
        $gampError = Get-GampInnerError $_.Exception
        if (-not $gampError) {
            $gampError = New-GampError internal "$($_.Exception.Message)" ([ordered]@{ at = "$($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber)" })
        }
        $errorInfo = [ordered]@{ code = $gampError.Code; message = $gampError.Message; details = $gampError.Details }
        $name = if ($command) { $command.Name } else { $null }
        Write-GampEnvelope (New-GampEnvelope $name $false $null $errorInfo) $command $globals
        return $gampError.ExitCode
    }
}
