@{
    Version = 9
    Name    = 'effect_short'
    Up      = {
        param([EconomyDb]$db)
        $db.Query("ALTER TABLE item_effect ADD COLUMN short TEXT;") | Out-Null
        $cols = @($db.Query("PRAGMA table_info(item_effect)") | Where-Object { $_.name -eq 'short' })
        return ($cols.Count -eq 1)
    }
}