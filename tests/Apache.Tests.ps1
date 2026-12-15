# Apache : configuration générée (hors ligne), puis installation réelle et démarrage (tag Integration : Internet requis ;
# le service Windows n'est testé qu'en administrateur, comme dans la CI).

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile -WithComponents) { . $f.FullName }
    $script:root = New-GampTestRoot -WithSpace
    $script:GampHome = Join-Path $root 'bin\gamp'
    $script:isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

    function Set-TestIni { param([string] $Text) [IO.File]::WriteAllText((Join-Path $root 'gamp.ini'), $Text) }
}

AfterAll {
    Get-Process httpd -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root) } | Stop-Process -Force
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Configuration Apache générée' {
    BeforeAll {
        $script:paths = Get-GampApachePath '2.4'
        New-Item -ItemType Directory -Path $paths.Modules -Force | Out-Null
        foreach ($m in $script:GampApacheBaseModules + @('rewrite')) { New-Item -ItemType File -Path (Join-Path $paths.Modules "mod_$m.so") -Force | Out-Null }
    }
    AfterAll { Remove-Item -LiteralPath (Join-Path $root 'bin\apache') -Recurse -Force -ErrorAction SilentlyContinue }
    AfterEach { Remove-Item -LiteralPath (Join-Path $root 'gamp.ini') -ErrorAction SilentlyContinue }

    It 'lit les réglages de gamp.ini et les valeurs par défaut' {
        Set-TestIni "[apache]`r`nhttp_port = 8080`r`nallow = local, 192.168.0.0/16`r`n[apache.modules]`r`nenabled = rewrite`r`n"
        $s = Get-GampApacheSetting
        $s.HttpPort | Should -Be 8080
        $s.Allow | Should -Be @('local', '192.168.0.0/16')
        $s.Service | Should -Be 'gamp-apache'
        $s.Modules | Should -Be @('rewrite')
    }

    It 'refuse une valeur invalide' {
        Set-TestIni "[apache]`r`nallow = tout le monde`r`n"
        { Get-GampApacheSetting } | Should -Throw -ExpectedMessage '*allow*'
        Set-TestIni "[apache]`r`nhttp_port = quatre-vingts`r`n"
        { Get-GampApacheSetting } | Should -Throw -ExpectedMessage '*http_port*'
    }

    It 'liste les modules sans doublon et signale ceux qui manquent' {
        Set-TestIni "[apache.modules]`r`nenabled = mod_rewrite.so, headers`r`n"
        $list = Get-GampApacheModuleList $paths (Get-GampApacheSetting)
        $list | Should -Contain 'rewrite'
        @($list | Where-Object { $_ -eq 'headers' }).Count | Should -Be 1
        Set-TestIni "[apache.modules]`r`nenabled = inexistant`r`n"
        { Get-GampApacheModuleList $paths (Get-GampApacheSetting) } | Should -Throw -ExpectedMessage '*inexistant*'
    }

    It 'génère des chemins entre guillemets, les accès et les inclusions' {
        Set-TestIni "[apache]`r`nhttp_port = 8080`r`nallow = local, 10.0.0.0/8`r`n[apache.modules]`r`nenabled = rewrite`r`n"
        $s = Get-GampApacheSetting
        $conf = (New-GampApacheConfig $paths $s (Get-GampApacheModuleList $paths $s) $paths.GampConfDir)['httpd.conf']
        $slash = ConvertTo-GampSlashPath $root
        $conf | Should -Match ([regex]::Escape("ServerRoot `"$slash/bin/apache/apache-2.4`""))
        $conf | Should -Match 'Listen 8080\r\n' -Because 'des adresses du réseau sont autorisées'
        $conf | Should -Match 'LoadModule fcgid_module modules/mod_fcgid.so'
        $conf | Should -Match '    Require local\r\n    Require ip 10\.0\.0\.0/8'
        $conf | Should -Match ([regex]::Escape("ErrorLog `"||\`"$slash/bin/apache/apache-2.4/bin/rotatelogs.exe\`""))
        $conf | Should -Match ([regex]::Escape("IncludeOptional `"$slash/bin/apache/conf/user/*.conf`""))
        $conf | Should -Not -Match '[A-Za-z]:\\' -Because 'les chemins sont écrits avec des barres obliques'
    }

    It 'accès local seulement : écoute sur la boucle locale' {
        Set-TestIni "[apache]`r`nhttp_port = 8080`r`n[apache.modules]`r`nenabled = rewrite`r`n"
        $s = Get-GampApacheSetting
        $conf = (New-GampApacheConfig $paths $s (Get-GampApacheModuleList $paths $s) $paths.GampConfDir)['httpd.conf']
        $conf | Should -Match 'Listen 127\.0\.0\.1:8080\r\nListen \[::1\]:8080'
        $conf | Should -Not -Match 'Listen 8080'
    }

    It 'configuration en place à jour ou non (gamp.ini changé, fichier en trop)' {
        Test-GampApacheConfigCurrent | Should -BeNullOrEmpty -Because 'Apache non installé'
        Write-GampComponentMarker $paths.Dir ([ordered]@{ component = 'apache'; version = '2.4.99'; branch = '2.4' })
        foreach ($m in 'expires', 'deflate') { New-Item -ItemType File -Path (Join-Path $paths.Modules "mod_$m.so") -Force | Out-Null }
        try {
            Set-TestIni "[apache]`r`nhttp_port = 8080`r`n"
            $s = Get-GampApacheSetting
            Write-GampApacheConfigFile (New-GampApacheConfig $paths $s (Get-GampApacheModuleList $paths $s) $paths.GampConfDir) $paths.ConfDir
            Test-GampApacheConfigCurrent | Should -BeTrue
            Set-TestIni "[apache]`r`nhttp_port = 8081`r`n"
            Test-GampApacheConfigCurrent | Should -BeFalse
            Set-TestIni "[apache]`r`nhttp_port = 8080`r`n"
            Set-Content -LiteralPath (Join-Path $paths.GampConfDir 'ancien.conf') -Value '#'
            Test-GampApacheConfigCurrent | Should -BeFalse
        }
        finally {
            Remove-Item -LiteralPath (Join-Path $paths.Dir 'gamp-component.json'), $paths.ConfDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'pare-feu : règle voulue seulement si allow ouvre au réseau (ports d''Apache, adresses d''allow)' {
        Set-TestIni "[apache]`r`nallow = local`r`nservice = gamp-apache-fwtest`r`n"
        $s = Get-GampApacheSetting
        Get-GampApacheFirewallWanted $paths $s | Should -BeNullOrEmpty
        Get-GampApacheFirewallState $paths $s | Should -Be 'none'
        Set-TestIni "[apache]`r`nallow = local, 192.168.0.0/16`r`nhttp_port = 8080`r`nservice = gamp-apache-fwtest`r`n"
        $s = Get-GampApacheSetting
        $w = Get-GampApacheFirewallWanted $paths $s
        $w.program | Should -Be $paths.Httpd
        $w.ports | Should -Be @('8080', '443')
        $w.remote | Should -Be @('192.168.0.0/16')
        Get-GampApacheFirewallState $paths $s | Should -Be 'missing'
        Get-GampApacheFirewallName $s | Should -Be 'gamp-apache-fwtest'
    }

    It 'ajoute les droits de service une seule fois, dans la DACL' {
        $sddl = 'D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)S:(AU;FA;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;WD)'
        $new = Add-GampSddlAce $sddl '(A;;RPWPCRLCLORC;;;IU)'
        $new | Should -Be 'D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;RPWPCRLCLORC;;;IU)S:(AU;FA;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;WD)'
        Add-GampSddlAce $new '(A;;RPWPCRLCLORC;;;IU)' | Should -Be $new
    }
}

Describe 'Apache installé et démarré' -Tag 'Integration' {
    BeforeAll {
        # Port libre au-dessus de 18000 et nom de service propre au test
        $script:port = 18000 + (Get-Random -Maximum 1000)
        while (Get-GampPortOwner $port) { $script:port++ }
        $script:service = "gamp-apache-test-$(Get-Random)"
        Set-TestIni "[apache]`r`nhttp_port = $port`r`nhttps_port = $($port + 1000)`r`nservice = $service`r`n"
        New-Item -ItemType Directory -Path (Join-Path $root 'www') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $root 'www\index.html') -Value 'gamp ok'
    }
    AfterAll {
        if (Get-Service -Name $service -ErrorAction SilentlyContinue) { Stop-Service $service -Force -ErrorAction SilentlyContinue; sc.exe delete $service | Out-Null }
    }

    It 'installe Apache et mod_fcgid, configuration testée' {
        $r = Invoke-GampProcess $root @('apache', 'install')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $r.Json.data.action | Should -Be 'installed'
        (Invoke-GampProcess $root @('apache', 'test')).ExitCode | Should -Be 0
        (Invoke-GampProcess $root @('apache', 'install')).Json.data.action | Should -Be 'unchanged'
    }

    It 'gamp apache run sert www/ jusqu''à son arrêt' {
        $p = Start-Process ([Environment]::ProcessPath) -ArgumentList @('-NoProfile', '-File', "`"$root\bin\gamp\gamp.ps1`"", 'apache', 'run') -PassThru -WindowStyle Hidden
        try {
            $body = $null
            for ($i = 0; $i -lt 40 -and -not $body; $i++) {
                Start-Sleep -Milliseconds 250
                try { $body = (Invoke-WebRequest "http://127.0.0.1:$port/" -TimeoutSec 2).Content } catch { }
            }
            "$body".Trim() | Should -Be 'gamp ok'
            (Invoke-GampProcess $root @('apache', 'status')).Json.data.processes | Should -BeGreaterThan 0
            (Invoke-GampProcess $root @('apache', 'run')).Json.error.message | Should -Match 'tourne déjà'
        } finally {
            Get-Process httpd -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root) } | Stop-Process -Force
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }

    It 'service Windows : création, démarrage, arrêt, suppression' -Skip:(-not $isAdmin) {
        $r = Invoke-GampProcess $root @('apache', 'service', 'install')
        $r.ExitCode | Should -Be 0 -Because $r.Stdout
        $r.Json.data.rightsGranted | Should -BeTrue
        (Invoke-GampProcess $root @('apache', 'start')).Json.data.result | Should -Be 'started'
        (Invoke-WebRequest "http://127.0.0.1:$port/" -TimeoutSec 5).Content.Trim() | Should -Be 'gamp ok'
        (Invoke-GampProcess $root @('apache', 'restart')).ExitCode | Should -Be 0
        (Invoke-GampProcess $root @('apache', 'stop')).Json.data.result | Should -Be 'stopped'
        (Invoke-GampProcess $root @('apache', 'service', 'remove')).Json.data.removed | Should -BeTrue
        Get-Service -Name $service -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}
