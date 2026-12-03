

class ItemEffects {
    static [Hashtable] $cache = $null

    static [Hashtable] Load() {
        if ($null -eq [ItemEffects]::cache) {
            $effects = @{}
            try {
                $path = Join-Path $global:sailor_merchant_path "merchant.json"
                if (Test-Path $path) {
                    $data = Get-Content $path -Raw | ConvertFrom-Json -AsHashtable
                    if ($data -and $data.ContainsKey("Effects") -and $data["Effects"]) {
                        $effects = [Hashtable] $data["Effects"]
                    }
                }
            }
            catch {
                Write-Host "⚠ Erreur lors du chargement des effets: $_" -ForegroundColor Red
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
                    $parts += "$(([string] $e["format"]) -f $v) $(([string] $e["label"]).ToLower())"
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


class BagRenderer {
    [void] RenderHeader() {
        Write-Host ""
        Write-Host "╔═══════════════════════════════════════╗" -ForegroundColor Cyan
        Write-Host "║ ~ MON INVENTAIRE ~                    ║" -ForegroundColor Cyan
        Write-Host "╚═══════════════════════════════════════╝" -ForegroundColor Cyan
        Write-Host ""
    }

    [void] RenderItems([Item[]] $items) {
        if ($items.Count -eq 0) {
            Write-Host "  ▢ Votre sac est vide..." -ForegroundColor Gray
            Write-Host ""
            return
        }

        foreach ($item in $items) {
            $this.RenderItem($item)
        }
        Write-Host ""
    }

    [void] RenderItem([Item] $item) {
        $statusColor = if ($item.IsAvailable()) { "Yellow" } else { "DarkGray" }
        $statusText = if ($item.IsAvailable()) { "✓ $($item.name) (x$($item.quantity)) - $($item.price)$([Wallet]::GetInstance().devise)\" } else { "✗ $($item.name) - INDISPONIBLE" }
        
        Write-Host "  $statusText" -ForegroundColor $statusColor
        
        $descColor = if ($item.IsAvailable()) { "Gray" } else { "DarkGray" }
        Write-Host "    └─ $($item.description)" -ForegroundColor $descColor
        
        if ($item.metadata.Count -gt 0) {
            Write-Host "    └─ Effets :" -ForegroundColor $(if ($item.IsAvailable()) { "Magenta" } else { "DarkGray" })
            foreach ($line in [ItemEffects]::DescribeItem($item, $item.quantity)) {
                Write-Host "       • $line" -ForegroundColor $(if ($item.IsAvailable()) { "White" } else { "DarkGray" })
            }
        }
    }

    [void] RenderFooter([int] $totalItems, [int] $capacity) {
        Write-Host "╔═══════════════════════════════════════╗" -ForegroundColor Cyan
        if ($capacity -eq 0) {
            Write-Host "║ Total: $($totalItems) items (capacité illimitée)      " -ForegroundColor Cyan
        }
        else {
            $percentFull = [int]($totalItems / $capacity * 100)
            Write-Host "║ Total: $($totalItems)/$($capacity) items ($($percentFull)% plein)            " -ForegroundColor Cyan
        }
        Write-Host "╚═══════════════════════════════════════╝" -ForegroundColor Cyan
        Write-Host ""
    }

    [void] RenderBag([Bag] $bag) {
        $this.RenderHeader()
        $this.RenderItems($bag.items)
        $this.RenderFooter($bag.GetItemCount(), $bag.maxCapacity)
    }
}

class EquipmentRenderer {
    static [void] Render([string] $app) {
        $effects = [Bag]::GetInstance().GetActiveEffects($app)
        Write-Host ""
        Write-Host "╔═══════════════════════════════════════╗" -ForegroundColor Cyan
        Write-Host "║ ÉQUIPEMENT ACTIF                      ║" -ForegroundColor Cyan
        Write-Host "╚═══════════════════════════════════════╝" -ForegroundColor Cyan
        if ($effects.Count -eq 0) {
            Write-Host "  Aucun équipement — visitez le marchand" -ForegroundColor DarkGray
        }
        else {
            foreach ($fx in $effects) {
                if ($fx.active) {
                    Write-Host "  • $($fx.text)" -ForegroundColor White
                }
                else {
                    Write-Host "  • $($fx.text) (inactif : prérequis manquant)" -ForegroundColor DarkGray
                }
            }
        }
        Write-Host ""
    }
}
class Bag {
    [System.Collections.Generic.List[Item]] $items
    [int] $maxCapacity
    [string] $SavePath
    [Hashtable] $stats

    static [Bag] GetInstance() {
        # write-Host "[Bag] getting instance" -ForegroundColor Red
        if ($null -eq $global:sailor_bag) {
            $bag_prf_path = Join-Path $global:persistent_data "bag.json"
  
            # write-Host "[Bag] First init" -ForegroundColor Red
            $global:sailor_bag = [Bag]::New($bag_prf_path)
        }
        return $global:sailor_bag
    }

    Bag([string] $savePath) {
        $this.SavePath = $savePath
        $this.items = @()
        $this.maxCapacity = 0  # 0 = illimité
        $this.stats = @{
            totalAcquired = 0
            lastModified  = (Get-Date -AsUTC).ToString("o")
        }

        if (Test-Path $savePath) {
            $this.Load()
        }
    }

    [void] Load() {
        if (-not (Test-Path $this.SavePath)) {
            return
        }

        try {
            $data = Get-Content $this.SavePath | ConvertFrom-Json
            
            $this.items = @()
            if ($data.items) {
                $data.items | ForEach-Object {
                    $md = [Hashtable]::new()
                    if ($_.metadata) {
                        $_.metadata.PSObject.Properties | ForEach-Object {
                            $md[$_.Name] = $_.Value
                        }
                    }
                    $qty = if ($_.quantity) { $_.quantity } else { 1 }
                    $item = [Item]::new($_.name, $_.description, $_.category, $_.price, $qty, $md)
                    $this.items += $item
                }
            }

            $this.maxCapacity = if ($data.maxCapacity) { $data.maxCapacity } else { 0 }
            
            if ($data.stats) {
                if ($data.stats.totalAcquired) { $this.stats.totalAcquired = $data.stats.totalAcquired }
                if ($data.stats.lastModified) { $this.stats.lastModified = $data.stats.lastModified }
            }
        }
        catch {
            Write-Host "⚠ Erreur lors du chargement du sac: $_" -ForegroundColor Red
        }
    }

    [void] Save() {
        try {
            @{
                items       = $this.items
                maxCapacity = $this.maxCapacity
                stats       = $this.stats
            } | ConvertTo-Json -Depth 10 | Set-Content $this.SavePath
            $this.stats.lastModified = (Get-Date -AsUTC).ToString("o")
        }
        catch {
            Write-Host "⚠ Erreur lors de la sauvegarde du sac: $_" -ForegroundColor Red
        }
    }

    [void] AddItem([Item] $item) {
        $existingItem = $this.items | Where-Object { $_.name -eq $item.name }
        
        if ($existingItem) {
            $existingItem.quantity += 1
        }
        else {
            $newItem = [Item]::New($item.name, $item.description, $item.category,$item.price, 1, $item.Metadata)

            $this.items.add($newItem)
            $this.stats.totalAcquired++
        }
        
        $this.Save()
    }

    [void] RemoveItem([string] $itemName, [int] $quantity = 1) {
        $item = $this.items | Where-Object { $_.name -eq $itemName }
        
        if ($null -eq $item) {
            Write-Host "✗ Item '$itemName' non trouvé" -ForegroundColor Red
            return
        }

        if ($item.quantity -le $quantity) {
            $this.items = $this.items | Where-Object { $_.name -ne $itemName }
            Write-Host "✓ $($itemName) retiré de l'inventaire" -ForegroundColor Green
        }
        else {
            $item.quantity -= $quantity
            Write-Host "✓ $($itemName) x$quantity retiré (reste: x$($item.quantity))" -ForegroundColor Green
        }
        
        $this.Save()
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

    [bool] CanSetDock() {
        return $this.HasFlag("CanSetDock")
    }

    [bool] CanShowMap() {
        return $this.HasFlag("CanShowMap")
    }
}


# Set-Alias bd Bag
