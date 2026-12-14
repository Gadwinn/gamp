# Outils système : programmes externes, archives zip, ports, services Windows.

# Lance un programme et attend sa fin ; renvoie @{ ExitCode; Stdout; Stderr }. Arguments passés un par un (pas de problème de guillemets).
# Encoding : encodage des sorties du programme (UTF-8 pour le client MariaDB), sinon celui de la console.
function Invoke-GampNative {
    param([Parameter(Mandatory)][string] $FilePath, [string[]] $Arguments = @(), [string] $WorkingDirectory, [Text.Encoding] $Encoding)
    $psi = [Diagnostics.ProcessStartInfo]::new($FilePath)
    foreach ($a in $Arguments) { $psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    if ($Encoding) { $psi.StandardOutputEncoding = $Encoding; $psi.StandardErrorEncoding = $Encoding }
    if ($WorkingDirectory) { $psi.WorkingDirectory = $WorkingDirectory }
    try { $p = [Diagnostics.Process]::Start($psi) }
    catch { throw (New-GampError error "Impossible de lancer $FilePath : $($_.Exception.Message)" ([ordered]@{ path = $FilePath })) }
    $out = $p.StandardOutput.ReadToEndAsync()
    $err = $p.StandardError.ReadToEndAsync()
    $p.WaitForExit()
    [pscustomobject]@{ ExitCode = $p.ExitCode; Stdout = $out.Result; Stderr = $err.Result }
}

# Code de sortie Windows d'un programme qui n'a pas pu démarrer faute de DLL (runtime Visual C++ absent ou trop ancien).
function Test-GampMissingDllExit {
    param([int] $ExitCode)
    # 0xC0000135 DLL introuvable, 0xC0000139 point d'entrée introuvable, 0xC000007B image invalide
    $ExitCode -in -1073741515, -1073741511, -1073741701
}

# Extrait un zip dans un dossier (créé, doit ne pas exister). SubFolder : ne garder que ce sous-dossier de l'archive.
function Expand-GampZip {
    param([Parameter(Mandatory)][string] $Path, [Parameter(Mandatory)][string] $Destination, [string] $SubFolder)
    if (Test-Path -LiteralPath $Destination) { throw (New-GampError error "Le dossier existe déjà : $Destination") }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $tmp = "$Destination.extract"
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory($Path, $tmp)
        $source = if ($SubFolder) { Join-Path $tmp $SubFolder } else { $tmp }
        if (-not (Test-Path -LiteralPath $source -PathType Container)) {
            throw (New-GampError error "Archive inattendue : dossier '$SubFolder' absent de $Path")
        }
        Move-Item -LiteralPath $source -Destination $Destination
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    }
}

# Processus qui écoute sur un port TCP local ; $null si le port est libre.
function Get-GampPortOwner {
    param([Parameter(Mandatory)][int] $Port)
    $c = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $c) { return $null }
    $p = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
    [ordered]@{ port = $Port; pid = [int] $c.OwningProcess; name = if ($p) { $p.ProcessName } else { $null }; path = if ($p) { $p.Path } else { $null } }
}

function Get-GampService {
    param([Parameter(Mandatory)][string] $Name)
    Get-Service -Name $Name -ErrorAction SilentlyContinue
}

# Donne aux utilisateurs connectés en session (IU) le droit de démarrer, arrêter et interroger le service : usage quotidien sans UAC.
function Grant-GampServiceControl {
    param([Parameter(Mandatory)][string] $Name)
    $show = Invoke-GampNative 'sc.exe' @('sdshow', $Name)
    $sddl = ($show.Stdout -split "`r?`n" | Where-Object { $_ -match '^D:' } | Select-Object -First 1)
    if (-not $sddl) { throw (New-GampError error "Droits du service $Name illisibles : $($show.Stdout)$($show.Stderr)") }
    $new = Add-GampSddlAce $sddl '(A;;RPWPCRLCLORC;;;IU)'
    if ($new -eq $sddl) { return $false }
    $set = Invoke-GampNative 'sc.exe' @('sdset', $Name, $new)
    if ($set.ExitCode -ne 0) { throw (New-GampError error "Droits du service $Name non modifiés : $($set.Stdout)$($set.Stderr)") }
    $true
}

# Ajoute une ACE à la DACL (D:) d'un SDDL, avant une éventuelle SACL (S:) ; inchangé si elle y est déjà.
function Add-GampSddlAce {
    param([Parameter(Mandatory)][string] $Sddl, [Parameter(Mandatory)][string] $Ace)
    if ($Sddl.Contains($Ace)) { return $Sddl }
    if ($Sddl -match '^(D:.*?)(S:.*)$') { return $Matches[1] + $Ace + $Matches[2] }
    $Sddl + $Ace
}

# Chemin en barres obliques, pour les fichiers de configuration Apache et PHP.
function ConvertTo-GampSlashPath {
    param([Parameter(Mandatory)][string] $Path)
    $Path.Replace('\', '/')
}
