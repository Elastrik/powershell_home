$global:core_economy            = Join-Path $global:powershell_core "economy"
$global:economy_migrations_path = Join-Path $global:core_economy "migrations"
$global:economy_db_path         = Join-Path $global:persistent_data "database/economy.sqlite"
$global:economy_settings        = Join-Path $global:persistent_data "economy/settings.json"
$global:economy_devise          = '¥'    # defaut, surcharge par settings.json
$global:economy_wallet_start    = 1000   # defaut, surcharge par settings.json
$global:economy_minor_units     = 100         # unites mineures (centimes) par unite de devise
$global:economy_asset_scale     = 100000000   # quantites d'actifs stockees en 1e-8
$global:economy_close_hooks     = [ordered]@{}  # nom -> @{ Preview; Execute } (Register-AccountCloseHook)
$global:economy_valuers         = [ordered]@{}  # nom -> scriptblock (Register-AccountValuer)
$global:economy_catalog_sources = @()    # sources de catalogue (Add-EconomyCatalog)
$global:economy_category_colors = @{}    # couleur par rayon (menu des rayons), alimentee par Add-EconomyCatalog
$global:economy_state_colors    = @{ Available = 'White'; TooExpensive = 'Red'; Unavailable = 'DarkGray' }  # ligne d'article selon l'etat de l'achat
$global:economy_rarity_colors   = @{ 1 = 'Green'; 2 = 'Blue'; 3 = 'Magenta'; 4 = 'DarkYellow' }  # nom d'article selon la rarete (0 = aucune)

if (Test-Path -LiteralPath $global:economy_settings -PathType Leaf) {
    try {
        $s = Get-Content $global:economy_settings -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable
        if ($s.devise)              { $global:economy_devise       = [string]$s.devise }
        if ($null -ne $s.walletStart) { $global:economy_wallet_start = [long]$s.walletStart }
    } catch {}
}
