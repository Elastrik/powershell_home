

class ItemEffects {
    static [Hashtable] $cache = $null

    static [Hashtable] Load() {
        if ($null -eq [ItemEffects]::cache) {
            $effects = @{}
            try {
                $sdb = [EconomyDb]::GetInstance()
                $rows = $sdb.Query('SELECT key, app, label, format, short, kind, base, max, requires FROM item_effect')
                # Erreur SQL avalée par DataBaseManager (hors transaction) : ne pas mettre en cache un résultat vide
                if ($sdb.db.LastError) { throw $sdb.db.LastError }
                foreach ($r in $rows) {
                    $h = @{
                        app    = [string]$r.app
                        label  = [string]$r.label
                        format = [string]$r.format
                        kind   = [string]$r.kind
                    }
                    $v = $r.base
                    if ($null -ne $v -and $v -isnot [DBNull]) { $h["base"] = [int]$v }
                    $v = $r.max
                    if ($null -ne $v -and $v -isnot [DBNull]) { $h["max"] = [int]$v }
                    $v = $r.short
                    if ($null -ne $v -and $v -isnot [DBNull]) { $h["short"] = [string]$v }
                    $v = $r.requires
                    if ($null -ne $v -and $v -isnot [DBNull]) { $h["requires"] = [string]$v }
                    $effects[[string]$r.key] = $h
                }
            }
            catch {
                Write-Host "⚠ Erreur lors du chargement des effets: $_" -ForegroundColor Red
                return @{}
            }
            [ItemEffects]::cache = $effects
        }
        return [ItemEffects]::cache
    }

    static [void] Reset() {
        [ItemEffects]::cache = $null
    }

    static [Hashtable] Get([string] $key) {
        $effects = [ItemEffects]::Load()
        if ($effects.ContainsKey($key)) { return [Hashtable] $effects[$key] }
        return $null
    }

    static [string] Describe([string] $key, $value, [int] $qty) {
        $e = [ItemEffects]::Get($key)
        if ($null -eq $e) { return "${key} : $value" }

        $label = [string] $e["label"]
        $format = [string] $e["format"]
        switch ([string] $e["kind"]) {
            "modifier" {
                $total = [int] $value * $qty
                if ($e.ContainsKey("max")) { $total = [Math]::Min($total, [int] $e["max"]) }
                return "$label : $($format -f $total)"
            }
            "flag" { return "$label : $format" }
            "data" { return "$label : $value" }
        }
        return "${key} : $value"
    }

    static [string] Short([Item] $item) {
        $parts = @()
        foreach ($entry in $item.Metadata.GetEnumerator()) {
            $e = [ItemEffects]::Get([string] $entry.Key)
            if ($null -eq $e) { continue }
            switch ([string] $e["kind"]) {
                "modifier" {
                    $v = [int] $entry.Value
                    if ($e.ContainsKey("max")) { $v = [Math]::Min($v, [int] $e["max"]) }
                    if ($e.ContainsKey("short")) { $parts += ([string] $e["short"]) -f $v }
                    else { $parts += "$(([string] $e["format"]) -f $v) $(([string] $e["label"]).ToLower())" }
                }
                "flag" { $parts += [string] $e["label"] }
            }
        }
        return ($parts -join ", ")
    }

    static [string[]] DescribeItem([Item] $item, [int] $qty) {
        $lines = @()
        foreach ($entry in $item.Metadata.GetEnumerator()) {
            $lines += [ItemEffects]::Describe([string] $entry.Key, $entry.Value, $qty)
        }
        return $lines
    }
}
class Item {
    [string] $name
    [string] $description
    [int] $price
    [int] $quantity
    [String]   $category
    [Hashtable] $Metadata
    [int] $rarity = 0   # 0 = aucune, 1 a 4 (economy_rarity_colors)

    # Couleur d'un niveau de rarete ; $fallback pour 0 ou un niveau inconnu
    static [string] RarityColor([int] $level, [string] $fallback) {
        $c = $global:economy_rarity_colors[$level]
        if ($c) { return [string]$c }
        return $fallback
    }

    Item([string] $name, [string] $description, [String] $category, [int] $price, [Hashtable] $metadata) {
        $this.name = $name
        $this.description = $description
        $this.price = $price
        $this.quantity = 1
        $this.Metadata = $metadata
        $this.category = $category
    }

