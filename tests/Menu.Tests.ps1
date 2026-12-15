# Menu interactif : groupes, formulaires et ligne de commande produite, rendu (taille de console simulée),
# processus enfant ; aide d'un groupe et raccourcis d'aide en ligne de commande.

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile -WithCommands) { . $f.FullName }
    $script:root = New-GampTestRoot
    $script:GampHome = Join-Path $root 'bin\gamp'

    function New-TestForm {
        param([string] $Name, [hashtable] $Values = @{})
        $form = New-GampMenuForm (Get-GampCommand $Name)
        foreach ($k in $Values.Keys) { ($form.Fields | Where-Object { $_.P.Name -eq $k }).Value = $Values[$k] }
        $form
    }
}

AfterAll {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Groupes du menu' {
    It 'chaque commande apparaît une seule fois, sauf les commandes cachées (help, menu, mcp, migrate system)' {
        $groups = @(Get-GampMenuGroup)
        $names = @($groups | ForEach-Object { $_.Items } | ForEach-Object { $_.Command.Name })
        $names.Count | Should -Be (@(Get-GampCommand).Count - $script:GampMenuHidden.Count)
        @($names | Select-Object -Unique).Count | Should -Be $names.Count
        $names | Should -Not -Contain 'help'
        $names | Should -Not -Contain 'menu'
    }

    It 'Général d''abord, dans l''ordre d''usage ; un groupe par composant' {
        $groups = @(Get-GampMenuGroup)
        $groups[0].Label | Should -Be 'Général'
        $groups[0].Items[0].Command.Name | Should -Be 'status'
        $php = $groups | Where-Object Key -eq 'php'
        $php.Items.Label | Should -Contain 'use'
        $php.Items.Label | Should -Contain 'extension install'
        ($groups | Where-Object Key -eq 'db').Items.Label | Should -Contain 'backup'
        ($groups | Where-Object Key -eq 'general').Items.Label | Should -Contain 'install system'
    }
}

Describe 'Ligne de commande produite par un formulaire' {
    It 'positionnels dans l''ordre, options et cases cochées' {
        Get-GampMenuArgument (New-TestForm 'php use' @{ branch = '8.2' }) | Should -Be @('php', 'use', '8.2')
        Get-GampMenuArgument (New-TestForm 'log' @{ name = 'php'; lines = '20' }) | Should -Be @('log', 'php', '--lines', '20')
        Get-GampMenuArgument (New-TestForm 'db drop' @{ name = 'blog'; 'dry-run' = $true }) | Should -Be @('db', 'drop', 'blog', '--dry-run')
    }

    It 'un positionnel vide fait passer les suivants par leur nom' {
        Get-GampMenuArgument (New-TestForm 'config get' @{ key = 'port' }) | Should -Be @('config', 'get', '--key', 'port')
    }

    It '"" donne une valeur vide ; un variadique se découpe' {
        Get-GampMenuArgument (New-TestForm 'site set' @{ site = 'blog'; key = 'php'; value = '""' }) | Should -Be @('site', 'set', 'blog', 'php', '')
        Get-GampMenuArgument (New-TestForm 'backup' @{ databases = 'blog, shop' }) | Should -Be @('backup', 'blog', 'shop')
    }

    It 'affiche la commande avec des guillemets si besoin' {
        Format-GampMenuCommandLine @('db', 'query', 'SELECT 1', '--db', 'blog') | Should -BeExactly "gamp db query 'SELECT 1' --db blog"
        Format-GampMenuCommandLine @('site', 'set', 'blog', 'php', '') | Should -BeExactly 'gamp site set blog php ""'
    }

    It 'premier plan : commande -Foreground ou case qui l''impose' {
        Test-GampMenuForeground (New-TestForm 'apache run') | Should -BeTrue
        Test-GampMenuForeground (New-TestForm 'log' @{ name = 'php' }) | Should -BeFalse
        Test-GampMenuForeground (New-TestForm 'log' @{ name = 'php'; follow = $true }) | Should -BeTrue
    }

    It 'propositions : valeurs fixes, sinon valeurs du moment' {
        $f = (New-TestForm 'log').Fields | Where-Object { $_.P.Name -eq 'name' }
        $f.Strict | Should -BeTrue
        $f.Choices | Should -Be @('apache', 'access', 'php', 'mariadb')
        $b = (New-TestForm 'php use').Fields[0]
        $b.Strict | Should -BeFalse
        $b.Choices | Should -Contain 'latest'
        Move-GampMenuChoice $f 1; $f.Value | Should -Be 'apache'
        Move-GampMenuChoice $f -2; $f.Value | Should -Be 'mariadb'
    }
}

