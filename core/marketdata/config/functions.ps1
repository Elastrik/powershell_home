# instance (singleton, remplie par GetInstance)
$global:marketdata_db = $null
$global:marketdata_providers['binance'] = [BinanceProvider]

# API publique (aucun acces reseau ni base a l'enregistrement)
function Register-MarketProvider {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][type]$Type
    )
    $global:marketdata_providers[$Name] = $Type
}

function Register-MarketAssets {
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Path
    )
    $global:marketdata_asset_sources = @($global:marketdata_asset_sources | Where-Object { $_.Source -ne $Source }) + @(@{ Source = $Source; Path = $Path })
    # base deja ouverte dans cette session : on seme tout de suite
    if ($null -ne $global:marketdata_db) { $global:marketdata_db.SeedAssets() }
}

function Update-MarketData {
    param([switch]$Force)
    [MarketData]::Update($Force.IsPresent)
}

function Get-MarketStatus {
    [MarketData]::Status()
}

function Get-MarketQuote {
    param([Parameter(Mandatory)][string]$Symbol)
    [MarketData]::Quote($Symbol)
}

function Get-MarketHistory {
    param(
        [Parameter(Mandatory)][string]$Symbol,
        [int]$Days = 90
    )
    [MarketData]::History($Symbol, $Days)
}

function Get-MarketAssets {
    [MarketData]::Assets()
}
