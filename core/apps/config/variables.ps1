$global:core_apps = Join-Path $global:powershell_core "apps"

# apps chargees au demarrage de la session (rempli par core.ps1)
$global:apps_loaded = @()
