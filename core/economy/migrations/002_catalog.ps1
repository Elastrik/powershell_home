@{
    Version = 2
    Name    = 'catalog'
    Up      = {
        param([EconomyDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS item_effect (key TEXT PRIMARY KEY, app TEXT NOT NULL, label TEXT NOT NULL, format TEXT NOT NULL, kind TEXT NOT NULL CHECK (kind IN ('flag','modifier','data')), base INTEGER, max INTEGER, requires TEXT);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS item (name TEXT PRIMARY KEY, description TEXT, price INTEGER NOT NULL DEFAULT 0, category TEXT, metadata TEXT NOT NULL DEFAULT '{}', seed_quantity INTEGER NOT NULL DEFAULT 1, sort_order INTEGER NOT NULL DEFAULT 0);") | Out-Null
        return ($db.db.TableExists('item_effect') -and $db.db.TableExists('item'))
    }
}