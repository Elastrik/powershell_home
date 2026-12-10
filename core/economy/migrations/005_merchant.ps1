@{
    Version = 5
    Name    = 'merchant'
    Up      = {
        param([EconomyDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS merchant_stock (item_name TEXT PRIMARY KEY REFERENCES item(name), qty_available INTEGER NOT NULL DEFAULT 0, qty_sold INTEGER NOT NULL DEFAULT 0);") | Out-Null
        return $db.db.TableExists('merchant_stock')
    }
}