# Runtime Microsoft Visual C++ (x64) : requis par Apache, PHP et MariaDB.

function Get-GampVcRedistInfo {
    $key = 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\X64'
    $v = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
    if (-not $v -or -not $v.Installed) { return [ordered]@{ installed = $false; version = $null } }
    [ordered]@{ installed = $true; version = ([string] $v.Version).TrimStart('v') }
}

Register-GampCommand -Name 'vcredist status' -ReadOnly `
    -Summary 'Version du runtime Visual C++ installée' `
    -Handler { param($p, $ctx) Get-GampVcRedistInfo } `
    -Format { param($d) if ($d.installed) { "Visual C++ Redistributable x64 $($d.version)" } else { 'Visual C++ Redistributable x64 absent : gamp vcredist install' } }

Register-GampCommand -Name 'vcredist install' -RequiresAdmin `
    -Summary 'Installe ou met à jour le runtime Visual C++ (dernière version Microsoft)' `
    -Handler {
        param($p, $ctx)
        $before = Get-GampVcRedistInfo
        $file = Save-GampDownload (Resolve-GampRelease 'vcredist')
        $r = Invoke-GampNative $file.path @('/install', '/quiet', '/norestart')
        # 1638 : une version plus récente est déjà installée ; 3010 : redémarrage nécessaire
        if ($r.ExitCode -notin 0, 1638, 3010) { throw (New-GampError error "Installation du runtime Visual C++ échouée (code $($r.ExitCode)).") }
        if ($r.ExitCode -eq 3010) { Add-GampWarning 'Redémarrer Windows pour terminer l''installation du runtime Visual C++.' }
        $after = Get-GampVcRedistInfo
        [ordered]@{ previous = $before.version; version = $after.version; exitCode = $r.ExitCode }
    } `
    -Format { param($d) if ($d.previous -eq $d.version) { "Runtime Visual C++ déjà à jour ($($d.version))." } else { "Runtime Visual C++ installé : $($d.version)." } }
