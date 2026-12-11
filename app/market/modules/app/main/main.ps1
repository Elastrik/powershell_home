# MarketMenu (JSON), MarketRenderer (lignes body), MarketApp (orchestration)
class MarketMenu {

    # --- Helpers ---

    static [hashtable] Opt([string]$key, [string]$label, [string]$color) {
        return @{ key = $key; label = $label; command = 'exit'; color = $color }
    }

    # Mode select : saisie sur la ligne, le menu renvoie <key><saisie>
    static [hashtable] InputOpt([string]$key, [string]$label, [string]$color) {
        return @{ key = $key; label = $label; command = 'exit'; color = $color; input = $true }
    }

    static [hashtable] Back([string]$label) {
        return @{ key = 'Q'; label = $label; command = 'exit'; color = 'DarkGray'; catchAll = $true }
    }

    static [hashtable] Seg([string]$text, [string]$color) {
        return @{ text = $text; color = $color }
    }

    static [hashtable] FieldLine([string]$label, [string]$value, [string]$color) {
        return @{ segments = @(
                [MarketMenu]::Seg($label.PadRight(22), 'Gray')
                [MarketMenu]::Seg(' : ', 'DarkGray')
                [MarketMenu]::Seg($value, $color)
            )
        }
    }

    static [hashtable] Separator() {
        return [MarketMenu]::Seg('─' * 83, 'DarkGray')
    }

    # Message affiché le temps d'être lu avant le redessin du menu
    static [void] Notice([string]$text, [string]$color) {
        [MarketMenu]::Notice($text, $color, 800)
    }

    static [void] Notice([string]$text, [string]$color, [int]$milliseconds) {
        Write-Host "  $text" -ForegroundColor $color
        Start-Sleep -Milliseconds $milliseconds
    }

    # Clé d'une option, ou <key><saisie> d'une option input ; réponse vide = option catchAll
    static [string] Ask([string]$json) {
        $options = @(($json | ConvertFrom-Json).options)
        $menu = [Menu]::new($json)
        while ($true) {
            $text = "$($menu.Show())".Trim()
            if (-not $text) { return [string]($options | Where-Object { $_.catchAll } | Select-Object -First 1).key }
            if ($options.key -contains $text) { return $text }
            $typed = $options | Where-Object { $_.input -and $text.StartsWith([string]$_.key, [System.StringComparison]::OrdinalIgnoreCase) }
            if ($typed) { return $text }
            [MarketMenu]::Notice('Choix invalide.', 'Red')
        }
        return ''
    }

    static [string] Json([string]$title, [string]$subtitle, [string]$color, [object[]]$body, [object[]]$options) {
        $menu = @{
            title    = $title
            subtitle = $subtitle
            color    = $color
            mode     = 'select'
            body     = $body
            options  = $options
        }
        return $menu | ConvertTo-Json -Depth 6
    }

    # --- Écrans ---

    static [string] Main([hashtable]$view) {
        $options = @(
            [MarketMenu]::Opt('1', 'Acheter', 'Green')
            [MarketMenu]::Opt('2', 'Vendre', 'Red')
            [MarketMenu]::Opt('3', 'Portefeuille', 'Cyan')
            [MarketMenu]::Opt('4', 'Historique des ordres', 'Cyan')
            [MarketMenu]::Opt('5', 'Compte de trading', 'Yellow')
            [MarketMenu]::Opt('6', 'Réglages', 'Magenta')
            [MarketMenu]::Opt('B', 'Banque', 'Yellow')
            [MarketMenu]::Back('Quitter')
        )
        return [MarketMenu]::Json('~~ M A R K E T ~~', 'Que souhaitez-vous faire ?', 'Cyan', [MarketRenderer]::MainLines($view), $options)
    }

    static [string] Portfolio([object]$p) {
        return [MarketMenu]::Json('PORTEFEUILLE', "Compte $($p.Account)", 'Cyan', [MarketRenderer]::PortfolioLines($p), @([MarketMenu]::Back('Retour')))
    }