    Item([string] $name, [string] $description, [String] $category, [int] $price, [int] $quantity, [Hashtable] $metadata) {
        $this.name = $name
        $this.description = $description
        $this.price = $price
        $this.quantity = $quantity
        $this.Metadata = $metadata
        $this.category = $category

    }

    [bool] IsAvailable() {
        return $this.quantity -gt 0
    }
    [bool] isAffordable() {
        $account = 0 
        $account = [Wallet]::getInstance().valeur

        return $account -ge $this.price
    }


}


class Bag {
    [System.Collections.Generic.List[Item]] $items
    [int] $maxCapacity
    [Hashtable] $stats

    static [Bag] GetInstance() {
        if ($null -eq $global:economy_bag) {
            $global:economy_bag = [Bag]::new()
        }
        return $global:economy_bag
    }

    Bag() {
        $this.items = [System.Collections.Generic.List[Item]]::new()
        $this.maxCapacity = 0  # 0 = illimité
        $this.stats = @{
            totalAcquired = 0
            lastModified  = [EconomyDb]::Now()
        }
        $this.Load()
    }

    [void] Load() {
        try {
            $db = [EconomyDb]::GetInstance()
            $list = [System.Collections.Generic.List[Item]]::new()
            $rows = $db.Query("SELECT b.quantity AS qty, i.name, i.description, i.category, i.price, i.metadata, i.rarity FROM bag_item b JOIN item i ON i.name = b.item_name ORDER BY b.rowid")
            foreach ($r in $rows) {
                $desc = if ($null -eq $r.description -or $r.description -is [DBNull]) { '' } else { [string]$r.description }
                $cat = if ($null -eq $r.category -or $r.category -is [DBNull]) { '' } else { [string]$r.category }
                $md = [hashtable]([EconomyDb]::FromJson([string]$r.metadata))
                $it = [Item]::new([string]$r.name, $desc, $cat, [int]$r.price, [int]$r.qty, $md)
                $it.rarity = [int]$r.rarity
                $list.Add($it)
            }
            $this.items = $list

            $st = @($db.Query("SELECT max_capacity, total_acquired, last_modified FROM bag_state WHERE id=1"))
            if ($st.Count -gt 0) {
                $this.maxCapacity = [int]$st[0].max_capacity
                $this.stats.totalAcquired = [int]$st[0].total_acquired
                if ($null -ne $st[0].last_modified -and $st[0].last_modified -isnot [DBNull]) {
                    $this.stats.lastModified = [string]$st[0].last_modified
                }
            }
        }
        catch {
            Write-Host "⚠ Erreur lors du chargement du sac: $_" -ForegroundColor Red
        }
    }

    [void] AddItem([Item] $item) {
        $existingItem = $this.items | Where-Object { $_.name -eq $item.name }
        $isNew = -not $existingItem
        $nm = if ($existingItem) { [string]$existingItem.name } else { [string]$item.name }
        $db = [EconomyDb]::GetInstance()
        $now = [EconomyDb]::Now()

        $body = {
            if ([int]$db.Scalar('SELECT COUNT(*) FROM item WHERE name=@n', @{ n = $nm }) -eq 0) {
                [EconomyDb]::SeedItems($db, @($item), 9999) | Out-Null
            }
            $db.Query("INSERT OR IGNORE INTO bag_state (id,max_capacity,total_acquired,last_modified) VALUES (1,0,0,@now)", @{ now = $now }) | Out-Null
            $db.Query("INSERT INTO bag_item (item_name,quantity,acquired_at) VALUES (@n,1,@now) ON CONFLICT(item_name) DO UPDATE SET quantity=quantity+1", @{ n = $nm; now = $now }) | Out-Null
            if ($isNew) {
                $db.Query("UPDATE bag_state SET last_modified=@now, total_acquired=total_acquired+1", @{ now = $now }) | Out-Null
            }
            else {
                $db.Query("UPDATE bag_state SET last_modified=@now", @{ now = $now }) | Out-Null
            }
        }.GetNewClosure()
        $db.InTx($body)

        if ($existingItem) {
            $existingItem.quantity += 1
        }
        else {
            $newItem = [Item]::New($item.name, $item.description, $item.category, $item.price, 1, $item.Metadata)
            $newItem.rarity = $item.rarity
            $this.items.Add($newItem)
            $this.stats.totalAcquired++
        }
        $this.stats.lastModified = $now
    }

    [void] RemoveItem([string] $itemName) {
        $this.RemoveItem($itemName, 1)
    }

