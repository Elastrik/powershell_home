# Inventaire (run_inventory) et equipement (run_equipment) d'un run
class RunInventory {
    [long] $RunId

    RunInventory([long] $runId) {
        $this.RunId = $runId
    }

    # lignes @{ Key; Qty; Item } dans l'ordre du catalogue
    [object[]] List() {
        $catalog = [DungeCatalog]::GetInstance()
        $qty = @{}
        foreach ($r in [DungeDb]::GetInstance().Query('SELECT item_key, qty FROM run_inventory WHERE run_id=@r AND qty > 0', @{ r = $this.RunId })) {
            $qty[[string]$r.item_key] = [int]$r.qty
        }
        return @(foreach ($item in $catalog.ItemList) {
                if ($qty.ContainsKey($item['key'])) { @{ Key = $item['key']; Qty = $qty[$item['key']]; Item = $item } }
            })
    }

    [int] Quantity([string] $key) {
        return [int][DungeDb]::GetInstance().Scalar('SELECT qty FROM run_inventory WHERE run_id=@r AND item_key=@k', @{ r = $this.RunId; k = $key })
    }

    [void] Add([string] $key, [int] $qty) {
        [DungeDb]::GetInstance().Query('INSERT INTO run_inventory (run_id,item_key,qty) VALUES (@r,@k,@q) ON CONFLICT(run_id,item_key) DO UPDATE SET qty = qty + excluded.qty',
            @{ r = $this.RunId; k = $key; q = $qty }) | Out-Null
    }

    [bool] Remove([string] $key) {
        if ($this.Quantity($key) -lt 1) { return $false }
        $db = [DungeDb]::GetInstance()
        $p = @{ r = $this.RunId; k = $key }
        $db.Query('UPDATE run_inventory SET qty = qty - 1 WHERE run_id=@r AND item_key=@k', $p) | Out-Null
        $db.Query('DELETE FROM run_inventory WHERE run_id=@r AND item_key=@k AND qty <= 0', $p) | Out-Null
        return $true
    }

    # slot -> item du catalogue
    [hashtable] Equipped() {
        $catalog = [DungeCatalog]::GetInstance()
        $slots = @{}
        foreach ($r in [DungeDb]::GetInstance().Query('SELECT slot, item_key FROM run_equipment WHERE run_id=@r', @{ r = $this.RunId })) {
            $item = $catalog.Item([string]$r.item_key)
            if ($item) { $slots[[string]$r.slot] = $item }
        }
        return $slots
    }

    # Equipe l'item ; l'ancien retourne dans l'inventaire
    [bool] Equip([string] $key) {
        $item = [DungeCatalog]::GetInstance().Item($key)
        if ($null -eq $item -or $item['slot'] -eq 'consumable' -or $this.Quantity($key) -lt 1) { return $false }
        $self = $this
        [DungeDb]::GetInstance().InTx({
                $db = [DungeDb]::GetInstance()
                $old = $db.Scalar('SELECT item_key FROM run_equipment WHERE run_id=@r AND slot=@s', @{ r = $self.RunId; s = $item['slot'] })
                $self.Remove($key) | Out-Null
                if ($old) { $self.Add([string]$old, 1) }
                $db.Query('INSERT INTO run_equipment (run_id,slot,item_key) VALUES (@r,@s,@k) ON CONFLICT(run_id,slot) DO UPDATE SET item_key=excluded.item_key',
                    @{ r = $self.RunId; s = $item['slot']; k = $key }) | Out-Null
            }.GetNewClosure())
        return $true
    }

    # Tirage pondere par rarete et profondeur
    static [hashtable] RandomItem([int] $depth, [DungeRng] $rng, [int] $minRarity, [bool] $equipmentOnly) {
        $catalog = [DungeCatalog]::GetInstance()
        $pool = @($catalog.ItemList | Where-Object {
                $_['rarity'] -ge $minRarity -and (-not $equipmentOnly -or $_['slot'] -ne 'consumable')
            })
        $inDepth = @($pool | Where-Object { $_['minDepth'] -le $depth })
        # profondeur trop faible pour la rarete demandee : on ignore minDepth
        if ($inDepth.Count -gt 0) { $pool = $inDepth }
        $weights = [double[]]@(foreach ($i in $pool) {
                $base = [double]$catalog.Loot['rarityWeights']["$($i['rarity'])"]
                $base * (1 + $depth * [double]$catalog.Loot['depthBonus'] * ($i['rarity'] - 1))
            })
        return $pool[$rng.Weighted($weights)]
    }
}