    static [string] History([object[]]$trades, [int]$page) {
        $options = @(
            [MarketMenu]::Opt('N', 'Page suivante (plus ancien)', 'Cyan')
            [MarketMenu]::Opt('P', 'Page précédente', 'Cyan')
            [MarketMenu]::Back('Retour')
        )
        return [MarketMenu]::Json('HISTORIQUE', "Ordres, plus récents d'abord - page $($page + 1)", 'Cyan', [MarketRenderer]::HistoryLines($trades), $options)
    }

    static [string] Settings([hashtable]$raw, [string]$taxAccount) {
        $options = @(
            [MarketMenu]::Opt('1', 'Spread (%)', 'White')
            [MarketMenu]::Opt('2', 'Ordre minimum', 'White')
            [MarketMenu]::Opt('3', 'Paliers de frais fixes', 'White')
            [MarketMenu]::Opt('4', 'Frais au-delà des paliers (%)', 'White')
            [MarketMenu]::Opt('5', "Taux d'impôt (%)", 'White')
            [MarketMenu]::Opt('6', 'Date de prélèvement (MM-JJ)', 'White')
            [MarketMenu]::Opt('7', "Seuil d'exonération (cessions)", 'White')
            [MarketMenu]::Opt('8', "Compte d'impôt", 'Yellow')
            [MarketMenu]::Back('Retour')
        )
        return [MarketMenu]::Json('RÉGLAGES', 'Valeur à modifier', 'Magenta', [MarketRenderer]::SettingsLines($raw, $taxAccount), $options)
    }

    # Une option par actif, clé = symbole. $assets : @{ Symbol; Color; Quote; Quantity }
    static [string] Assets([string]$title, [object[]]$assets) {
        $keyWidth = 0
        foreach ($a in $assets) { $keyWidth = [Math]::Max($keyWidth, $a.Symbol.Length) }
        $options = @(foreach ($a in $assets) {
                $close = if ($a.Quote) { [Bank]::FormatAmount($a.Quote.Close) } else { '-' }
                $segments = @(
                    # complète la largeur de la clé : les clôtures restent alignées
                    [MarketMenu]::Seg("$($a.Symbol) ".PadRight(2 * $keyWidth + 1 - $a.Symbol.Length), [MarketRenderer]::AssetColor($a.Color))
                    [MarketMenu]::Seg(("{0,16}" -f $close), 'Yellow')
                )
                if ($a.Quantity -gt 0) {
                    $segments += [MarketMenu]::Seg("   détenu $([Portfolio]::FormatQuantity($a.Quantity))", 'Magenta')
                }
                @{ key = $a.Symbol; segments = $segments; command = 'exit'; color = 'White' }
            })
        $options += [MarketMenu]::Back('Retour')
        return [MarketMenu]::Json($title, 'Actif (flèches ou symbole)', 'Cyan', @(), $options)
    }

    static [string] BuyInput([object]$asset, [long]$cash) {
        $close = if ($asset.Quote) { [Bank]::FormatAmount($asset.Quote.Close) } else { '-' }
        $day = if ($asset.Quote) { [MarketRenderer]::FormatDay($asset.Quote.Day) } else { '-' }
        $body = @(
            [MarketMenu]::FieldLine('Clôture', $close, 'Yellow')
            [MarketMenu]::FieldLine('Date', $day, 'Cyan')
            [MarketMenu]::FieldLine('Solde du compte', [Bank]::FormatAmount($cash), 'Yellow')
        )
        $options = @(
            [MarketMenu]::InputOpt('M', "Montant à investir, frais inclus ($($global:economy_devise))", 'Green')
            [MarketMenu]::Back('Retour')
        )
        return [MarketMenu]::Json("ACHAT $($asset.Symbol)", 'Montant de l''ordre', 'Green', $body, $options)
    }

