@{
    Version = 4
    Name    = 'bag'
    Up      = {
        param([SailorDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS bag_item (item_name TEXT PRIMARY KEY REFERENCES item(name), quantity INTEGER NOT NULL CHECK (quantity > 0), acquired_at TEXT);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS bag_state (id INTEGER PRIMARY KEY CHECK (id = 1), max_capacity INTEGER NOT NULL DEFAULT 0, total_acquired INTEGER NOT NULL DEFAULT 0, last_modified TEXT);") | Out-Null

        $f = Join-Path $global:persistent_data 'bag.json'
        $imported = $false
        $expN = 0
        $expQ = 0
        $prop = {
            param($o, $n, $d)
            if ($null -eq $o) { return $d }
            $pp = $o.PSObject.Properties[$n]
            if ($pp -and $null -ne $pp.Value) { return $pp.Value }
            return $d
        }
        if ((Test-Path -LiteralPath $f) -and ($null -eq $db.GetMeta('legacy.bag'))) {
            $imported = $true
            $d = Get-Content -LiteralPath $f -Raw -Encoding utf8 | ConvertFrom-Json
            $now = [SailorDb]::Now()
            foreach ($it in @(& $prop $d 'items' @())) {
                $n = [string](& $prop $it 'name' '')
                $q = [int](& $prop $it 'quantity' 1)
                if ($q -lt 1) { $q = 1 }
                if ([int]$db.Scalar('SELECT COUNT(*) FROM item WHERE name=@n', @{ n = $n }) -eq 0) {
                    [SailorDb]::SeedItems($db, @(@{
                                name        = $n
                                description = (& $prop $it 'description' $null)
                                category    = (& $prop $it 'category' $null)
                                price       = [int](& $prop $it 'price' 0)
                                Metadata    = (& $prop $it 'metadata' $null)
                                quantity    = 1
                            }), 9999) | Out-Null
                }
                $db.Query("INSERT INTO bag_item (item_name,quantity,acquired_at) VALUES (@n,@q,@now)", @{ n = $n; q = $q; now = $now }) | Out-Null
                $expN++
                $expQ += $q
            }
            $st = & $prop $d 'stats' $null
            # ConvertFrom-Json (PS7) transforme les dates ISO en [DateTime] : on les remet en ISO 8601 UTC
            $lm = & $prop $st 'lastModified' $now
            if ($lm -is [DateTime]) { $lm = $lm.ToUniversalTime().ToString('o') }
            $db.Query("INSERT OR REPLACE INTO bag_state (id,max_capacity,total_acquired,last_modified) VALUES (1,@m,@t,@l)", @{
                    m = [int](& $prop $d 'maxCapacity' 0)
                    t = [int](& $prop $st 'totalAcquired' 0)
                    l = [string]$lm
                }) | Out-Null
            $db.SetMeta('legacy.bag', [SailorDb]::Now()) | Out-Null
        }
        if ([int]$db.Scalar('SELECT COUNT(*) FROM bag_state') -eq 0) {
            $db.Query("INSERT INTO bag_state (id,max_capacity,total_acquired,last_modified) VALUES (1,0,0,@now)", @{ now = [SailorDb]::Now() }) | Out-Null
        }

        if ($imported) {
            $cn = [long]$db.Scalar('SELECT COUNT(*) FROM bag_item')
            $sq = $db.Scalar('SELECT SUM(quantity) FROM bag_item')
            if ($null -eq $sq) { $sq = 0 }
            return (($cn -eq [long]$expN) -and ([long]$sq -eq [long]$expQ))
        }
        return ([int]$db.Scalar('SELECT COUNT(*) FROM bag_state WHERE id=1') -eq 1)
    }
    PostCommit = {
        param($db)
        [SailorDb]::RenameLegacy((Join-Path $global:persistent_data 'bag.json')) | Out-Null
    }
}
