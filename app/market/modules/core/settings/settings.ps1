# MarketSettings : persistent/market/settings.json (ecrit seulement depuis l'ecran Reglages)
class MarketSettings {
    # Forme du fichier (montants en devise decimale), completee par les defauts
    static [hashtable] Raw() {
        $raw = $global:market_default_settings | ConvertTo-Json -Depth 5 | ConvertFrom-Json -AsHashtable
        if (Test-Path -LiteralPath $global:market_settings_path -PathType Leaf) {
            try {
                $user = Get-Content -LiteralPath $global:market_settings_path -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable
                foreach ($k in @($user.Keys)) {
                    if ($k -in 'fees', 'tax' -and $user[$k] -is [System.Collections.IDictionary]) {
                        foreach ($sub in @($user[$k].Keys)) { $raw[$k][$sub] = $user[$k][$sub] }
                    }
                    else {
                        $raw[$k] = $user[$k]
                    }
                }
            }
            catch {
                Write-Warning "market : settings.json illisible, valeurs par défaut utilisées"
            }
        }
        return $raw
    }

    static [long] ToMinor($amount) {
        return [long][Math]::Round([decimal]$amount * $global:economy_minor_units)
    }

    # Forme exploitee par le code : montants en centimes, taux en decimal
    static [hashtable] Load() {
        $raw = [MarketSettings]::Raw()
        return @{
            SpreadPct = [decimal]$raw.spreadPct
            MinOrder  = [MarketSettings]::ToMinor($raw.minOrder)
            Tiers     = @($raw.fees.tiers | ForEach-Object { @{ Max = [MarketSettings]::ToMinor($_.max); Fixed = [MarketSettings]::ToMinor($_.fixed) } } | Sort-Object { $_.Max })
            AbovePct  = [decimal]$raw.fees.abovePct
            TaxRate   = [decimal]$raw.tax.ratePct
            TaxDate   = [string]$raw.tax.date
            Exemption = [MarketSettings]::ToMinor($raw.tax.exemptionThreshold)
        }
    }

    static [void] Save([hashtable]$raw) {
        $dir = Split-Path -Parent $global:market_settings_path
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $json = ($raw | ConvertTo-Json -Depth 5) -replace "`r?`n", "`r`n"
        [System.IO.File]::WriteAllText($global:market_settings_path, "$json`r`n", [System.Text.UTF8Encoding]::new($false))
    }
}
