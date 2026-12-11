@{
    Version = 8
    Name    = 'rarity'
    Up      = {
        param([EconomyDb]$db)
        $db.Query("ALTER TABLE item ADD COLUMN rarity INTEGER NOT NULL DEFAULT 0;") | Out-Null
        $cols = @($db.Query("PRAGMA table_info(item)") | Where-Object { $_.name -eq 'rarity' })
        return ($cols.Count -eq 1)
    }
}
