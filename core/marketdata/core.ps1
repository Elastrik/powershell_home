$marketdata_config = Join-Path $global:powershell_core "marketdata/config"

# dependance Core -> Core (database) : warning explicite, sans exception
if (-not ('DataBaseManager' -as [type]) -or -not ('SqliteStore' -as [type])) {
    Write-Warning "core marketdata : core database requis (a placer apres database dans core.txt)"
    return
}

# variables
$var = Join-Path $marketdata_config "variables.ps1"
if (Test-Path $var) {
    . $var
}

# classes (ordre contraint : db, provider, binance apres provider, marketdata)
foreach ($marketdata_class in 'marketdatadb.ps1', 'provider.ps1', 'binance.ps1', 'marketdata.ps1') {
    $marketdata_file = Join-Path $global:core_marketdata $marketdata_class
    if (Test-Path $marketdata_file) {
        . $marketdata_file
    }
}

# fonctions
$fun = Join-Path $marketdata_config "functions.ps1"
if (Test-Path $fun) {
    . $fun
}
# alias
$alias = Join-Path $marketdata_config "alias.ps1"
if (Test-Path $alias) {
    . $alias
}