Describe 'Rendu' {
    BeforeAll {
        $script:frames = [Collections.Generic.List[string]]::new()
        function Get-GampMenuSize { [pscustomobject]@{ Width = 120; Height = 30 } }
        function Write-GampMenuFrame { param([string] $Frame) $script:frames.Add($Frame) }
        function Get-VisibleLine { param([string] $Frame) @(($Frame -replace "\x1b\[[0-9;?<]*[A-Za-z]", '') -split "`r`n") }
    }

    It 'découpe le texte à la largeur' {
        $lines = @(Split-GampMenuText ('mot ' * 40) 30)
        $lines | ForEach-Object { $_.Length | Should -BeLessOrEqual 30 }
        ($lines -join ' ') | Should -Be ('mot ' * 40).Trim()
    }

    It 'affiche chaque groupe et chaque formulaire dans la largeur, sans déborder en hauteur' {
        $state = [pscustomobject]@{
            Groups = @(Get-GampMenuGroup); G = 0; C = 0; Focus = 2; Form = $null; Job = $null; StatusJob = $null; Status = $null
            Scroll = 0; Hit = @{}; Message = ''; Size = ''; W1 = 18; W2 = 26; NoMouse = $true; Handle = [IntPtr]::Zero
        }
        for ($g = 0; $g -lt $state.Groups.Count; $g++) {
            for ($c = 0; $c -lt $state.Groups[$g].Items.Count; $c++) {
                $state.G = $g; $state.C = $c
                Open-GampMenuForm $state
                $state.Form.Row = 0
                $frames.Clear()
                Show-GampMenu $state
                $lines = Get-VisibleLine $frames[0]
                $lines.Count | Should -Be 30
                foreach ($l in $lines) { $l.Length | Should -BeLessOrEqual 120 -Because "$($state.Form.Command.Name) : $l" }
            }
        }
    }

    It 'touches du formulaire (souris active) sur deux lignes si la largeur l''exige, hauteur inchangée' {
        $state = [pscustomobject]@{
            Groups = @(Get-GampMenuGroup); G = 0; C = 0; Focus = 3; Form = $null; Job = $null; StatusJob = $null; Status = $null
            Scroll = 0; Hit = @{}; Message = ''; Size = ''; W1 = 18; W2 = 26; NoMouse = $false; Handle = [IntPtr]::Zero
        }
        Open-GampMenuForm $state
        $state.Focus = 3
        foreach ($width in 150, 100) {
            function Get-GampMenuSize { [pscustomobject]@{ Width = $width; Height = 30 } }
            $frames.Clear()
            Show-GampMenu $state
            $lines = Get-VisibleLine $frames[0]
            $lines.Count | Should -Be 30
            foreach ($l in $lines) { $l.Length | Should -BeLessOrEqual $width }
            ($lines -join "`n") | Should -Match 'Maj\+glisser : sélectionner'
            @($lines | Where-Object { $_ -match '↑↓ champ|Maj\+glisser' }).Count | Should -Be $(if ($width -eq 150) { 1 } else { 2 })
        }
    }

    It 'un clic sur un champ ou le bouton agit sur la ligne affichée' {
        $state = [pscustomobject]@{
            Groups = @(Get-GampMenuGroup); G = 0; C = 0; Focus = 1; Form = $null; Job = $null; StatusJob = $null; Status = $null
            Scroll = 0; Hit = @{}; Message = ''; Size = ''; W1 = 18; W2 = 26; NoMouse = $true; Handle = [IntPtr]::Zero
        }
        $state.G = [Array]::IndexOf(@($state.Groups.Key), 'db')
        $drop = [Array]::IndexOf(@($state.Groups[$state.G].Items.Label), 'drop')
        Invoke-GampMenuClick $state ([pscustomobject]@{ Button = 0; X = 25; Y = 4 + $drop })
        $state.Form.Command.Name | Should -Be 'db drop'
        Show-GampMenu $state
        $switchRow = ($state.Hit.GetEnumerator() | Where-Object Value -eq 'field:1').Key
        Invoke-GampMenuClick $state ([pscustomobject]@{ Button = 0; X = 60; Y = 4 + $switchRow })
        $state.Form.Fields[1].Value | Should -BeTrue
        Show-GampMenu $state
        $runRow = ($state.Hit.GetEnumerator() | Where-Object Value -eq 'run').Key
        Invoke-GampMenuClick $state ([pscustomobject]@{ Button = 0; X = 60; Y = 4 + $runRow })
        $state.Form.Message | Should -Match 'name'
        $state.Job | Should -BeNullOrEmpty
    }
}

Describe 'Processus enfant' {
    It 'lance gamp, lit sa sortie et son code de sortie' {
        $job = Start-GampMenuJob @('version')
        $deadline = [DateTime]::UtcNow.AddSeconds(60)
        while (-not $job.Ended -and [DateTime]::UtcNow -lt $deadline) { [void] (Update-GampMenuJob $job); Start-Sleep -Milliseconds 50 }
        $job.Ended | Should -Not -BeNullOrEmpty
        $job.ExitCode | Should -Be 0
        ($job.Lines.Text -join "`n") | Should -Match ([regex]::Escape($root))
    }

    It 'sépare les erreurs (sortie d''erreur) du résultat' {
        $job = Start-GampMenuJob @('php', 'use', '9.9')
        $deadline = [DateTime]::UtcNow.AddSeconds(60)
        while (-not $job.Ended -and [DateTime]::UtcNow -lt $deadline) { [void] (Update-GampMenuJob $job); Start-Sleep -Milliseconds 50 }
        $job.ExitCode | Should -Not -Be 0
        ($job.Lines | Where-Object Err).Text | Should -Match '^ERREUR'
    }
}

Describe 'Aide en ligne de commande' {
    It 'gamp <groupe> liste les commandes du groupe' {
        $r = Invoke-GampProcess $root @('php')
        $r.ExitCode | Should -Be 0
        $r.Json.data.group | Should -Be 'php'
        $r.Json.data.commands.name | Should -Contain 'php use'
        (Invoke-GampProcess $root @('mariadb', 'service') -Raw).Stdout | Should -Match 'mariadb service install'
    }

    It '-h, --help et /? donnent l''aide d''une commande' {
        foreach ($h in '-h', '--help', '/?') {
            $r = Invoke-GampProcess $root @('php', 'use', $h) -Raw
            $r.ExitCode | Should -Be 0
            $r.Stdout | Should -Match 'Usage : gamp php use <branch>'
        }
    }

    It 'une commande inconnue reste une erreur' {
        (Invoke-GampProcess $root @('php', 'foo')).ExitCode | Should -Be 2
    }

    It 'menu refusé sans console' {
        $r = Invoke-GampProcess $root @('menu')
        $r.ExitCode | Should -Be 2
        $r.Json.error.code | Should -Be 'usage'
    }
}
