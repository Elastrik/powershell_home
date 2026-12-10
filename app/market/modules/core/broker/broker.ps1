# Broker : ordres au marche au dernier cours de cloture. Preview* n'ecrit rien.
class Broker {
    # Prix d'execution (centimes par unite entiere), arrondi en defaveur du joueur
    static [long] Price([long]$close, [decimal]$spreadPct, [string]$side) {
        if ($side -eq 'buy') {
            return [long][Math]::Ceiling([decimal]$close * (100 + $spreadPct) / 100)
        }
        return [long][Math]::Floor([decimal]$close * (100 - $spreadPct) / 100)
    }

    hidden static [object] Quote([string]$symbol) {
        $quote = Get-MarketQuote -Symbol $symbol
        if ($null -eq $quote) { throw "Aucun cours disponible pour $symbol" }
        return $quote
    }

    static [long] Held([string]$account, [string]$symbol) {
        $asset = [Portfolio]::AssetCode($symbol)
        $h = [Bank]::GetInstance().GetHoldings($account) | Where-Object { $_.asset -ceq $asset } | Select-Object -First 1
        if ($null -eq $h) { return 0 }
        return [long]$h.quantity
    }

    # Saisie "tout", "NN%" ou quantite decimale -> quantite en 1e-8
    static [long] ParseQuantity([string]$text, [long]$held) {
        $t = "$text".Trim().Replace(' ', '').Replace(',', '.').ToLowerInvariant()
        $inv = [cultureinfo]::InvariantCulture
        if ($t -eq 'tout') { return $held }
        if ($t -match '^(\d{1,3}(\.\d+)?)%$') {
            $pct = [decimal]::Parse($Matches[1], $inv)
            if ($pct -le 0 -or $pct -gt 100) { throw "Pourcentage invalide" }
            return [long][Math]::Floor([decimal]$held * $pct / 100)
        }
        if ($t -match '^\d{1,10}(\.\d{1,8})?$') {
            return [long]([decimal]::Parse($t, $inv) * $global:economy_asset_scale)
        }
        throw "Quantité invalide (décimal, NN% ou tout)"
    }

    # $gross : montant debite, frais inclus (centimes)
    static [object] PreviewBuy([string]$symbol, [long]$gross) {
        if (-not (Get-MarketAssets | Where-Object { $_.Symbol -eq $symbol })) { throw "Actif non négociable : $symbol" }
        $settings = [MarketSettings]::Load()
        $account = Get-EconomyAccount -Key $global:market_key_trading
        if ($gross -le 0 -or $gross -lt $settings.MinOrder) { throw "Ordre minimum : $([Bank]::FormatAmount($settings.MinOrder))" }
        if ($gross -gt [long]$account.balance) { throw "Fonds insuffisants (solde $([Bank]::FormatAmount($account.balance)))" }

        $quote = [Broker]::Quote($symbol)
        $price = [Broker]::Price($quote.Close, $settings.SpreadPct, 'buy')
        $fee = [FeeModel]::new($settings).Fee($gross)
        $net = $gross - $fee
        $quantity = [long]0
        if ($net -gt 0) { $quantity = [long][Math]::Floor([decimal]$net * $global:economy_asset_scale / $price) }
        if ($quantity -le 0) { throw "Montant trop faible après frais" }

        return [pscustomobject]@{
            Side         = 'buy'
            Symbol       = $quote.Symbol
            Account      = [string]$account.code
            Close        = $quote.Close
            Day          = $quote.Day
            Price        = $price
            Quantity     = $quantity
            Gross        = $gross
            Fee          = $fee
            Net          = $net
            CostOut      = [long]0
            Realized     = [long]0
            BalanceAfter = [long]$account.balance - $gross
        }
    }

    static [object] PreviewSell([string]$symbol, [long]$quantity) {
        $account = Get-EconomyAccount -Key $global:market_key_trading
        return [Broker]::PreviewSellFrom([string]$account.code, $symbol, $quantity, $false)
    }