    static [string] SellInput([object]$asset) {
        $close = if ($asset.Quote) { [Bank]::FormatAmount($asset.Quote.Close) } else { '-' }
        $body = @(
            [MarketMenu]::FieldLine('Quantité détenue', [Portfolio]::FormatQuantity($asset.Quantity), 'Magenta')
            [MarketMenu]::FieldLine('Clôture', $close, 'Yellow')
        )
        $options = @(
            [MarketMenu]::InputOpt('S', 'Quantité (décimal, NN% ou tout)', 'Red')
            [MarketMenu]::Back('Retour')
        )
        return [MarketMenu]::Json("VENTE $($asset.Symbol)", 'Quantité de l''ordre', 'Red', $body, $options)
    }

    # $preview : objet renvoye par Broker.Preview*
    static [string] Confirm([object]$preview) {
        $buy = $preview.Side -eq 'buy'
        $options = @(
            [MarketMenu]::Opt('V', "Valider l'ordre", 'Green')
            @{ key = 'N'; label = 'Annuler'; command = 'exit'; color = 'DarkGray'; catchAll = $true }
        )
        $title = if ($buy) { 'ACHAT' } else { 'VENTE' }
        return [MarketMenu]::Json($title, "Confirmer l'ordre ?", 'Yellow', [MarketRenderer]::OrderLines($preview), $options)
    }
}

class MarketRenderer {
    static [string] Cut([string]$text, [int]$width) {
        if ($text.Length -gt $width) { return $text.Substring(0, $width - 1) + '…' }
        return $text.PadRight($width)
    }

    static [string] AssetColor([string]$color) {
        if ($color -and $null -ne ($color -as [ConsoleColor])) { return $color }
        return 'White'
    }

    static [string] SignColor([long]$amount) {
        if ($amount -lt 0) { return 'Red' }
        return 'Green'
    }

    static [string] FormatDay([string]$day) {
        if (-not $day) { return '-' }
        return "$($day.Substring(8, 2))/$($day.Substring(5, 2))"
    }

    static [hashtable] ChangeSeg($pct) {
        if ($null -eq $pct) { return [MarketMenu]::Seg(("{0,9} " -f '-'), 'DarkGray') }
        $v = [Math]::Round([decimal]$pct, 2)
        $color = if ($v -ge 0) { 'Green' } else { 'Red' }
        $text = $v.ToString('+0.00;-0.00;0.00', [cultureinfo]::InvariantCulture).Replace('.', ',') + ' %'
        return [MarketMenu]::Seg(("{0,9} " -f $text), $color)
    }

