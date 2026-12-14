# Élévation : une commande qui exige l'admin relance gamp en admin (une fenêtre UAC), dans une fenêtre cachée.
# Le processus élevé écrit son enveloppe JSON dans un fichier que le processus parent lit puis restitue :
# la sortie est identique avec ou sans élévation (terminal, scripts, MCP).

function Test-GampAdmin {
    $principal = [Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-GampElevated {
    param([string[]] $Arguments = @())
    $resultFile = Join-Path ([IO.Path]::GetTempPath()) "gamp-elevated-$([guid]::NewGuid().ToString('N')).json"
    $script = Join-Path $script:GampHome 'gamp.ps1'
    $argList = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script) + $Arguments + @('--elevated-result', $resultFile)
    $argString = ($argList | ForEach-Object { ConvertTo-GampQuotedArgument $_ }) -join ' '
    try {
        $process = Start-Process -FilePath ([Environment]::ProcessPath) -ArgumentList $argString -Verb RunAs -WindowStyle Hidden -Wait -PassThru
    } catch {
        # 1223 : l'utilisateur a refusé la fenêtre UAC
        $native = $_.Exception.InnerException ?? $_.Exception
        if ($native -is [ComponentModel.Win32Exception] -and $native.NativeErrorCode -eq 1223) {
            throw (New-GampError elevation_cancelled 'Élévation refusée : la commande demande les droits administrateur.')
        }
        throw (New-GampError admin_required "Impossible de relancer gamp en administrateur : $($_.Exception.Message)")
    }
    try {
        if (-not (Test-Path -LiteralPath $resultFile)) {
            throw (New-GampError internal "Le processus administrateur n'a renvoyé aucun résultat (code $($process.ExitCode)).")
        }
        $envelope = Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json -AsHashtable
        [pscustomobject]@{ Envelope = $envelope; ExitCode = $process.ExitCode }
    } finally {
        Remove-Item -LiteralPath $resultFile -Force -ErrorAction SilentlyContinue
    }
}
