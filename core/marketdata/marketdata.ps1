# MarketData : mise a jour de l'historique et lecture des cours (sans affichage)
class MarketData {
    # Ne leve jamais : l'echec est porte par le statut renvoye
    static [object] Update([bool]$force) {
        $global:marketdata_last_request_count = 0
        try {
            $db = [MarketDataDb]::GetInstance()
            # jour UTC : la cloture de la veille est disponible des 00:00 UTC
            $today = [DateTime]::UtcNow.Date
            $inv = [cultureinfo]::InvariantCulture
            $todayText = $today.ToString('yyyy-MM-dd', $inv)
            if (-not $force -and $db.GetMeta('last_success_day') -eq $todayText) {
                return [MarketData]::Status()
            }

            $assets = @($db.Query('SELECT symbol,provider,provider_ref FROM asset WHERE enabled=1 ORDER BY rowid'))
            if ($assets.Count -eq 0) { return [MarketData]::Status() }

            $errors = @()
            foreach ($a in $assets) {
                try {
                    $type = $global:marketdata_providers[[string]$a.provider]
                    if ($null -eq $type) { throw "fournisseur inconnu : $($a.provider)" }
                    $last = $db.Scalar('SELECT MAX(day) FROM price_daily WHERE symbol=@s', @{ s = $a.symbol })
                    $since = if ($last) {
                        [datetime]::ParseExact([string]$last, 'yyyy-MM-dd', $inv).AddDays(1)
                    }
                    else {
                        $today.AddDays(- $global:marketdata_backfill_days)
                    }
                    $global:marketdata_last_request_count++
                    $closes = @($type::new().GetDailyCloses([string]$a.provider_ref, $since))
                    if ($closes.Count -gt 0) {
                        $symbol = [string]$a.symbol
                        $db.InTx({
                                foreach ($c in $closes) {
                                    $db.Query('INSERT OR REPLACE INTO price_daily (symbol,day,close) VALUES (@s,@d,@c)', @{ s = $symbol; d = [string]$c.Day; c = [long]$c.Close }) | Out-Null
                                }
                            }.GetNewClosure())
                    }
                }
                catch {
                    $errors += "$($a.symbol) : $($_.Exception.Message)"
                }
            }

            if ($errors.Count -eq 0) {
                $db.SetMeta('status', 'online')
                $db.SetMeta('last_error', '')
                $db.SetMeta('last_success_day', $todayText)
                $db.SetMeta('last_success_at', [MarketDataDb]::Now())
            }
            else {
                $db.SetMeta('status', 'offline')
                $db.SetMeta('last_error', [string]$errors[0])
            }
            return [MarketData]::Status()
        }
        catch {
            return [pscustomobject]@{ Status = 'offline'; LastSuccessAt = $null; LastError = $_.Exception.Message }
        }
    }

    # Status : online, offline, ou unknown tant qu'aucune mise a jour n'a eu lieu
    static [object] Status() {
        $db = [MarketDataDb]::GetInstance()
        $status = $db.GetMeta('status')
        $at = $db.GetMeta('last_success_at')
        $err = $db.GetMeta('last_error')
        return [pscustomobject]@{
            Status        = $(if ($status) { $status } else { 'unknown' })
            LastSuccessAt = $(if ($at) { $at } else { $null })
            LastError     = $(if ($err) { $err } else { $null })
        }
    }

    static [object[]] Assets() {
        return @([MarketDataDb]::GetInstance().Query('SELECT symbol,name,color FROM asset WHERE enabled=1 ORDER BY rowid') | ForEach-Object {
                [pscustomobject]@{ Symbol = [string]$_.symbol; Name = [string]$_.name; Color = [string]$_.color }
            })
    }

    # Clotures croissantes, les $days plus recentes
    static [object[]] History([string]$symbol, [int]$days) {
        $rows = @([MarketDataDb]::GetInstance().Query('SELECT day,close FROM price_daily WHERE symbol=@s ORDER BY day DESC LIMIT @n', @{ s = $symbol; n = $days }))
        [array]::Reverse($rows)
        return @($rows | ForEach-Object { [pscustomobject]@{ Day = [string]$_.day; Close = [long]$_.close } })
    }

    # Derniere cloture et variations en %, $null si aucune cloture
    static [object] Quote([string]$symbol) {
        $db = [MarketDataDb]::GetInstance()
        $r = @($db.Query('SELECT p.day,p.close,a.symbol,a.name FROM price_daily p JOIN asset a ON a.symbol=p.symbol WHERE p.symbol=@s ORDER BY p.day DESC LIMIT 1', @{ s = $symbol }))
        if ($r.Count -eq 0) { return $null }

        $inv = [cultureinfo]::InvariantCulture
        $day = [datetime]::ParseExact([string]$r[0].day, 'yyyy-MM-dd', $inv)
        $close = [long]$r[0].close
        $changes = @{}
        foreach ($n in 1, 7, 30) {
            $old = $db.Scalar('SELECT close FROM price_daily WHERE symbol=@s AND day<=@d ORDER BY day DESC LIMIT 1', @{ s = $symbol; d = $day.AddDays(-$n).ToString('yyyy-MM-dd', $inv) })
            $changes[$n] = if ($null -ne $old -and [long]$old -ne 0) { ([decimal]$close - [decimal]$old) * 100 / [decimal]$old } else { $null }
        }
        return [pscustomobject]@{
            Symbol    = [string]$r[0].symbol
            Name      = [string]$r[0].name
            Day       = [string]$r[0].day
            Close     = $close
            Change1d  = $changes[1]
            Change7d  = $changes[7]
            Change30d = $changes[30]
        }
    }
}