    # $view : @{ Status; Day; Portfolio; Rows = @(@{ Symbol; Name; Color; Quote; Quantity }); Messages }
    static [object[]] MainLines([hashtable]$view) {
        $lines = [System.Collections.Generic.List[object]]::new()
        if ($view.Status.Status -eq 'offline') {
            $day = if ($view.Day) { $view.Day } else { 'aucun' }
            $lines.Add([MarketMenu]::Seg("HORS RÉSEAU — cours du $day", 'Red'))
            if ($view.Status.LastError) { $lines.Add([MarketMenu]::Seg([string]$view.Status.LastError, 'DarkGray')) }
        }

        $p = $view.Portfolio
        $lines.Add([MarketMenu]::FieldLine('Compte', "$($p.Account) ($($p.Label))", 'Cyan'))
        $lines.Add([MarketMenu]::FieldLine('Cash', [Bank]::FormatAmount($p.Cash), 'Yellow'))
        $lines.Add([MarketMenu]::FieldLine('Valeur des positions', [Bank]::FormatAmount($p.PositionsValue), 'Magenta'))
        $lines.Add([MarketMenu]::FieldLine('Total', [Bank]::FormatAmount($p.Total), 'Yellow'))
        $lines.Add([MarketMenu]::FieldLine('P&L latent', [Bank]::FormatAmount($p.Latent), [MarketRenderer]::SignColor($p.Latent)))
        $lines.Add([MarketMenu]::FieldLine('P&L réalisé (année)', [Bank]::FormatAmount($p.RealizedYear), [MarketRenderer]::SignColor($p.RealizedYear)))
        $lines.Add([MarketMenu]::Separator())
        $lines.Add([MarketMenu]::Seg(("{0} {1} {2,15} {3,5} {4,9} {5,9} {6,9} {7,15}" -f 'Sym.', 'Nom'.PadRight(10), 'Clôture', 'Date', '1j', '7j', '30j', 'Détenu'), 'Gray'))
        foreach ($r in $view.Rows) {
            $segments = [System.Collections.Generic.List[object]]::new()
            $segments.Add([MarketMenu]::Seg("$([MarketRenderer]::Cut($r.Symbol, 4)) ", [MarketRenderer]::AssetColor($r.Color)))
            $segments.Add([MarketMenu]::Seg("$([MarketRenderer]::Cut($r.Name, 10)) ", 'Gray'))
            $q = $r.Quote
            if ($q) {
                $segments.Add([MarketMenu]::Seg(("{0,15} " -f [Bank]::FormatAmount($q.Close)), 'Yellow'))
                $segments.Add([MarketMenu]::Seg(("{0,5} " -f [MarketRenderer]::FormatDay($q.Day)), 'DarkGray'))
                $segments.Add([MarketRenderer]::ChangeSeg($q.Change1d))
                $segments.Add([MarketRenderer]::ChangeSeg($q.Change7d))
                $segments.Add([MarketRenderer]::ChangeSeg($q.Change30d))
            }
            else {
                $segments.Add([MarketMenu]::Seg(("{0,15} {1}" -f '-', (' ' * 36)), 'DarkGray'))
            }
            $held = if ($r.Quantity -gt 0) { [Portfolio]::FormatQuantity($r.Quantity) } else { '-' }
            $segments.Add([MarketMenu]::Seg(("{0,15}" -f $held), 'Magenta'))
            $lines.Add(@{ segments = $segments.ToArray() })
        }
        foreach ($m in @($view.Messages)) {
            if ($m) { $lines.Add([MarketMenu]::Seg([string]$m, 'Yellow')) }
        }
        return $lines.ToArray()
    }

    # $p : objet renvoye par Broker.Preview*
    static [object[]] OrderLines([object]$p) {
        $buy = $p.Side -eq 'buy'
        $lines = [System.Collections.Generic.List[object]]::new()
        $lines.Add([MarketMenu]::FieldLine('Actif', $p.Symbol, 'Cyan'))
        $lines.Add([MarketMenu]::FieldLine('Compte', $p.Account, 'Cyan'))
        $lines.Add([MarketMenu]::FieldLine("Cours du $([MarketRenderer]::FormatDay($p.Day))", [Bank]::FormatAmount($p.Close), 'Yellow'))
        $lines.Add([MarketMenu]::FieldLine("Prix d'exécution", [Bank]::FormatAmount($p.Price), 'Yellow'))
        $lines.Add([MarketMenu]::FieldLine('Quantité', "$([Portfolio]::FormatQuantity($p.Quantity)) $($p.Symbol)", 'Magenta'))
        if (-not $buy) { $lines.Add([MarketMenu]::FieldLine('Montant brut', [Bank]::FormatAmount($p.Gross), 'Yellow')) }
        $lines.Add([MarketMenu]::FieldLine('Frais', [Bank]::FormatAmount($p.Fee), 'Red'))
        if ($buy) {
            $lines.Add([MarketMenu]::FieldLine('Total débité', [Bank]::FormatAmount($p.Gross), 'Yellow'))
        }
        else {
            $lines.Add([MarketMenu]::FieldLine('Net crédité', [Bank]::FormatAmount($p.Net), 'Yellow'))
            $lines.Add([MarketMenu]::FieldLine('P&L réalisé', [Bank]::FormatAmount($p.Realized), [MarketRenderer]::SignColor($p.Realized)))
        }
        $lines.Add([MarketMenu]::FieldLine('Solde après', [Bank]::FormatAmount($p.BalanceAfter), 'Yellow'))
        return $lines.ToArray()
    }

