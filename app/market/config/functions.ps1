# dependances core : warning explicite, sans exception
if (-not ('Bank' -as [type])) {
    Write-Warning "app market : core economy requis (a placer dans core.txt)"
    return
}
if (-not ('MarketData' -as [type])) {
    Write-Warning "app market : core marketdata requis (a placer dans core.txt)"
    return
}

# modules, dans l'ordre de dependance
foreach ($market_file in @(
        'core/settings/settings.ps1'
        'core/fees/fees.ps1'              # apres settings
        'core/portfolio/portfolio.ps1'    # apres settings
        'core/broker/broker.ps1'          # apres fees, portfolio
        'core/tax/tax.ps1'                # apres settings
        'app/main/main.ps1'               # apres les modules core
    )) {
    . (Join-Path $global:market_modules $market_file)
}

# enregistrements seuls, sans acces base ni reseau
Register-MarketAssets -Source $global:market_app_name -Path $global:market_seed_assets

Register-AccountValuer -Name $global:market_app_name -Value {
    param($asset, $quantity)
    $symbol = [Portfolio]::SymbolOf($asset)
    if ($null -eq $symbol) { return $null }
    $quote = Get-MarketQuote -Symbol $symbol
    if ($null -eq $quote) { return $null }
    [Portfolio]::ValueOf($quantity, $quote.Close)
}
Register-AccountCloseHook -Name $global:market_app_name `
    -Preview { param($code) [Broker]::LiquidationPreview($code) } `
    -Execute { param($code) [Broker]::Liquidate($code) }

function market {
    [MarketApp]::Run()
}
