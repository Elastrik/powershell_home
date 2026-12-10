# Marchand de run (run_shop), monnaie : octets
class RunShop {
    [long] $RunId

    RunShop([long] $runId) {
        $this.RunId = $runId
    }

    # 4 a 6 items tires selon rarete et minDepth, plus toujours 1 potion
    [void] Generate([long] $floorId, [int] $depth, [DungeRng] $rng) {
        $catalog = [DungeCatalog]::GetInstance()
        $always = [DungeSettings]::Get('shop_always')
        $stock = [ordered]@{ $always = 1 }
        $count = $rng.NextInt([DungeSettings]::Int('shop_min'), [DungeSettings]::Int('shop_max'))
        for ($i = 0; $i -lt $count; $i++) {
            $key = [string][RunInventory]::RandomItem($depth, $rng, 1, $false)['key']
            if ($stock.Contains($key)) { $stock[$key] = $stock[$key] + 1 } else { $stock[$key] = 1 }
        }
        $db = [DungeDb]::GetInstance()
        foreach ($key in $stock.Keys) {
            $db.Query('INSERT INTO run_shop (run_id,floor_id,item_key,price,qty) VALUES (@r,@f,@k,@p,@q)',
                @{ r = $this.RunId; f = $floorId; k = $key; p = [int]$catalog.Item($key)['price']; q = $stock[$key] }) | Out-Null
        }
    }

    [bool] IsPresent([long] $floorId) {
        return [int][DungeDb]::GetInstance().Scalar('SELECT COUNT(*) FROM run_shop WHERE run_id=@r AND floor_id=@f', @{ r = $this.RunId; f = $floorId }) -gt 0
    }

    [object[]] Stock([long] $floorId) {
        return @([DungeDb]::GetInstance().Query('SELECT item_key, price, qty FROM run_shop WHERE run_id=@r AND floor_id=@f AND qty > 0 ORDER BY rowid', @{ r = $this.RunId; f = $floorId }))
    }

    # le marchand disparait quand on quitte son etage
    [void] Close() {
        [DungeDb]::GetInstance().Query('DELETE FROM run_shop WHERE run_id=@r', @{ r = $this.RunId }) | Out-Null
    }

    # debit des octets, stock et inventaire dans une seule transaction ; renvoie '' ou le motif du refus
    [string] Buy([long] $floorId, [string] $itemKey) {
        $db = [DungeDb]::GetInstance()
        $p = @{ r = $this.RunId; f = $floorId; k = $itemKey }
        $row = $db.Query('SELECT price, qty FROM run_shop WHERE run_id=@r AND floor_id=@f AND item_key=@k AND qty > 0', $p) | Select-Object -First 1
        if ($null -eq $row) { return 'Article épuisé.' }
        $octets = [int]$db.Scalar('SELECT octets FROM run_player WHERE run_id=@r', @{ r = $this.RunId })
        if ($octets -lt [int]$row.price) { return "Pas assez d'octets." }
        $self = $this
        $price = [int]$row.price
        $db.InTx({
                $d = [DungeDb]::GetInstance()
                $d.Query('UPDATE run_player SET octets = octets - @c WHERE run_id=@r', @{ r = $self.RunId; c = $price }) | Out-Null
                $d.Query('UPDATE run_shop SET qty = qty - 1 WHERE run_id=@r AND floor_id=@f AND item_key=@k', $p) | Out-Null
                [RunInventory]::new($self.RunId).Add($itemKey, 1)
            }.GetNewClosure())
        return ''
    }
}