    static [object[]] PortfolioLines([object]$p) {
        $lines = [System.Collections.Generic.List[object]]::new()
        $lines.Add([MarketMenu]::Seg(("{0,-5} {1,15} {2,15} {3,15} {4,15} {5,15}" -f 'Sym.', 'Quantité', 'PMP', 'Clôture', 'Valeur', 'P&L latent'), 'Gray'))
        $lines.Add([MarketMenu]::Separator())
        if (@($p.Positions).Count -eq 0) { $lines.Add([MarketMenu]::Seg('(aucune position)', 'DarkGray')) }
        foreach ($x in $p.Positions) {
            $segments = [System.Collections.Generic.List[object]]::new()
            $segments.Add([MarketMenu]::Seg(("{0,-5} " -f $x.Symbol), 'Cyan'))
            $segments.Add([MarketMenu]::Seg(("{0,15} " -f [Portfolio]::FormatQuantity($x.Quantity)), 'Magenta'))
            $segments.Add([MarketMenu]::Seg(("{0,15} " -f [Bank]::FormatAmount($x.AvgPrice)), 'Gray'))
            if ($null -eq $x.Value) {
                $segments.Add([MarketMenu]::Seg(("{0,15} {0,15} {0,15}" -f '-'), 'DarkGray'))
            }
            else {
                $segments.Add([MarketMenu]::Seg(("{0,15} {1,15} " -f [Bank]::FormatAmount($x.Close), [Bank]::FormatAmount($x.Value)), 'Yellow'))
                $segments.Add([MarketMenu]::Seg(("{0,15}" -f [Bank]::FormatAmount($x.Latent)), [MarketRenderer]::SignColor($x.Latent)))
            }
            $lines.Add(@{ segments = $segments.ToArray() })
        }
        $lines.Add([MarketMenu]::Separator())
        $lines.Add([MarketMenu]::FieldLine('Cash', [Bank]::FormatAmount($p.Cash), 'Yellow'))
        $lines.Add([MarketMenu]::FieldLine('Total', [Bank]::FormatAmount($p.Total), 'Yellow'))
        $lines.Add([MarketMenu]::FieldLine('P&L latent', [Bank]::FormatAmount($p.Latent), [MarketRenderer]::SignColor($p.Latent)))
        $lines.Add([MarketMenu]::FieldLine('P&L réalisé (année)', [Bank]::FormatAmount($p.RealizedYear), [MarketRenderer]::SignColor($p.RealizedYear)))
        return $lines.ToArray()
    }

    static [object[]] HistoryLines([object[]]$trades) {
        if (@($trades).Count -eq 0) { return @([MarketMenu]::Seg('(aucun ordre)', 'DarkGray')) }
        $lines = [System.Collections.Generic.List[object]]::new()
        foreach ($t in $trades) {
            $buy = $t.side -eq 'buy'
            $segments = [System.Collections.Generic.List[object]]::new()
            $segments.Add([MarketMenu]::Seg("$(([datetime]$t.created_at).ToLocalTime().ToString('dd/MM/yy HH:mm')) ", 'DarkGray'))
            $segments.Add([MarketMenu]::Seg("$(if ($buy) { 'Achat' } else { 'Vente' }) ", $(if ($buy) { 'Green' } else { 'Red' })))
            $segments.Add([MarketMenu]::Seg(("{0,-4} " -f [Portfolio]::SymbolOf([string]$t.asset)), 'Cyan'))
            $segments.Add([MarketMenu]::Seg(("{0,13} " -f [Portfolio]::FormatQuantity($t.quantity)), 'Magenta'))
            $segments.Add([MarketMenu]::Seg(("{0,14} " -f [Bank]::FormatAmount($t.cash)), 'Yellow'))
            $segments.Add([MarketMenu]::Seg("frais $([Bank]::FormatAmount($t.fee)) ", 'DarkGray'))
            $segments.Add([MarketMenu]::Seg([MarketRenderer]::Cut([string]$t.account, 10), 'Gray'))
            if (-not $buy) {
                $segments.Add([MarketMenu]::Seg(" $([Bank]::FormatAmount($t.realized))", [MarketRenderer]::SignColor($t.realized)))
            }
            $lines.Add(@{ segments = $segments.ToArray() })
        }
        return $lines.ToArray()
    }

