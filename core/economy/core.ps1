$economy_config = Join-Path $global:powershell_core "economy/config"

# dependances Core -> Core (database, menu) : warning explicite, sans exception
if (-not ('DataBaseManager' -as [type]) -or -not ('SqliteStore' -as [type])) {
    Write-Warning "core economy : core database requis (a placer apres database dans core.txt)"
    return
}
if (-not ('Menu' -as [type])) {
    Write-Warning "core economy : core menu requis (a placer apres menu dans core.txt)"
    return
}

# variables
$var = Join-Path $economy_config "variables.ps1"
if (Test-Path $var) {
    . $var
}

# classes (ordre contraint : economydb, bank, wallet apres bank, bag apres wallet, lines apres bag, merchant apres lines)
foreach ($economy_class in 'economydb.ps1', 'bank.ps1', 'wallet.ps1', 'bag.ps1', 'lines.ps1', 'merchant.ps1') {
    $economy_file = Join-Path $global:core_economy $economy_class
    if (Test-Path $economy_file) {
        . $economy_file
    }
}

# fonctions
$fun = Join-Path $economy_config "functions.ps1"
if (Test-Path $fun) {
    . $fun
}
# alias
$alias = Join-Path $economy_config "alias.ps1"
if (Test-Path $alias) {
    . $alias
}
