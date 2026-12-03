$global:sailor_path     = Join-Path $global:powershell_app "Sailor"
$global:sailor_modules  = Join-Path $global:sailor_path "modules"

# core
$global:sailor_wallet_path     = Join-Path $global:sailor_modules "core/wallet"
$global:sailor_merchant_path   = Join-Path $global:sailor_modules "core/merchant"
$global:sailor_bag_path        = Join-Path $global:sailor_modules "core/bag"
$global:sailor_dock_path       = Join-Path $global:sailor_modules "core/dockMap"
$global:sailor_db_module_path  = Join-Path $global:sailor_modules "core/sailordb"


#app
$global:sailor_bigfish_path = Join-Path $global:sailor_modules "app/bigfish"
$global:sailor_cargo_path   = Join-Path $global:sailor_modules "app/cargo"
$global:sailor_shortcut_path = Join-Path $global:sailor_modules "app/shortcut"

# shortcut : constantes de jeu
$global:sailor_shortcut_gain_min        = 1     # gain minimal par ouverture
$global:sailor_shortcut_gain_max        = 5     # gain maximal par ouverture
$global:sailor_shortcut_daily_cap       = 50    # plafond journalier de base
$global:sailor_shortcut_treasure_chance = 5     # chance de tresor de base (%)
$global:sailor_shortcut_max_shortcuts   = 10    # nombre max de shortcuts de base
$global:sailor_shortcut_milestones      = @{ 10 = 25; 50 = 25; 100 = 25 }  # ouvertures cumulees -> bonus

# etat de l'ecran courant du menu bigfish (fishing | sailing | anchor | type | quit)
$global:sailor_bigfish_screen = $null



