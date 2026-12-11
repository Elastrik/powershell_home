@{
    Version = 3
    Name    = 'wallet'
    Up      = {
        param([EconomyDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS wallet (id INTEGER PRIMARY KEY CHECK (id = 1), valeur INTEGER NOT NULL);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS wallet_metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);") | Out-Null
        $db.Query("INSERT OR IGNORE INTO wallet (id,valeur) VALUES (1,@s)", @{ s = [long]$global:economy_wallet_start }) | Out-Null
        return ([int]$db.Scalar('SELECT COUNT(*) FROM wallet WHERE id=1') -eq 1)
    }
}