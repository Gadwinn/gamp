# Distribution et mise à jour : contenu du zip (git archive), dézippage par-dessus une installation, fichiers remplacés
# par gamp self-update, et ses refus (sans réseau : la release est simulée).

BeforeDiscovery {
    # Zip construit avec git archive : seulement dans un dépôt git
    $script:hasGit = [bool] (Get-Command git -ErrorAction SilentlyContinue) -and (Test-Path "$PSScriptRoot\..\.git")
}

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile -WithCommands) { . $f.FullName }
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    # Fichiers de l'utilisateur, qu'aucune mise à jour ne doit toucher
    function Add-UserFile {
        param([string] $Root)
        $files = [ordered]@{
            'gamp.ini'                          = "[php]`r`ndefault = 8.2`r`n"
            'www\monsite\index.php'             = '<?php echo 1;'
            'bin\apache\conf\user\perso.conf'   = 'Header set X-Test 1'
            'logs\error.log'                    = 'log'
        }
        foreach ($k in $files.Keys) {
            $p = Join-Path $Root $k
            New-Item -ItemType Directory -Path (Split-Path $p) -Force | Out-Null
            [IO.File]::WriteAllText($p, $files[$k])
        }
        $files
    }
}

Describe 'Zip de distribution' {
    BeforeAll {
        $script:zip = Join-Path ([IO.Path]::GetTempPath()) "gamp-zip-$([guid]::NewGuid().ToString('N')).zip"
        if (Test-Path (Join-Path $RepoRoot '.git')) { [void] (& (Join-Path $RepoRoot 'tools\Build-Release.ps1') -Output $zip -Tag 'v1.2.3') }
    }
    AfterAll { Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue }

    It 'contient gamp, sans tests, docs, outils ni sites' -Skip:(-not $hasGit) {
        $z = [IO.Compression.ZipFile]::OpenRead($zip)
        try { $names = @($z.Entries | ForEach-Object FullName) } finally { $z.Dispose() }
        $names | Should -Contain 'gamp.cmd'
        $names | Should -Contain 'bin/gamp/gamp.ps1'
        $names | Should -Contain 'bin/gamp/VERSION'
        $names | Should -Contain 'AGENTS.md'
        @($names | Where-Object { $_ -match '^(tests|docs|tools|www|\.github)/' -or $_ -in '.gitignore', '.gitattributes' }) | Should -BeNullOrEmpty
    }

    It 'version du tag écrite dans bin/gamp/VERSION' -Skip:(-not $hasGit) {
        $z = [IO.Compression.ZipFile]::OpenRead($zip)
        try {
            @($z.Entries | Where-Object FullName -eq 'bin/gamp/VERSION').Count | Should -Be 1
            $r = [IO.StreamReader]::new($z.GetEntry('bin/gamp/VERSION').Open())
            try { $r.ReadToEnd() | Should -Be "1.2.3`n" } finally { $r.Dispose() }
        }
        finally { $z.Dispose() }
    }

    It 'dézippé par-dessus une installation : fichiers de l''utilisateur intacts' -Skip:(-not $hasGit) {
        $root = New-GampTestRoot
        try {
            $user = Add-UserFile $root
            [IO.Compression.ZipFile]::ExtractToDirectory($zip, $root, $true)
            foreach ($k in $user.Keys) { [IO.File]::ReadAllText((Join-Path $root $k)) | Should -BeExactly $user[$k] }
        } finally { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'gamp self-update' {
    BeforeAll {
        $script:root = New-GampTestRoot
        $script:GampHome = Join-Path $root 'bin\gamp'
        $script:user = Add-UserFile $root
    }
    AfterAll { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }

    It 'remplace bin\gamp (fichiers retirés compris) et les fichiers de la racine du zip, rien d''autre' {
        $stage = Join-Path $root 'tmp\stage'
        Copy-Item -Recurse -LiteralPath (Join-Path $RepoRoot 'bin\gamp') -Destination (Join-Path $stage 'bin\gamp')
        Copy-Item -LiteralPath (Join-Path $RepoRoot 'gamp.cmd'), (Join-Path $RepoRoot 'README.md') -Destination $stage
        [IO.File]::WriteAllText((Join-Path $stage 'bin\gamp\VERSION'), "9.9.9`n")
        [IO.File]::WriteAllText((Join-Path $root 'bin\gamp\ancien.ps1'), '# retiré de gamp')
        $files = @(Install-GampUpdateFile $stage $root)
        (Get-Content (Join-Path $root 'bin\gamp\VERSION') -Raw).Trim() | Should -Be '9.9.9'
        Test-Path (Join-Path $root 'bin\gamp\ancien.ps1') | Should -BeFalse
        $files | Should -Be @('README.md')
        foreach ($k in $user.Keys) { [IO.File]::ReadAllText((Join-Path $root $k)) | Should -BeExactly $user[$k] }
    }

    It '--check : compare la version installée à la dernière publiée' {
        Mock Resolve-GampRelease { New-GampRelease -Source 'gamp' -Version '99.0.0' -FileName 'gamp-99.0.0.zip' -Url 'https://example.invalid/gamp.zip' -Page 'https://example.invalid' }
        $r = Invoke-GampCommandHandler 'self-update' @{ check = $true } ([pscustomobject]@{ Paths = Get-GampPath; Globals = @{ Json = $true }; Arguments = @() })
        $r.available | Should -Be '99.0.0'
        $r.newer | Should -BeTrue
        $r.updated | Should -BeFalse
    }

    It 'refusé dans un dépôt git, avant tout téléchargement' {
        Mock Resolve-GampRelease { New-GampRelease -Source 'gamp' -Version '99.0.0' -FileName 'gamp-99.0.0.zip' -Url 'https://example.invalid/gamp.zip' -Page 'https://example.invalid' }
        Mock Save-GampDownload { throw 'ne doit pas être appelé' }
        New-Item -ItemType Directory -Path (Join-Path $root '.git') -Force | Out-Null
        { Invoke-GampCommandHandler 'self-update' @{} ([pscustomobject]@{ Paths = Get-GampPath; Globals = @{ Json = $true }; Arguments = @() }) } | Should -Throw -ExpectedMessage '*git pull*'
        Should -Invoke Save-GampDownload -Times 0
    }
}
