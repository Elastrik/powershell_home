@{
    Version = 11
    Name    = 'fleet_items'
    Up      = {
        param([SailorDb]$db)
        # 1. tables
        $db.Query("CREATE TABLE IF NOT EXISTS fleet_item (
            code TEXT PRIMARY KEY,
            boat_type TEXT NOT NULL CHECK (boat_type IN ('fisher','cargo')),
            name TEXT NOT NULL,
            description TEXT,
            price INTEGER NOT NULL,
            metadata TEXT NOT NULL DEFAULT '{}',
            seed_quantity INTEGER NOT NULL DEFAULT 1,
            sort_order INTEGER NOT NULL DEFAULT 0
        )") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS fleet_boat_item (
            boat_id INTEGER NOT NULL REFERENCES fleet_boat(id) ON DELETE CASCADE,
            item_code TEXT NOT NULL REFERENCES fleet_item(code),
            qty_available INTEGER NOT NULL,
            qty_owned INTEGER NOT NULL DEFAULT 0,
            spent INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (boat_id, item_code)
        )") | Out-Null

        # 2. effets
        $effects = @(
            @{ key = 'FleetCapacity';   label = 'Capacité';        format = '+{0} fichier(s)' }
            @{ key = 'FleetSpeed';      label = 'Vitesse';         format = '+{0} segment(s)/tick' }
            @{ key = 'FleetValueBonus'; label = 'Bonus de valeur'; format = '+{0} %' }
        )
        foreach ($e in $effects) {
            $db.Query("INSERT OR IGNORE INTO item_effect (key,app,label,format,kind,base,max,requires) VALUES (@key,@app,@label,@format,@kind,@base,@max,@requires)", @{
                key = $e.key; app = 'fleet'; label = $e.label; format = $e.format; kind = 'modifier'
                base = [DBNull]::Value; max = [DBNull]::Value; requires = [DBNull]::Value
            }) | Out-Null
        }

        # 3. catalogue
        $file = $global:sailor_catalog_path
        if (-not (Test-Path -LiteralPath $file)) { return $false }
        $cat = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
        $entries = @($cat.FleetItems)
        foreach ($it in $entries) {
            $db.Query("INSERT OR IGNORE INTO fleet_item (code,boat_type,name,description,price,metadata,seed_quantity,sort_order) VALUES (@code,@type,@name,@desc,@price,@meta,@qty,@sort)", @{
                code = [string]$it.code; type = [string]$it.boat_type; name = [string]$it.name
                desc = [string]$it.description; price = [int]$it.price
                meta = (ConvertTo-Json -Compress -InputObject $it.Metadata)
                qty = [int]$it.quantity; sort = [int]$it.sort_order
            }) | Out-Null
        }

        # 4. verification
        return (([int]$db.Scalar("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name IN ('fleet_item','fleet_boat_item')") -eq 2) -and
                ([int]$db.Scalar('SELECT COUNT(*) FROM fleet_item') -eq $entries.Count) -and
                ([int]$db.Scalar("SELECT COUNT(*) FROM item_effect WHERE key IN ('FleetCapacity','FleetSpeed','FleetValueBonus')") -eq 3))
    }
}
