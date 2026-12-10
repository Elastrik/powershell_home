$global:core_marketdata              = Join-Path $global:powershell_core "marketdata"
$global:marketdata_migrations_path   = Join-Path $global:core_marketdata "migrations"
$global:marketdata_db_path           = Join-Path $global:persistent_data "database/marketdata.sqlite"
$global:marketdata_backfill_days     = 90    # historique recupere pour un actif sans cloture
$global:marketdata_timeout_sec       = 5     # delai maximal d'une requete HTTP
$global:marketdata_asset_sources     = @()   # catalogues d'actifs (Register-MarketAssets)
$global:marketdata_providers         = @{}   # nom -> type derive de MarketProvider
$global:marketdata_last_request_count = 0    # requetes du dernier Update-MarketData
