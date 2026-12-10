@{
    Version = 12
    Name    = 'fleet_sites'
    Up      = {
        param([SailorDb]$db)

        # 1. bateaux repris au port (cales conservees, aucun remboursement)
        $db.Query("UPDATE fleet_boat SET hold_value = hold_value + trip_value, hold_files = hold_files + trip_files, total_earned = total_earned + trip_value, trip_value = 0, trip_files = 0, cargo_payload = NULL, destination = NULL, distance_left = 0, location = home_port, state = 'idle', last_error = NULL, updated_at = @now", @{ now = [SailorDb]::Now() }) | Out-Null

        # 2. affectation : colonnes de fleet_boat
        $boatCols = @($db.Query('PRAGMA table_info(fleet_boat)') | ForEach-Object { [string]$_.name })
        if ($boatCols -notcontains 'site_id') { $db.Query('ALTER TABLE fleet_boat ADD COLUMN site_id INTEGER') | Out-Null }
        if ($boatCols -notcontains 'site_target') { $db.Query('ALTER TABLE fleet_boat ADD COLUMN site_target TEXT') | Out-Null }

        # 3. chantiers supprimes puis recrees (uniquement si l'ancienne table existe encore)
        $siteCols = @($db.Query('PRAGMA table_info(fleet_site)') | ForEach-Object { [string]$_.name })
        if ($siteCols -contains 'boat_id') {
            $db.Query('DROP TABLE IF EXISTS fleet_site') | Out-Null
            $siteCols = @()
        }
        if ($siteCols.Count -eq 0) {
            $db.Query("CREATE TABLE fleet_site (id INTEGER PRIMARY KEY, path TEXT NOT NULL, recursive INTEGER NOT NULL DEFAULT 0, break_reefs INTEGER NOT NULL DEFAULT 0, trips_done INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','suspended','done')), created_at TEXT NOT NULL, ended_at TEXT)") | Out-Null
        }
        $db.Query("CREATE UNIQUE INDEX IF NOT EXISTS ux_fleet_site_path ON fleet_site(path COLLATE NOCASE) WHERE status IN ('active','suspended')") | Out-Null

        # 4. journal conserve, sans rattachement aux anciens chantiers
        $db.Query('UPDATE fleet_log SET site_id = NULL WHERE site_id IS NOT NULL') | Out-Null

        # 5. evenement d'information (une seule fois)
        $msg = 'Chantiers réinitialisés : les bateaux sont rentrés au port, posez de nouveaux chantiers'
        if ($null -eq $db.Scalar('SELECT 1 FROM fleet_event WHERE message = @m', @{ m = $msg })) {
            $db.Query('INSERT INTO fleet_event (boat_id, at, level, message, read) VALUES (NULL, @a, @l, @m, 0)', @{ a = [SailorDb]::Now(); l = 'warn'; m = $msg }) | Out-Null
        }

        # 6. effet Briseroc de flotte
        $db.Query("INSERT OR IGNORE INTO item_effect (key,app,label,format,kind,base,max,requires) VALUES (@key,@app,@label,@format,@kind,@base,@max,@requires)", @{
            key = 'FleetBreakReefs'; app = 'fleet'; label = 'Briseroc'
            format = 'Brise les récifs (dossiers vides) du chantier'; kind = 'flag'
            base = [DBNull]::Value; max = [DBNull]::Value; requires = [DBNull]::Value
        }) | Out-Null

        # 7. catalogue des items de flotte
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

        # 8. verification
        $boatCols = @($db.Query('PRAGMA table_info(fleet_boat)') | ForEach-Object { [string]$_.name })
        $siteCols = @($db.Query('PRAGMA table_info(fleet_site)') | ForEach-Object { [string]$_.name })
        return (($boatCols -contains 'site_id') -and ($boatCols -contains 'site_target') -and
                ($siteCols -notcontains 'boat_id') -and ($siteCols -contains 'recursive') -and ($siteCols -contains 'break_reefs') -and
                ([int]$db.Scalar("SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name='ux_fleet_site_path'") -eq 1) -and
                ([int]$db.Scalar('SELECT COUNT(*) FROM fleet_boat WHERE site_id IS NOT NULL') -eq 0) -and
                ([int]$db.Scalar("SELECT COUNT(*) FROM item_effect WHERE key = 'FleetBreakReefs'") -eq 1) -and
                ([int]$db.Scalar('SELECT COUNT(*) FROM fleet_item') -eq $entries.Count))
    }
}