    # $raw : forme de settings.json
    static [object[]] SettingsLines([hashtable]$raw, [string]$taxAccount) {
        $devise = $global:economy_devise
        $tiers = @($raw.fees.tiers | ForEach-Object { "$($_.max):$($_.fixed)" }) -join '  '
        return @(
            [MarketMenu]::FieldLine('Spread', "$($raw.spreadPct) %", 'Cyan')
            [MarketMenu]::FieldLine('Ordre minimum', "$($raw.minOrder) $devise", 'Cyan')
            [MarketMenu]::FieldLine('Paliers (max:frais)', $tiers, 'Cyan')
            [MarketMenu]::FieldLine('Au-delà', "$($raw.fees.abovePct) %", 'Cyan')
            [MarketMenu]::FieldLine("Taux d'impôt", "$($raw.tax.ratePct) %", 'Cyan')
            [MarketMenu]::FieldLine('Date de prélèvement', "$($raw.tax.date)", 'Cyan')
            [MarketMenu]::FieldLine("Seuil d'exonération", "$($raw.tax.exemptionThreshold) $devise", 'Cyan')
            [MarketMenu]::FieldLine("Compte d'impôt", $taxAccount, 'Yellow')
        )
    }
}

class MarketApp {
    static [string[]] $Messages = @()   # messages du lancement affiches sur l'ecran principal

    static [hashtable] View() {
        $portfolio = [Portfolio]::Load()
        $rows = @(foreach ($a in Get-MarketAssets) {
                $position = $portfolio.Positions | Where-Object { $_.Symbol -eq $a.Symbol } | Select-Object -First 1
                @{
                    Symbol   = $a.Symbol
                    Name     = $a.Name
                    Color    = $a.Color
                    Quote    = Get-MarketQuote -Symbol $a.Symbol
                    Quantity = $(if ($position) { [long]$position.Quantity } else { [long]0 })
                }
            })
        $days = @($rows | ForEach-Object { if ($_.Quote) { $_.Quote.Day } } | Sort-Object)
        return @{
            Status    = Get-MarketStatus
            Day       = $(if ($days.Count -gt 0) { $days[-1] } else { $null })
            Portfolio = $portfolio
            Rows      = $rows
            Messages  = [MarketApp]::Messages
        }
    }

    static [void] Run() {
        Write-Host "  Mise à jour des cours..." -ForegroundColor DarkGray
        Update-MarketData | Out-Null
        [MarketApp]::Messages = @()
        try {
            [MarketApp]::Messages = [TaxEngine]::ApplyDue()
        }
        catch {
            [MarketApp]::Fail("Flat tax : $($_.Exception.Message)")
        }

        $continue = $true
        while ($continue) {
            $choice = [MarketMenu]::Ask([MarketMenu]::Main([MarketApp]::View())).ToUpper()
            try {
                switch ($choice) {
                    '1' { [MarketApp]::Buy() }
                    '2' { [MarketApp]::Sell() }
                    '3' { [MarketApp]::ShowPortfolio() }
                    '4' { [MarketApp]::ShowHistory() }
                    '6' { [MarketApp]::EditSettings() }
                    '5' { [MarketApp]::ChooseAccount($global:market_key_trading) }
                    'B' { Show-Bank }
                    default { $continue = $false }
                }
            }
            catch {
                [MarketApp]::Fail($_.Exception.Message)
            }
        }
    }

