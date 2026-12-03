@{
    Version = 5
    Name    = 'merchant'
    Up      = {
        param([SailorDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS merchant_stock (item_name TEXT PRIMARY KEY REFERENCES item(name), qty_available INTEGER NOT NULL DEFAULT 0, qty_sold INTEGER NOT NULL DEFAULT 0);") | Out-Null
        $db.Query("INSERT OR IGNORE INTO merchant_stock (item_name, qty_available, qty_sold) SELECT name, seed_quantity, 0 FROM item WHERE sort_order < 9999") | Out-Null

        $f = Join-Path $global:persistent_data 'merchant.json'
        $imported = $false
        $expected = [System.Collections.Generic.List[object]]::new()
        $prop = {
            param($o, $n, $d)
            if ($null -eq $o) { return $d }
            $pp = $o.PSObject.Properties[$n]
            if ($pp -and $null -ne $pp.Value) { return $pp.Value }
            return $d
        }
        if ((Test-Path -LiteralPath $f) -and ($null -eq $db.GetMeta('legacy.merchant'))) {
            $imported = $true
            $d = Get-Content -LiteralPath $f -Raw -Encoding utf8 | ConvertFrom-Json
            foreach ($section in @(
                    @{ prop = 'ItemsAvailable'; col = 'qty_available'; sql = 'INSERT INTO merchant_stock (item_name,qty_available,qty_sold) VALUES (@n,@q,0) ON CONFLICT(item_name) DO UPDATE SET qty_available=excluded.qty_available' },
                    @{ prop = 'ItemsSold'; col = 'qty_sold'; sql = 'INSERT INTO merchant_stock (item_name,qty_available,qty_sold) VALUES (@n,0,@q) ON CONFLICT(item_name) DO UPDATE SET qty_sold=excluded.qty_sold' }
                )) {
                foreach ($it in @(& $prop $d $section.prop @())) {
                    $n = [string](& $prop $it 'name' '')
                    $q = [int](& $prop $it 'quantity' 1)
                    if ([int]$db.Scalar('SELECT COUNT(*) FROM item WHERE name=@n', @{ n = $n }) -eq 0) {
                        [SailorDb]::SeedItems($db, @(@{
                                    name        = $n
                                    description = (& $prop $it 'description' $null)
                                    category    = (& $prop $it 'category' $null)
                                    price       = [int](& $prop $it 'price' 0)
                                    Metadata    = (& $prop $it 'Metadata' $null)
                                    quantity    = 1
                                }), 9999) | Out-Null
                    }
                    $db.Query($section.sql, @{ n = $n; q = $q }) | Out-Null
                    $expected.Add(@{ n = $n; col = $section.col; q = $q })
                }
            }
            # Item vendu absent d'ItemsAvailable : épuisé chez le marchand (qty_available = 0),
            # même s'il a été pré-seedé depuis le catalogue (ligne INSERT OR IGNORE ci-dessus)
            $availNames = @(@(& $prop $d 'ItemsAvailable' @()) | ForEach-Object { [string](& $prop $_ 'name' '') })
            foreach ($it in @(& $prop $d 'ItemsSold' @())) {
                $n = [string](& $prop $it 'name' '')
                if ($availNames -notcontains $n) {
                    $db.Query('UPDATE merchant_stock SET qty_available=0 WHERE item_name=@n', @{ n = $n }) | Out-Null
                    $expected.Add(@{ n = $n; col = 'qty_available'; q = 0 })
                }
            }
            $db.SetMeta('legacy.merchant', [SailorDb]::Now()) | Out-Null
        }

        if ($imported) {
            foreach ($e in $expected) {
                $v = $db.Scalar("SELECT $($e.col) FROM merchant_stock WHERE item_name=@n", @{ n = $e.n })
                if ($null -eq $v -or [long]$v -ne [long]$e.q) { return $false }
            }
            return $true
        }
        $cs = [long]$db.Scalar('SELECT COUNT(*) FROM merchant_stock')
        $ci = [long]$db.Scalar('SELECT COUNT(*) FROM item WHERE sort_order < 9999')
        return ($cs -ge $ci)
    }
    PostCommit = {
        param($db)
        [SailorDb]::RenameLegacy((Join-Path $global:persistent_data 'merchant.json')) | Out-Null
    }
}
