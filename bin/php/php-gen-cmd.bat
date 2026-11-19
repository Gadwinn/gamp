@echo off
setlocal enabledelayedexpansion

:: Supprimer les anciens fichiers php*.cmd
for %%f in (php*.cmd) do del "%%f"

:: Pour chaque dossier php*
for /d %%d in (php*) do (
    set "folder=%%d"

    :: Extraire la version majeure.minor (php7.4.33 → 7.4)
    for /f "tokens=1,2 delims=." %%a in ("!folder:~3!") do (
        set "version=%%a.%%b"
    )

    set "p=~dp0"
    (
        echo @echo off
        echo "%%!p!!folder!\php.exe" %%*
    ) > "php!version!.cmd"
)

endlocal