    static [void] Fail([string]$message) {
        [MarketMenu]::Notice($message, 'Red', 1500)
    }

    static [void] Done([string]$message) {
        [MarketMenu]::Notice($message, 'Green')
    }

    # Actif choisi dans la liste ; $null si retour
    static [object] ChooseAsset([string]$title, [object[]]$assets) {
        $choice = [MarketMenu]::Ask([MarketMenu]::Assets($title, $assets))
        return $assets | Where-Object { $_.Symbol -eq $choice } | Select-Object -First 1
    }

    # L'ordre n'est execute que sur V
    static [void] Confirm([object]$preview) {
        if ([MarketMenu]::Ask([MarketMenu]::Confirm($preview)) -ne 'V') {
            [MarketMenu]::Notice('Ordre annulé.', 'DarkGray')
            return
        }
        [Broker]::Execute($preview)
        [MarketApp]::Done('Ordre exécuté')
    }

    static [void] Buy() {
        while ($true) {
            $view = [MarketApp]::View()
            $asset = [MarketApp]::ChooseAsset('ACHETER', @($view.Rows))
            if ($null -eq $asset) { return }
            while ($true) {
                $choice = [MarketMenu]::Ask([MarketMenu]::BuyInput($asset, $view.Portfolio.Cash))
                if ($choice -eq 'Q') { break }
                $text = $choice.Substring(1).Trim()
                if (-not $text) { continue }
                $preview = $null
                try {
                    $amount = [Bank]::ParseAmount($text)
                    if ($null -eq $amount) { throw "Montant invalide" }
                    $preview = [Broker]::PreviewBuy($asset.Symbol, $amount)
                }
                catch {
                    [MarketApp]::Fail($_.Exception.Message)
                    continue
                }
                [MarketApp]::Confirm($preview)
                return
            }
        }
    }

    static [void] Sell() {
        # les positions restent vendables meme si l'actif a quitte le catalogue
        $held = @([MarketApp]::View().Portfolio.Positions | ForEach-Object {
                @{ Symbol = $_.Symbol; Color = 'Cyan'; Quote = (Get-MarketQuote -Symbol $_.Symbol); Quantity = $_.Quantity }
            })
        if ($held.Count -eq 0) { throw "Aucune position à vendre" }
        while ($true) {
            $asset = [MarketApp]::ChooseAsset('VENDRE', $held)
            if ($null -eq $asset) { return }
            while ($true) {
                $choice = [MarketMenu]::Ask([MarketMenu]::SellInput($asset))
                if ($choice -eq 'Q') { break }
                $text = $choice.Substring(1).Trim()
                if (-not $text) { continue }
                $preview = $null
                try {
                    $quantity = [Broker]::ParseQuantity($text, $asset.Quantity)
                    $preview = [Broker]::PreviewSell($asset.Symbol, $quantity)
                }
                catch {
                    [MarketApp]::Fail($_.Exception.Message)
                    continue
                }
                [MarketApp]::Confirm($preview)
                return
            }
        }
    }

    static [void] ShowPortfolio() {
        [MarketMenu]::Ask([MarketMenu]::Portfolio([Portfolio]::Load())) | Out-Null
    }

    static [void] ShowHistory() {
        $trades = @([Bank]::GetInstance().GetTrades(@{ App = $global:market_app_name }))
        $size = $global:market_page_size
        $page = 0
        while ($true) {
            $slice = @($trades | Select-Object -Skip ($page * $size) -First $size)
            $choice = [MarketMenu]::Ask([MarketMenu]::History($slice, $page))
            if ($choice -eq 'N') {
                if (($page + 1) * $size -lt $trades.Count) { $page++ }
            }
            elseif ($choice -eq 'P') {
                if ($page -gt 0) { $page-- }
            }
            else { return }
        }
    }

