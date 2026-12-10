# Sources réelles (Internet requis) : détecte qu'un site a changé de format.
# Exclus des tests par défaut : Invoke-Pester -TagFilter Online

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile -WithComponents) { . $f.FullName }
    $script:root = New-GampTestRoot
    $script:GampHome = Join-Path $root 'bin\gamp'
}

AfterAll {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Sources en ligne' -Tag 'Online' {
    It '<source> : liste et résout la version par défaut' -ForEach @(
        @{ source = 'php' }, @{ source = 'apache' }, @{ source = 'mod_fcgid' }, @{ source = 'mariadb' },
        @{ source = 'postgresql' }, @{ source = 'mailpit' }, @{ source = 'vcredist' }
    ) {
        @(& (Get-GampSource $source).List).Count | Should -BeGreaterThan 0
        $r = Resolve-GampRelease $source
        $r.version | Should -Not -BeNullOrEmpty
        $r.url | Should -Match '^https://'
        if ($source -notin 'mod_fcgid', 'vcredist') { $r.sha256 | Should -Match '^[0-9a-f]{64}$' }
    }

    It 'php : une branche ancienne vient des archives' {
        (Resolve-GampRelease 'php' '5.6').url | Should -Match '/archives/php-5\.6\.\d+-nts-Win32-VC11-x64\.zip$'
    }

    It 'télécharge et vérifie un petit fichier (mailpit)' {
        $r = Save-GampDownload (Resolve-GampRelease 'mailpit')
        $r.verification | Should -Be 'sha256'
        Test-Path -LiteralPath $r.path | Should -BeTrue
    }
}
