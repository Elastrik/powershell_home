# API publique Binance : bougies journalieres (cloture a 00:00 UTC)
class BinanceProvider : MarketProvider {
    [object[]] GetDailyCloses([string]$ref, [datetime]$sinceUtcDay) {
        $since = [DateTimeOffset]::new([DateTime]::SpecifyKind($sinceUtcDay.Date, [DateTimeKind]::Utc)).ToUnixTimeMilliseconds()
        $uri = "https://api.binance.com/api/v3/klines?symbol=$([uri]::EscapeDataString($ref))&interval=1d&startTime=$since&limit=1000"
        $rows = Invoke-RestMethod -Uri $uri -TimeoutSec $global:marketdata_timeout_sec -ErrorAction Stop

        $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        $inv = [cultureinfo]::InvariantCulture
        $closes = [System.Collections.Generic.List[object]]::new()
        foreach ($k in $rows) {
            # [0] ouverture (ms), [4] cloture (chaine decimale), [6] fermeture (ms)
            if ([long]$k[6] -ge $now) { continue }
            $close = [decimal]::Parse([string]$k[4], $inv) * 100
            $closes.Add([pscustomobject]@{
                    Day   = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$k[0]).UtcDateTime.ToString('yyyy-MM-dd', $inv)
                    Close = [long][Math]::Round($close, [MidpointRounding]::AwayFromZero)
                })
        }
        return $closes.ToArray()
    }
}
