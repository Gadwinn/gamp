# Mailpit : arguments, réglages, PHP vers Mailpit (hors ligne), puis installation réelle, réception d'un mail et
# conservation entre deux lancements (tag Integration : Internet requis).

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile -WithComponents) { . $f.FullName }
    $script:root = New-GampTestRoot -WithSpace
    $script:GampHome = Join-Path $root 'bin\gamp'

    function Set-TestIni { param([string] $Text) [IO.File]::WriteAllText((Join-Path $root 'gamp.ini'), $Text) }
}

AfterAll {
    Get-Process mailpit -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root) } | Stop-Process -Force
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Réglages de Mailpit' {
    AfterEach { Remove-Item -LiteralPath (Join-Path $root 'gamp.ini') -ErrorAction SilentlyContinue }

    It 'écoute sur la boucle locale, mails gardés dans tmp/, identifiants SMTP quelconques' {
        $a = Get-GampMailpitArgument (Get-GampMailpitPath) (Get-GampMailpitSetting)
        $a[0..3] | Should -Be @('--listen', '127.0.0.1:8025', '--smtp', '127.0.0.1:1025')
        $a[$a.IndexOf('--database') + 1] | Should -Be (Join-Path $root 'tmp\mailpit.db')
        $a[$a.IndexOf('--max') + 1] | Should -Be '500'
        $a | Should -Contain '--smtp-auth-accept-any'
    }

    It 'refuse deux fois le même port' {
        Set-TestIni "[mailpit]`r`nsmtp_port = 2525`r`nhttp_port = 2525`r`n"
        { Get-GampMailpitSetting } | Should -Throw
    }

    It 'php.ini : SMTP vers Mailpit, port de [mailpit], [php.ini] prioritaire' {
        Set-TestIni "[mailpit]`r`nsmtp_port = 2525`r`n"
        $d = Get-GampPhpIniDirective '8.6'
        $d['SMTP'] | Should -Be '127.0.0.1'
        $d['smtp_port'] | Should -Be '2525'
        Set-TestIni "[php.ini]`r`nsmtp_port = 25`r`n"
        (Get-GampPhpIniDirective '8.6')['smtp_port'] | Should -Be '25'
    }
}

Describe 'Mailpit installé : réception et conservation des mails' -Tag 'Integration' {
    BeforeAll {
        $script:smtp = 14000 + (Get-Random -Maximum 500)
        while ((Get-GampPortOwner $smtp) -or (Get-GampPortOwner ($smtp + 500))) { $script:smtp++ }
        $script:http = $smtp + 500
        Set-TestIni "[mailpit]`r`nsmtp_port = $smtp`r`nhttp_port = $http`r`n"
        function Start-TestMailpit {
            $p = Start-Process ([Environment]::ProcessPath) -ArgumentList @('-NoProfile', '-File', "`"$root\bin\gamp\gamp.ps1`"", 'mailpit', 'run') -PassThru -WindowStyle Hidden
            for ($i = 0; $i -lt 80; $i++) {
                Start-Sleep -Milliseconds 250
                try { $null = Invoke-RestMethod "http://127.0.0.1:$http/api/v1/messages" -TimeoutSec 2; break } catch { }
            }
            $p
        }
        function Stop-TestMailpit {
            param($Process)
            Get-Process mailpit -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root) } | Stop-Process -Force
            Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue
        }
        # Dialogue SMTP minimal, avec authentification (comme un MAILER_DSN copié de la prod)
        function Send-TestMail {
            $c = [Net.Sockets.TcpClient]::new('127.0.0.1', $smtp)
            try {
                $s = $c.GetStream()
                $r = [IO.StreamReader]::new($s); $w = [IO.StreamWriter]::new($s); $w.NewLine = "`r`n"; $w.AutoFlush = $true
                $read = { do { $l = $r.ReadLine() } while ($l -match '^\d{3}-'); $l }
                [void] (& $read)
                foreach ($cmd in 'EHLO test', "AUTH PLAIN $([Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("`0user`0secret")))", 'MAIL FROM:<a@example.com>', 'RCPT TO:<b@example.com>', 'DATA') {
                    $w.WriteLine($cmd); $line = & $read
                    if ($line -notmatch '^(2|3)\d\d') { throw "SMTP $cmd : $line" }
                }
                $w.WriteLine("Subject: essai gamp`r`n`r`nbonjour`r`n."); [void] (& $read)
                $w.WriteLine('QUIT')
            } finally { $c.Dispose() }
        }
    }

    It 'installe Mailpit' {
        $r = Invoke-GampProcess $root @('mailpit', 'install')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $r.Json.data.action | Should -Be 'installed'
        (Invoke-GampProcess $root @('mailpit', 'install')).Json.data.action | Should -Be 'unchanged'
    }

    It 'reçoit un mail (avec identifiants quelconques) et le garde après un redémarrage' {
        $p = Start-TestMailpit
        try {
            (Invoke-GampProcess $root @('mailpit', 'status')).Json.data.running | Should -BeTrue
            Send-TestMail
            (Invoke-RestMethod "http://127.0.0.1:$http/api/v1/messages").total | Should -Be 1
        } finally { Stop-TestMailpit $p }
        Test-Path -LiteralPath (Join-Path $root 'tmp\mailpit.db') | Should -BeTrue
        $p = Start-TestMailpit
        try {
            $m = Invoke-RestMethod "http://127.0.0.1:$http/api/v1/messages"
            $m.total | Should -Be 1
            $m.messages[0].Subject | Should -Be 'essai gamp'
        } finally { Stop-TestMailpit $p }
    }
}
