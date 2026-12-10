@{
    Version = 6
    Name    = 'import_sailor'
    Up      = {
        param([EconomyDb]$db)

        # Reprise unique des donnees de l'ancienne base (wallet, sac, marchand, catalogue).
        # Lecture via une 2e instance DataBaseManager : ATTACH est interdit en transaction.
        $src = Join-Path $global:persistent_data 'database/sailor.sqlite'
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { return $true }
        if ($null -ne $db.GetMeta('legacy.sailor')) { return $true }

        # ordre impose par les cles etrangeres ; mode = verbe d'insertion
        $tables = @(
            @{ T = 'item_effect';      Mode = 'OR IGNORE';  Cols = @('key', 'app', 'label', 'format', 'kind', 'base', 'max', 'requires') }
            @{ T = 'item';             Mode = 'OR IGNORE';  Cols = @('name', 'description', 'price', 'category', 'metadata', 'seed_quantity', 'sort_order') }
            @{ T = 'wallet';           Mode = 'OR REPLACE'; Cols = @('id', 'valeur') }
            @{ T = 'wallet_metadata';  Mode = 'OR REPLACE'; Cols = @('key', 'value') }
            @{ T = 'bag_item';         Mode = 'OR IGNORE';  Cols = @('item_name', 'quantity', 'acquired_at') }
            @{ T = 'bag_state';        Mode = 'OR REPLACE'; Cols = @('id', 'max_capacity', 'total_acquired', 'last_modified') }
            @{ T = 'merchant_stock';   Mode = 'OR IGNORE';  Cols = @('item_name', 'qty_available', 'qty_sold') }
        )

        $sdb = [DataBaseManager]::new($src, $false)
        $expected = @{}
        try {
            $sdb.Connect()
            foreach ($t in $tables) {
                if (-not $sdb.TableExists($t.T)) { continue }
                $cols = $t.Cols -join ','
                # table source vide : Query renvoie $null, @($null).Count vaudrait 1 -> filtrer
                $rows = @($sdb.Query("SELECT $cols FROM $($t.T)") | Where-Object { $null -ne $_ })
                $names = ($t.Cols | ForEach-Object { "@$_" }) -join ','
                $sql = "INSERT $($t.Mode) INTO $($t.T) ($cols) VALUES ($names)"
                foreach ($r in $rows) {
                    $p = @{}
                    foreach ($c in $t.Cols) { $p[$c] = $r.$c }
                    $db.Query($sql, $p) | Out-Null
                }
                $expected[$t.T] = $rows.Count
            }
        }
        finally {
            $sdb.Disconnect()
        }

        # verification : la base cible contient au moins chaque ligne source (table vide a ce stade : egalite)
        foreach ($k in $expected.Keys) {
            $n = [int]$db.Scalar("SELECT COUNT(*) FROM $k")
            if ($n -lt $expected[$k]) { return $false }
        }
        $db.SetMeta('legacy.sailor', [EconomyDb]::Now()) | Out-Null
        return $true
    }
}
