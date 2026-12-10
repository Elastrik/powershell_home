$global:market_path          = Join-Path $global:powershell_app "market"
$global:market_modules       = Join-Path $global:market_path "modules"
$global:market_seed_assets   = Join-Path $global:market_path "seed/assets.json"
$global:market_settings_path = Join-Path $global:persistent_data "market/settings.json"

$global:market_app_name     = 'market'       # champ App des ordres
$global:market_asset_prefix = 'crypto:'      # prefixe des codes d'actifs stockes dans bank
$global:market_key_trading  = 'market'       # liaison du compte de trading
$global:market_key_tax      = 'market.tax'   # liaison du compte d'impot
$global:market_page_size    = 20             # lignes par page de l'historique

# defauts des reglages (montants en devise decimale), surcharges par settings.json
$global:market_default_settings = @{
    spreadPct = 0.5
    minOrder  = 10
    fees      = @{
        tiers    = @(
            @{ max = 10; fixed = 0.99 }
            @{ max = 25; fixed = 1.49 }
            @{ max = 50; fixed = 1.99 }
            @{ max = 200; fixed = 2.99 }
        )
        abovePct = 1.49
    }
    tax       = @{ ratePct = 31.4; date = '04-01'; exemptionThreshold = 305 }
}