    [void] RemoveItem([string] $itemName, [int] $quantity) {
        if ($quantity -le 0) {
            Write-Host "✗ Quantité invalide : $quantity" -ForegroundColor Red
            return
        }
        $item = $this.items | Where-Object { $_.name -eq $itemName }

        if ($null -eq $item) {
            Write-Host "✗ Item '$itemName' non trouvé" -ForegroundColor Red
            return
        }

        $nm = [string]$item.name
        $removeAll = ($item.quantity -le $quantity)
        $q = $quantity
        $db = [EconomyDb]::GetInstance()
        $now = [EconomyDb]::Now()

        $body = {
            if ($removeAll) {
                $db.Query("DELETE FROM bag_item WHERE item_name=@n", @{ n = $nm }) | Out-Null
            }
            else {
                $db.Query("UPDATE bag_item SET quantity=quantity-@q WHERE item_name=@n", @{ n = $nm; q = $q }) | Out-Null
            }
            $db.Query("UPDATE bag_state SET last_modified=@now", @{ now = $now }) | Out-Null
        }.GetNewClosure()
        $db.InTx($body)

        if ($removeAll) {
            $kept = [System.Collections.Generic.List[Item]]::new()
            foreach ($i in $this.items) {
                if ($i.name -ne $itemName) { $kept.Add($i) }
            }
            $this.items = $kept
            Write-Host "✓ $($itemName) retiré de l'inventaire" -ForegroundColor Green
        }
        else {
            $item.quantity -= $quantity
            Write-Host "✓ $($itemName) x$quantity retiré (reste: x$($item.quantity))" -ForegroundColor Green
        }
        $this.stats.lastModified = $now
    }

    [Item] GetItem([string] $itemName) {
        return $this.items | Where-Object { $_.name -eq $itemName }
    }

    [Item[]] ListItems() {
        return $this.items
    }

    [int] GetItemCount() {
        $total = 0
        $this.items | ForEach-Object { $total += $_.quantity }
        return $total
    }

    [bool] IsFull() {
        if ($this.maxCapacity -eq 0) {
            return $false  # Illimité
        }
        return $this.GetItemCount() -ge $this.maxCapacity
    }
    [bool] HasFlag([string] $key) {
        foreach ($i in $this.items) {
            if ($i.quantity -gt 0 -and $i.Metadata.ContainsKey($key) -and ([string] $i.Metadata[$key] -eq 'true')) {
                return $true
            }
        }
        return $false
    }

    [int] GetModifier([string] $key) {
        $total = 0
        foreach ($i in $this.items) {
            if ($i.Metadata.ContainsKey($key)) {
                $total += [int] $i.Metadata[$key] * $i.quantity
            }
        }
        $e = [ItemEffects]::Get($key)
        if ($null -ne $e -and $e.ContainsKey("max")) {
            $total = [Math]::Min($total, [int] $e["max"])
        }
        return $total
    }

    [string] GetData([string] $key) {
        foreach ($i in $this.items) {
            if ($i.Metadata.ContainsKey($key)) {
                return [string] $i.Metadata[$key]
            }
        }
        return $null
    }

    [Hashtable[]] GetActiveEffects([string] $app) {
        $result = @()
        $all = [ItemEffects]::Load()
        foreach ($key in ($all.Keys | Sort-Object)) {
            $e = [Hashtable] $all[$key]
            if ([string] $e["app"] -ne $app) { continue }
            $label = [string] $e["label"]
            $kind = [string] $e["kind"]
            $total = $null
            $text = ""
            if ($kind -eq "flag") {
                if (-not $this.HasFlag($key)) { continue }
                $total = $true
                $text = "$label : actif"
            }
            elseif ($kind -eq "modifier") {
                $mod = $this.GetModifier($key)
                if ($mod -le 0) { continue }
                $total = $mod
                if ($e.ContainsKey("base")) {
                    $base = [int] $e["base"]
                    $text = "$label : $base + $mod = $($base + $mod)"
                }
                else {
                    $text = "$label : $(([string] $e["format"]) -f $mod)"
                }
            }
            else { continue }
            $active = $true
            if ($e.ContainsKey("requires") -and -not $this.HasFlag([string] $e["requires"])) { $active = $false }
            $result += @{ key = $key; label = $label; kind = $kind; total = $total; text = $text; active = $active }
        }
        return $result
    }

}


# Set-Alias bd Bag
