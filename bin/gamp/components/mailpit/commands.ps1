# Commandes Mailpit.

Register-GampCommand -Name 'mailpit status' -ReadOnly `
    -Summary 'État de Mailpit : version, lancé ou non, ports' `
    -Handler {
        param($p, $ctx)
        $settings = Get-GampMailpitSetting
        $i = Get-GampMailpitInstalled
        [ordered]@{
            installed = [bool] $i
            version   = if ($i) { $i.Marker['version'] } else { $null }
            running   = [bool] ($i -and @(Get-GampMailpitProcess $i.Paths).Count)
            smtpPort  = $settings.SmtpPort
            httpPort  = $settings.HttpPort
            url       = "http://localhost:$($settings.HttpPort)/"
            database  = (Get-GampMailpitPath).Database
        }
    } `
    -Format {
        param($d)
        if (-not $d.installed) { return 'Mailpit n''est pas installé : gamp mailpit install' }
        if ($d.running) { "Mailpit $($d.version) lancé : $($d.url) (SMTP 127.0.0.1:$($d.smtpPort))" }
        else { "Mailpit $($d.version) arrêté : gamp mailpit run" }
    }

Register-GampCommand -Name 'mailpit install' `
    -Summary 'Installe ou met à jour Mailpit' `
    -Description 'Télécharge la dernière version dans bin/mailpit. Les mails gardés (tmp/mailpit.db) ne sont pas touchés.' `
    -Parameters @(
        @{ Name = 'version'; Positional = $true; Description = 'latest (défaut), une branche (1.33) ou une version' }
        @{ Name = 'force'; Type = 'switch'; Description = 'Réinstalle même si la version est déjà en place' }
    ) `
    -Handler {
        param($p, $ctx)
        Install-GampMailpit -Version $(if ($p.Contains('version')) { $p.version }) -Force:([bool] $p['force']) -Interactive:(Test-GampInteractive $ctx.Globals)
    } `
    -Format {
        param($d)
        switch ($d.action) {
            'unchanged' { "Mailpit $($d.version) est déjà à jour." }
            'upgraded' { "Mailpit mis à jour : $($d.previous) -> $($d.version)." }
            default { "Mailpit $($d.version) installé. Lancer : gamp mailpit run" }
        }
    }

Register-GampCommand -Name 'mailpit run' -Foreground `
    -Summary 'Lance Mailpit dans cette console (Ctrl+C pour arrêter)' `
    -Description 'SMTP et page web sur 127.0.0.1 seulement ; tout identifiant SMTP est accepté. PHP (mail()) envoie déjà vers Mailpit : SMTP et smtp_port de php.ini suivent [mailpit] smtp_port (gamp php config après un changement de port).' `
    -Handler {
        param($p, $ctx)
        $i = Get-GampMailpitRequired
        $settings = Get-GampMailpitSetting
        if (@(Get-GampMailpitProcess $i.Paths).Count) { throw (New-GampError error 'Mailpit tourne déjà (autre console) : gamp mailpit status') }
        Assert-GampMailpitPortFree $settings
        if (-not (Test-Path -LiteralPath $i.Paths.Tmp)) { New-Item -ItemType Directory -Path $i.Paths.Tmp -Force | Out-Null }
        if (-not $ctx.Globals.Json) { Write-GampStderr "Mailpit : http://localhost:$($settings.HttpPort)/ ; SMTP 127.0.0.1:$($settings.SmtpPort) (Ctrl+C pour arrêter)" }
        $a = Get-GampMailpitArgument $i.Paths $settings
        & $i.Paths.Exe @a
        $code = $LASTEXITCODE
        if ($code -ne 0) { throw (New-GampError error "Mailpit s'est arrêté avec le code $code." ([ordered]@{ exitCode = $code })) }
        [ordered]@{ exitCode = $code }
    } `
    -Format { param($d) 'Mailpit arrêté.' }
