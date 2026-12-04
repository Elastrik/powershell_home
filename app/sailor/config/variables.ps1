$global:sailor_path     = Join-Path $global:powershell_app "Sailor"
$global:sailor_modules  = Join-Path $global:sailor_path "modules"

# core
$global:sailor_wallet_path     = Join-Path $global:sailor_modules "core/wallet"
$global:sailor_merchant_path   = Join-Path $global:sailor_modules "core/merchant"
$global:sailor_bag_path        = Join-Path $global:sailor_modules "core/bag"
$global:sailor_dock_path       = Join-Path $global:sailor_modules "core/dockMap"
$global:sailor_db_module_path  = Join-Path $global:sailor_modules "core/sailordb"
$global:sailor_settings_path   = Join-Path $global:sailor_modules "core/settings"
$global:sailor_fleet_path      = Join-Path $global:sailor_modules "core/fleet"
$global:sailor_reef_path       = Join-Path $global:sailor_modules "core/reef"


#app
$global:sailor_bigfish_path = Join-Path $global:sailor_modules "app/bigfish"
$global:sailor_cargo_path   = Join-Path $global:sailor_modules "app/cargo"
$global:sailor_shortcut_path = Join-Path $global:sailor_modules "app/shortcut"
$global:sailor_shipyard_path = Join-Path $global:sailor_modules "app/shipyard"

# fleet : economie
$global:sailor_fleet_base_price        = 1000  # prix du premier bateau
$global:sailor_fleet_price_coef        = 2     # coefficient par bateau possede
$global:sailor_fleet_fisher_capacity   = 5     # fichiers par voyage (fisher)
$global:sailor_fleet_fisher_speed      = 2     # segments par tick (fisher)
$global:sailor_fleet_cargo_capacity    = 5     # fichiers par voyage (cargo)
$global:sailor_fleet_cargo_speed       = 2     # segments par tick (cargo)
$global:sailor_fleet_upgrade_cost      = 500   # cout d'amelioration x niveau
$global:sailor_fleet_max_level         = 10    # niveau maximal

# shortcut : constantes de jeu
$global:sailor_shortcut_gain_min        = 1     # gain minimal par ouverture
$global:sailor_shortcut_gain_max        = 5     # gain maximal par ouverture
$global:sailor_shortcut_daily_cap       = 50    # plafond journalier de base
$global:sailor_shortcut_treasure_chance = 5     # chance de tresor de base (%)
$global:sailor_shortcut_max_shortcuts   = 10    # nombre max de shortcuts de base
$global:sailor_shortcut_milestones      = @{ 10 = 25; 50 = 25; 100 = 25 }  # ouvertures cumulees -> bonus

# reef (Briseroc) : constantes de jeu
$global:sailor_reef_reward = 50   # prime par recif brise

# settings : valeurs par defaut des parametres
$global:sailor_setting_fleet_tick_minutes    = 5   # intervalle du tick de la flotte (min)
$global:sailor_setting_fleet_max_gb_per_trip = 5   # volume max par voyage (Go)

# etat de l'ecran courant du menu bigfish (fishing | sailing | type | quit)
$global:sailor_bigfish_screen = $null



