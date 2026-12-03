@{
    Version = 2
    Name    = 'catalog'
    Up      = {
        param([SailorDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS item_effect (key TEXT PRIMARY KEY, app TEXT NOT NULL, label TEXT NOT NULL, format TEXT NOT NULL, kind TEXT NOT NULL CHECK (kind IN ('flag','modifier','data')), base INTEGER, max INTEGER, requires TEXT);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS item (name TEXT PRIMARY KEY, description TEXT, price INTEGER NOT NULL DEFAULT 0, category TEXT, metadata TEXT NOT NULL DEFAULT '{}', seed_quantity INTEGER NOT NULL DEFAULT 1, sort_order INTEGER NOT NULL DEFAULT 0);") | Out-Null

        $f = Join-Path $global:sailor_db_module_path 'seed/catalog.json'
        if (-not (Test-Path -LiteralPath $f)) { return $false }
        $cat = Get-Content -LiteralPath $f -Raw -Encoding utf8 | ConvertFrom-Json

        $nbEffects = 0
        foreach ($p in $cat.Effects.PSObject.Properties) {
            $e = $p.Value
            $pb = $e.PSObject.Properties['base']
            $pm = $e.PSObject.Properties['max']
            $pr = $e.PSObject.Properties['requires']
            $db.Query("INSERT OR IGNORE INTO item_effect (key,app,label,format,kind,base,max,requires) VALUES (@key,@app,@label,@format,@kind,@base,@max,@requires)", @{
                key      = [string]$p.Name
                app      = [string]$e.app
                label    = [string]$e.label
                format   = [string]$e.format
                kind     = [string]$e.kind
                base     = $(if ($pb -and $null -ne $pb.Value) { [int]$pb.Value } else { [DBNull]::Value })
                max      = $(if ($pm -and $null -ne $pm.Value) { [int]$pm.Value } else { [DBNull]::Value })
                requires = $(if ($pr -and $null -ne $pr.Value) { [string]$pr.Value } else { [DBNull]::Value })
            }) | Out-Null
            $nbEffects++
        }

        [SailorDb]::SeedItems($db, @($cat.ItemsAvailable), 0) | Out-Null

        return (([int]$db.Scalar('SELECT COUNT(*) FROM item_effect') -eq $nbEffects) -and ([int]$db.Scalar('SELECT COUNT(*) FROM item') -eq @($cat.ItemsAvailable).Count))
    }
}
