# Portfolio : lecture du compte de trading, valorisation et formats des quantites
class Portfolio {
    static [string] AssetCode([string]$symbol) {
        return "$($global:market_asset_prefix)$symbol"
    }

    # Symbole d'un code d'actif de l'app, $null si l'actif n'est pas le sien
    static [object] SymbolOf([string]$asset) {
        if (-not $asset.StartsWith($global:market_asset_prefix)) { return $null }
        return $asset.Substring($global:market_asset_prefix.Length)
    }

    # Quantite (1e-8) -> texte decimal
    static [string] FormatQuantity([long]$quantity) {
        $v = [decimal]$quantity / $global:economy_asset_scale
        return $v.ToString('0.########', [cultureinfo]::InvariantCulture).Replace('.', ',')
    }

    # Valeur en centimes d'une quantite au cours donne
    static [long] ValueOf([long]$quantity, [long]$close) {
        return [long][Math]::Floor([decimal]$quantity * [decimal]$close / $global:economy_asset_scale)
    }

    static [object[]] Positions([string]$account) {
        $positions = foreach ($h in [Bank]::GetInstance().GetHoldings($account)) {
            $symbol = [Portfolio]::SymbolOf([string]$h.asset)
            if ($null -eq $symbol) { continue }
            $quantity = [long]$h.quantity
            $cost = [long]$h.cost_basis
            $quote = Get-MarketQuote -Symbol $symbol
            $value = if ($quote) { [Portfolio]::ValueOf($quantity, $quote.Close) } else { $null }
            [pscustomobject]@{
                Symbol   = $symbol
                Quantity = $quantity
                Cost     = $cost
                AvgPrice = [long][Math]::Round([decimal]$cost * $global:economy_asset_scale / $quantity)
                Close    = $(if ($quote) { $quote.Close } else { $null })
                Day      = $(if ($quote) { $quote.Day } else { $null })
                Value    = $value
                Latent   = $(if ($null -ne $value) { $value - $cost } else { $null })
            }
        }
        return @($positions)
    }

    # P&L realise sur le compte pour une annee
    static [long] Realized([string]$account, [int]$year) {
        $sum = [long]0
        foreach ($t in [Bank]::GetInstance().GetTrades(@{ Account = $account; App = $global:market_app_name; Side = 'sell'; Year = $year })) {
            $sum += [long]$t.realized
        }
        return $sum
    }

    # Etat du compte lie au trading
    static [object] Load() {
        $account = Get-EconomyAccount -Key $global:market_key_trading
        $positions = [Portfolio]::Positions($account.code)
        $value = [long]0
        $latent = [long]0
        foreach ($p in $positions) {
            if ($null -ne $p.Value) {
                $value += $p.Value
                $latent += $p.Latent
            }
        }
        return [pscustomobject]@{
            Account        = [string]$account.code
            Label          = [string]$account.label
            Cash           = [long]$account.balance
            Positions      = $positions
            PositionsValue = $value
            Total          = [long]$account.balance + $value
            Latent         = $latent
            RealizedYear   = [Portfolio]::Realized($account.code, [DateTime]::UtcNow.Year)
        }
    }
}
