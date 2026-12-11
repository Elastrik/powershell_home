# TaxEngine : flat tax annuelle sur les plus-values realisees (ref market.tax.<annee> = deja traitee)
class TaxEngine {
    static [string[]] ApplyDue() {
        return [TaxEngine]::ApplyDue((Get-Date))
    }

    # Renvoie les lignes a afficher pour les annees traitees par cet appel
    static [string[]] ApplyDue([datetime]$today) {
        $bank = [Bank]::GetInstance()
        $sales = @($bank.GetTrades(@{ App = $global:market_app_name; Side = 'sell' }))
        if ($sales.Count -eq 0) { return [string[]]@() }

        $settings = [MarketSettings]::Load()
        $inv = [cultureinfo]::InvariantCulture
        # annee lue comme le filtre Year de GetTrades : 4 premiers caracteres de created_at (UTC)
        $years = @($sales | ForEach-Object {
                $c = $_.created_at
                if ($c -is [datetime]) { $c.ToUniversalTime().Year } else { [int]([string]$c).Substring(0, 4) }
            } | Sort-Object)

        $messages = @()
        for ($year = $years[0]; $year -lt $today.Year; $year++) {
            $due = [datetime]::MinValue
            if (-not [datetime]::TryParseExact("$($year + 1)-$($settings.TaxDate)", 'yyyy-MM-dd', $inv, [System.Globalization.DateTimeStyles]::None, [ref]$due)) {
                $due = [datetime]::new($year + 1, 4, 1)
            }
            $ref = "$($global:market_key_tax).$year"
            if ($today.Date -lt $due -or $bank.HasRef($ref)) { continue }

            $proceeds = [long]0
            $base = [long]0
            foreach ($t in $bank.GetTrades(@{ App = $global:market_app_name; Side = 'sell'; Year = $year })) {
                $proceeds += [long]$t.cash
                $base += [long]$t.realized
            }
            $amount = [long]0
            if ($proceeds -le $settings.Exemption) {
                $label = "Flat tax $year : exonéré"
            }
            elseif ($base -le 0) {
                $label = "Flat tax $year : aucune plus-value"
            }
            else {
                $amount = [long][Math]::Ceiling([decimal]$base * $settings.TaxRate / 100)
                $label = "Flat tax $year"
            }

            # le decouvert est accepte ; un mouvement a 0 sert de marque
            $account = [string](Get-EconomyAccount -Key $global:market_key_tax).code
            $bank.Post($account, - $amount, 'tax', $label, $ref, $true)
            $messages += if ($amount -gt 0) {
                "Flat tax $year prélevée : $([Bank]::FormatAmount($amount)) sur $account"
            }
            else {
                $label
            }
        }
        return [string[]]$messages
    }
}
