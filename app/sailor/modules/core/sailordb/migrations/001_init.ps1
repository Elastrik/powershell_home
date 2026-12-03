@{
    Version = 1
    Name    = 'init'
    Up      = {
        param([SailorDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS sailor_meta (key TEXT PRIMARY KEY, value TEXT);") | Out-Null
        return $db.db.TableExists('sailor_meta')
    }
}