    static [object] PreviewSellFrom([string]$account, [string]$symbol, [long]$quantity, [bool]$ignoreMin) {
        $settings = [MarketSettings]::Load()
        $asset = [Portfolio]::AssetCode($symbol)
        $holding = [Bank]::GetInstance().GetHoldings($account) | Where-Object { $_.asset -eq $asset } | Select-Object -First 1
        if ($null -eq $holding) { throw "Aucune position $symbol sur le compte $account" }
        $held = [long]$holding.quantity
        if ($quantity -le 0) { throw "Quantité nulle" }
        if ($quantity -gt $held) { throw "Quantité détenue : $([Portfolio]::FormatQuantity($held)) $symbol" }

        $symbol = [Portfolio]::SymbolOf([string]$holding.asset)
        $quote = [Broker]::Quote($symbol)
        $price = [Broker]::Price($quote.Close, $settings.SpreadPct, 'sell')
        $gross = [long][Math]::Floor([decimal]$quantity * $price / $global:economy_asset_scale)
        $all = ($quantity -eq $held)
        if (-not $all -and -not $ignoreMin -and $gross -lt $settings.MinOrder) {
            throw "Ordre minimum : $([Bank]::FormatAmount($settings.MinOrder)) (sauf vente totale)"
        }
        $fee = [FeeModel]::new($settings).Fee($gross)
        $net = [Math]::Max([long]0, $gross - $fee)
        $costOut = if ($all) {
            [long]$holding.cost_basis
        }
        else {
            [long][Math]::Round([decimal]$holding.cost_basis * $quantity / $held, [MidpointRounding]::AwayFromZero)
        }

        return [pscustomobject]@{
            Side         = 'sell'
            Symbol       = $symbol
            Account      = $account
            Close        = $quote.Close
            Day          = $quote.Day
            Price        = $price
            Quantity     = $quantity
            Gross        = $gross
            Fee          = $fee
            Net          = $net
            CostOut      = $costOut
            Realized     = $net - $costOut
            BalanceAfter = [long][Bank]::GetInstance().Get($account).balance + $net
        }
    }

    # Lignes decrivant la liquidation d'un compte (sans ecriture)
    static [string[]] LiquidationPreview([string]$account) {
        $lines = foreach ($p in [Portfolio]::Positions($account)) {
            $text = "vente $([Portfolio]::FormatQuantity($p.Quantity)) $($p.Symbol)"
            if ($null -eq $p.Close) {
                "$text impossible : aucun cours"
                continue
            }
            $sale = [Broker]::PreviewSellFrom($account, $p.Symbol, $p.Quantity, $true)
            "$text ≈ $([Bank]::FormatAmount($sale.Net)) net"
        }
        return [string[]]@($lines)
    }

    # Vente de la totalite des positions, minimum d'ordre ignore
    static [void] Liquidate([string]$account) {
        foreach ($p in [Portfolio]::Positions($account)) {
            [Broker]::Execute([Broker]::PreviewSellFrom($account, $p.Symbol, $p.Quantity, $true))
        }
    }

    static [void] Execute([object]$preview) {
        $buy = $preview.Side -eq 'buy'
        $verb = if ($buy) { 'Achat' } else { 'Vente' }
        [Bank]::GetInstance().RecordTrade(@{
                Account   = $preview.Account
                Asset     = [Portfolio]::AssetCode($preview.Symbol)
                Side      = $preview.Side
                Quantity  = $preview.Quantity
                Price     = $preview.Price
                Fee       = $preview.Fee
                Cash      = $(if ($buy) { - $preview.Gross } else { $preview.Net })
                CostDelta = $(if ($buy) { $preview.Gross } else { - $preview.CostOut })
                Realized  = $preview.Realized
                App       = $global:market_app_name
                Ref       = "market.order.$([DateTime]::UtcNow.ToString('yyyyMMddHHmmssfff'))"
                Label     = "$verb $([Portfolio]::FormatQuantity($preview.Quantity)) $($preview.Symbol)"
            })
    }
}
