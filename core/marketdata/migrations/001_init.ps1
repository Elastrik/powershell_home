@{
    Version = 1
    Name    = 'init'
    Up      = {
        param([MarketDataDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS marketdata_meta (key TEXT PRIMARY KEY, value TEXT);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS asset (symbol TEXT PRIMARY KEY, name TEXT NOT NULL, provider TEXT NOT NULL, provider_ref TEXT NOT NULL, color TEXT, source TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS price_daily (symbol TEXT NOT NULL, day TEXT NOT NULL, close INTEGER NOT NULL, PRIMARY KEY (symbol, day));") | Out-Null
        return ($db.db.TableExists('marketdata_meta') -and $db.db.TableExists('asset') -and $db.db.TableExists('price_daily'))
    }
}
