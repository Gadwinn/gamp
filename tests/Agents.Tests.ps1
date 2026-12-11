# AGENTS.md : l'index des commandes doit lister tout le registre (bloc généré par tools/Update-AgentsMd.ps1).

Describe 'AGENTS.md' {
    It 'liste toutes les commandes (sinon : pwsh tools/Update-AgentsMd.ps1)' {
        $ok = & ([Environment]::ProcessPath) -NoProfile -File "$PSScriptRoot\..\tools\Update-AgentsMd.ps1" -Check
        "$ok" | Should -Be 'True' -Because 'le bloc généré de AGENTS.md doit être régénéré : pwsh tools/Update-AgentsMd.ps1'
    }
}
