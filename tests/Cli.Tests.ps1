BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile) { . $f.FullName }

    Register-GampCommand -Name 'test run' -Summary 'commande de test' -Handler { } -Parameters @(
        @{ Name = 'target'; Positional = $true; Required = $true }
        @{ Name = 'count'; Type = 'int'; Default = 1 }
        @{ Name = 'mode'; Values = @('fast', 'slow') }
        @{ Name = 'force'; Type = 'switch' }
    )
    Register-GampCommand -Name 'test' -Summary 'commande courte' -Handler { }
    Register-GampCommand -Name 'test list' -Summary 'variadique' -Handler { } -Parameters @(
        @{ Name = 'items'; Variadic = $true }
    )
    $script:cmd = Get-GampCommand 'test run'
}

Describe 'Split-GampGlobalOption' {
    It 'extrait les options globales où qu''elles soient' {
        $r = Split-GampGlobalOption @('config', '--json', 'get', '-q', 'php', '--no-elevate')
        $r.Globals.Json | Should -BeTrue
        $r.Globals.Quiet | Should -BeTrue
        $r.Globals.NoElevate | Should -BeTrue
        $r.Rest | Should -Be @('config', 'get', 'php')
    }
    It 's''arrête à --' {
        $r = Split-GampGlobalOption @('a', '--', '--json')
        $r.Globals.Json | Should -BeFalse
        $r.Rest | Should -Be @('a', '--', '--json')
    }
    It 'lit le fichier de résultat du relais d''élévation' {
        (Split-GampGlobalOption @('x', '--elevated-result', 'C:\r.json')).Globals.ElevatedResult | Should -Be 'C:\r.json'
    }
}

Describe 'Resolve-GampCommand' {
    It 'prend la commande la plus longue' {
        $r = Resolve-GampCommand @('test', 'run', 'x')
        $r.Command.Name | Should -Be 'test run'
        $r.Consumed | Should -Be 2
        (Resolve-GampCommand @('test', 'autre')).Command.Name | Should -Be 'test'
    }
    It 'renvoie $null pour une commande inconnue' {
        Resolve-GampCommand @('inconnue') | Should -BeNullOrEmpty
    }
}

Describe 'ConvertTo-GampParameter' {
    It 'lit positionnels, options nommées, --x=y et switch, avec les valeurs par défaut' {
        $p = ConvertTo-GampParameter $cmd @('site1', '--mode=fast', '--force')
        $p.target | Should -Be 'site1'
        $p.mode | Should -Be 'fast'
        $p.force | Should -BeTrue
        $p.count | Should -Be 1
    }
    It 'convertit les entiers' {
        (ConvertTo-GampParameter $cmd @('a', '--count', '3')).count | Should -Be 3
        { ConvertTo-GampParameter $cmd @('a', '--count', 'trois') } | Should -Throw '*nombre entier*'
    }
    It 'contrôle les valeurs possibles' {
        { ConvertTo-GampParameter $cmd @('a', '--mode', 'moyen') } | Should -Throw '*valeur possible*'
    }
    It 'signale argument manquant, option inconnue et argument en trop' {
        { ConvertTo-GampParameter $cmd @() } | Should -Throw '*Argument manquant*'
        { ConvertTo-GampParameter $cmd @('a', '--zzz') } | Should -Throw '*Option inconnue*'
        { ConvertTo-GampParameter $cmd @('a', 'b') } | Should -Throw '*Argument en trop*'
    }
    It 'les erreurs portent un code et un code de sortie' {
        try { ConvertTo-GampParameter $cmd @() } catch { $e = $_.Exception }
        $e.Code | Should -Be 'missing_argument'
        $e.ExitCode | Should -Be 2
    }
    It 'regroupe les arguments restants dans un paramètre variadique' {
        $list = Get-GampCommand 'test list'
        (ConvertTo-GampParameter $list @('a', 'b', 'c')).items | Should -Be @('a', 'b', 'c')
        (ConvertTo-GampParameter $list @()).items | Should -BeNullOrEmpty
    }
}

Describe 'ConvertTo-GampQuotedArgument' {
    It 'cite selon les règles de la ligne de commande Windows' {
        ConvertTo-GampQuotedArgument 'simple' | Should -Be 'simple'
        ConvertTo-GampQuotedArgument 'a b' | Should -Be '"a b"'
        ConvertTo-GampQuotedArgument '' | Should -Be '""'
        ConvertTo-GampQuotedArgument 'sites."x.com"' | Should -Be '"sites.\"x.com\""'
        ConvertTo-GampQuotedArgument 'C:\a b\' | Should -Be '"C:\a b\\"'
    }
}
