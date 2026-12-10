@{
    Version = 4
    Name    = 'bag'
    Up      = {
        param([EconomyDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS bag_item (item_name TEXT PRIMARY KEY REFERENCES item(name), quantity INTEGER NOT NULL CHECK (quantity > 0), acquired_at TEXT);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS bag_state (id INTEGER PRIMARY KEY CHECK (id = 1), max_capacity INTEGER NOT NULL DEFAULT 0, total_acquired INTEGER NOT NULL DEFAULT 0, last_modified TEXT);") | Out-Null
        $db.Query("INSERT OR IGNORE INTO bag_state (id,max_capacity,total_acquired,last_modified) VALUES (1,0,0,@now)", @{ now = [EconomyDb]::Now() }) | Out-Null
        return ([int]$db.Scalar('SELECT COUNT(*) FROM bag_state WHERE id=1') -eq 1)
    }
}