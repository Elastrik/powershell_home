@{
    Version = 10
    Name    = 'catalog_briseroc'
    Up      = {
        param([SailorDb]$db)
        # 1. effet d'abord
        $db.Query("INSERT OR IGNORE INTO item_effect (key,app,label,format,kind,base,max,requires) VALUES (@key,@app,@label,@format,@kind,@base,@max,@requires)", @{
            key = 'CanBreakReefs'; app = 'sailor'; label = 'Briseroc'
            format = 'Détecte et brise les récifs (dossiers vides)'; kind = 'flag'
            base = [DBNull]::Value; max = [DBNull]::Value; requires = [DBNull]::Value
        }) | Out-Null
        # 2. item
        $sortStart = [int]$db.Scalar('SELECT COALESCE(MAX(sort_order),0) FROM item WHERE sort_order < 9999') + 1
        [SailorDb]::SeedItems($db, @(@{
            name        = 'Briseroc'
            description = 'Détecte les récifs (dossiers vides) en navigation et les brise contre une prime'
            price       = 1000
            quantity    = 1
            category    = 'dock'
            Metadata    = @{ CanBreakReefs = $true }
        }), $sortStart) | Out-Null
        # 3. stock marchand
        $db.Query("INSERT OR IGNORE INTO merchant_stock (item_name, qty_available, qty_sold) SELECT name, seed_quantity, 0 FROM item WHERE name IN ('Briseroc')") | Out-Null
        # 4. verification
        return (([int]$db.Scalar("SELECT COUNT(*) FROM item_effect WHERE key='CanBreakReefs'") -eq 1) -and
                ([int]$db.Scalar("SELECT COUNT(*) FROM item WHERE name='Briseroc'") -eq 1) -and
                ([int]$db.Scalar("SELECT COUNT(*) FROM merchant_stock WHERE item_name='Briseroc'") -eq 1))
    }
}
