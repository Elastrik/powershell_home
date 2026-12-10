@{
    Version = 1
    Name    = 'init'
    Up      = {
        param([EconomyDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS economy_meta (key TEXT PRIMARY KEY, value TEXT);") | Out-Null
        return $db.db.TableExists('economy_meta')
    }
}
