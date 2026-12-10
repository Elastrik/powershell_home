$apps_config = Join-Path $global:powershell_core "apps/config"

# variables
$var = Join-Path $apps_config "variables.ps1"
if (Test-Path $var) {
    . $var
}

# dependance core -> core (menu)
if (-not ('Menu' -as [type])) {
    Write-Warning "core apps : core menu requis (a placer apres menu dans core.txt)"
    return
}

# classes
. (Join-Path $global:core_apps 'apps.ps1')
. (Join-Path $global:core_apps 'appsmenu.ps1')

# apps chargees dans la session (le loader lit app.txt juste apres les cores)
$global:apps_loaded = @([AppsProfile]::ReadNames([AppsProfile]::ListPath('app')))

# fonctions
$fun = Join-Path $apps_config "functions.ps1"
if (Test-Path $fun) {
    . $fun
}
# alias
$alias = Join-Path $apps_config "alias.ps1"
if (Test-Path $alias) {
    . $alias
}