    # Saisie d'un nombre positif ou nul (virgule ou point) ; $null si saisie vide
    static [object] AskNumber([string]$prompt) {
        $text = "$(Read-Host "  $prompt (vide = annuler)")".Trim().Replace(',', '.')
        if (-not $text) { return $null }
        if ($text -notmatch '^\d{1,9}(\.\d{1,4})?$') { throw "Nombre invalide" }
        return [decimal]::Parse($text, [cultureinfo]::InvariantCulture)
    }

    # "10:0,99 25:1,49" -> paliers tries par borne
    static [object[]] ParseTiers([string]$text) {
        $inv = [cultureinfo]::InvariantCulture
        $tiers = foreach ($part in ($text.Trim() -split '[\s;]+')) {
            if ($part.Replace(',', '.') -notmatch '^(\d{1,9}(?:\.\d{1,2})?):(\d{1,9}(?:\.\d{1,2})?)$') { throw "Palier invalide : $part" }
            @{ max = [decimal]::Parse($Matches[1], $inv); fixed = [decimal]::Parse($Matches[2], $inv) }
        }
        return @($tiers | Sort-Object { $_.max })
    }

    static [void] EditSettings() {
        $continue = $true
        while ($continue) {
            $raw = [MarketSettings]::Raw()
            $taxAccount = [string](Get-EconomyAccount -Key $global:market_key_tax).code
            $choice = [MarketMenu]::Ask([MarketMenu]::Settings($raw, $taxAccount)).ToUpper()
            try {
                switch ($choice) {
                    '1' {
                        $v = [MarketApp]::AskNumber('Spread en %')
                        if ($null -ne $v) {
                            if ($v -ge 100) { throw "Le spread doit être inférieur à 100 %" }
                            $raw.spreadPct = $v
                            [MarketSettings]::Save($raw)
                        }
                    }
                    '2' {
                        $v = [MarketApp]::AskNumber('Ordre minimum')
                        if ($null -ne $v) { $raw.minOrder = $v; [MarketSettings]::Save($raw) }
                    }
                    '3' {
                        $text = "$(Read-Host '  Paliers max:frais séparés par des espaces (vide = annuler)')".Trim()
                        if ($text) { $raw.fees.tiers = [MarketApp]::ParseTiers($text); [MarketSettings]::Save($raw) }
                    }
                    '4' {
                        $v = [MarketApp]::AskNumber('Frais en %')
                        if ($null -ne $v) { $raw.fees.abovePct = $v; [MarketSettings]::Save($raw) }
                    }
                    '5' {
                        $v = [MarketApp]::AskNumber("Taux d'impôt en %")
                        if ($null -ne $v) { $raw.tax.ratePct = $v; [MarketSettings]::Save($raw) }
                    }
                    '6' {
                        $text = "$(Read-Host '  Date MM-JJ (vide = annuler)')".Trim()
                        if ($text) {
                            $parsed = [datetime]::MinValue
                            if (-not [datetime]::TryParseExact("2001-$text", 'yyyy-MM-dd', [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$parsed)) {
                                throw "Date invalide"
                            }
                            $raw.tax.date = $text
                            [MarketSettings]::Save($raw)
                        }
                    }
                    '7' {
                        $v = [MarketApp]::AskNumber("Seuil d'exonération")
                        if ($null -ne $v) { $raw.tax.exemptionThreshold = $v; [MarketSettings]::Save($raw) }
                    }
                    '8' { [MarketApp]::ChooseAccount($global:market_key_tax) }
                    default { $continue = $false }
                }
            }
            catch {
                [MarketApp]::Fail($_.Exception.Message)
            }
        }
    }

    # Lie la cle a un compte ouvert choisi dans la liste
    static [void] ChooseAccount([string]$key) {
        $title = if ($key -eq $global:market_key_tax) { "Compte d'impôt" } else { 'Compte de trading' }
        $account = [BankMenu]::ChooseAccount($title)
        if ($null -eq $account) { return }
        [Bank]::GetInstance().Bind($key, $account.code)
        [MarketApp]::Done("Compte sélectionné : $($account.code)")
    }
}
