$scheduler_config = join-path $global:powershell_core "scheduler/config"

# variables
$var = join-path $scheduler_config "variables.ps1"
if (Test-Path $var) {
    . $var
}

# dependances Core -> Core (database, menu) : warning explicite, sans exception
if (-not ('DataBaseManager' -as [type])) {
    Write-Warning "core scheduler : core database requis (a placer apres database dans core.txt)"
    return
}
if (-not ('Menu' -as [type])) {
    Write-Warning "core scheduler : core menu requis (a placer apres menu dans core.txt)"
    return
}

# classes
$scheduler_class = join-path $global:powershell_core "scheduler/scheduler.ps1"
. $scheduler_class
$scheduler_menu_class = join-path $global:powershell_core "scheduler/schedulermenu.ps1"
. $scheduler_menu_class

# fonctions
$fun = join-path $scheduler_config "functions.ps1"
if (Test-Path $fun) {
    . $fun
}
# alias
$alias = join-path $scheduler_config "alias.ps1"
if (Test-Path $alias) {
    . $alias
}
