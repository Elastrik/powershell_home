class MerchantItemRenderer {
    [void] RenderItem([Item] $item) {
        $statusColor = if ($item.IsAvailable()) { "Yellow" } else { "DarkGray" }
        $statusText = if ($item.IsAvailable()) { "$($item.name) - $($item.price)\ (x$($item.quantity))" } else { "$($item.name) - INDISPONIBLE" }
        
        Write-Host "  $statusText" -ForegroundColor $statusColor
        
        $descColor = if ($item.IsAvailable()) { "Gray" } else { "DarkGray" }
        Write-Host "    $($item.description)" -ForegroundColor $descColor
        
        if ($item.Metadata.Count -gt 0) {
            Write-Host "    Effets :" -ForegroundColor $(if ($item.IsAvailable()) { "Magenta" } else { "DarkGray" })
            foreach ($line in [ItemEffects]::DescribeItem($item, 1)) {
                Write-Host "      $line" -ForegroundColor $(if ($item.IsAvailable()) { "White" } else { "DarkGray" })
            }
        }
    }
}

class Merchant {
    [System.Collections.Generic.List[Item]] $itemsAvailable;
    [System.Collections.Generic.List[Item]] $itemsSold;
    [string] $SavePath

    static [Merchant] GetInstance() {
        if ($null -eq $global:sailor_merchant) {
            $merch_prf_path = Join-Path $global:persistent_data "merchant.json"
            $global:sailor_merchant = [Merchant]::New($merch_prf_path)
        }
        return $global:Sailor_merchant
    }

    Merchant([string] $savePath) {
        $this.SavePath = $savePath
        $this.itemsAvailable = @()
        $this.itemsSold = @()

        if (Test-Path $savePath) {
            $data = Get-Content $savePath | ConvertFrom-Json
        }
        else {
            Copy-Item (Join-Path $global:sailor_merchant_path "merchant.json") $savePath
            $data = Get-Content $savePath | ConvertFrom-Json
        }

        if ($data.ItemsAvailable) {
            $data.ItemsAvailable | ForEach-Object {
                $this.itemsAvailable.Add([Merchant]::ParseItem($_))
            }
        }
        if ($data.ItemsSold) {
            $data.ItemsSold | ForEach-Object {
                $this.itemsSold.Add([Merchant]::ParseItem($_))
            }
        }

        # Merge : nouveaux items du catalogue source absents de la save
        $added = $false
        $sourcePath = Join-Path $global:sailor_merchant_path "merchant.json"
        if (Test-Path $sourcePath) {
            $source = Get-Content $sourcePath -Raw | ConvertFrom-Json
            if ($source.ItemsAvailable) {
                foreach ($srcItem in $source.ItemsAvailable) {
                    $known = $this.itemsAvailable | Where-Object { $_.name -eq $srcItem.name }
                    if (-not $known) { $known = $this.itemsSold | Where-Object { $_.name -eq $srcItem.name } }
                    if (-not $known) {
                        $this.itemsAvailable.Add([Merchant]::ParseItem($srcItem))
                        $added = $true
                    }
                }
            }
        }
        if ($added) { $this.Save() }
    }

    static [Item] ParseItem($o) {
        $md = [Hashtable]::new()
        if ($o.Metadata) {
            $o.Metadata.PSObject.Properties | ForEach-Object {
                $md[$_.Name] = $_.Value
            }
        }
        # Retrocompatibilité: si quantity manque, par défaut 1
        $qty = if ($o.quantity) { $o.quantity } else { 1 }
        return [Item]::new($o.name, $o.description, $o.category, $o.price, $qty, $md)
    }

    static [Item] FindByEffect([string] $key) {
        $merchant = [Merchant]::GetInstance()
        foreach ($list in @($merchant.itemsAvailable, $merchant.itemsSold)) {
            foreach ($i in $list) {
                if ($i.Metadata.ContainsKey($key)) { return $i }
            }
        }
        return $null
    }

    static [Hashtable] LockedOption([string] $effectKey, [string] $functionLabel, [string] $menuKey) {
        $item = [Merchant]::FindByEffect($effectKey)
        $devise = if ([Wallet]::GetInstance().devise) { [Wallet]::GetInstance().devise } else { '$' }
        if ($null -eq $item) {
            $label = "🔒 $functionLabel — indisponible"
            $msg = "$functionLabel est indisponible."
        }
        else {
            $label = "🔒 $functionLabel — $($item.name) chez le marchand ($($item.price)$devise)"
            $msg = "$functionLabel est verrouillé : achetez '$($item.name)' chez le marchand ($($item.price)$devise)."
        }
        return @{
            key     = $menuKey
            label   = $label
            command = "Write-Host '$($msg.Replace("'", "''"))' -ForegroundColor DarkGray"
            color   = "DarkGray"
        }
    }

    static [void] MerchantInspect([string] $name) {
        $merchant = [Merchant]::GetInstance()
        $bag = [Bag]::GetInstance()
        $devise = if ([Wallet]::GetInstance().devise) { [Wallet]::GetInstance().devise } else { '$' }
        $item = $merchant.itemsAvailable | Where-Object { $_.name -eq $name }
        if (-not $item -or -not $item.IsAvailable()) {
            Write-Host "Désolé, cet article n'est pas disponible." -ForegroundColor Red
            return
        }

        Write-Host ""
        Write-Host "  $($item.name) - $($item.price)$devise (stock : x$($item.quantity))" -ForegroundColor Yellow
        Write-Host "    $($item.description)" -ForegroundColor Gray
        $owned = $bag.GetItem($name)

        foreach ($entry in $item.Metadata.GetEnumerator()) {
            $key = [string] $entry.Key
            Write-Host "    • $([ItemEffects]::Describe($key, $entry.Value, 1))" -ForegroundColor White
            $e = [ItemEffects]::Get($key)
            if ($null -eq $e) { continue }

            if ([string] $e["kind"] -eq "modifier") {
                if ($owned) {
                    $current = $bag.GetModifier($key)
                    $after = $current + [int] $entry.Value
                    if ($e.ContainsKey("max")) { $after = [Math]::Min($after, [int] $e["max"]) }
                    $fmt = [string] $e["format"]
                    Write-Host "    Vous possédez : x$($owned.quantity) — effet actuel $($fmt -f $current) → après achat $($fmt -f $after)" -ForegroundColor Cyan
                }
            }
            elseif ([string] $e["kind"] -eq "flag") {
                if ($bag.HasFlag($key)) {
                    Write-Host "    Déjà possédé" -ForegroundColor Cyan
                }
            }

            if ($e.ContainsKey("requires") -and -not $bag.HasFlag([string] $e["requires"])) {
                $req = [Merchant]::FindByEffect([string] $e["requires"])
                $reqName = if ($req) { $req.name } else { [string] $e["requires"] }
                Write-Host "    ⚠ Nécessite : $reqName" -ForegroundColor Yellow
            }
        }
        Write-Host ""

        $answer = Read-Host "Acheter '$($item.name)' pour $($item.price)$devise ? [Y/N]"
        if ($answer -match '^[YyOo]') {
            [Merchant]::MerchantSell($name)
        }
        else {
            Write-Host "Achat annulé." -ForegroundColor DarkGray
        }
    }
    [bool]  SellItem([string] $itemName, [Bag] $bag, [Wallet] $wallet) {
        $item = $this.itemsAvailable | Where-Object { $_.name -eq $itemName }
        if (-not ($item -and $item.IsAvailable())) { return $false }
        if ($wallet.valeur -lt $item.price) { return $false }

        write-host "Selling : $itemName" -ForegroundColor Green
        $this.DecrementQuantity($itemName)
        $bag.AddItem($item)
        $wallet.AddValue(- $item.price)
        $this.Save()
        return $true
    }

    [void] Save() {
        @{
            ItemsAvailable = $this.itemsAvailable
            ItemsSold      = $this.itemsSold
        } | ConvertTo-Json -Depth 5 | Set-Content $this.SavePath
        $global:sailor_merchant = $this

    }

    [void] DecrementQuantity([string] $itemName) {
        $item = $this.itemsAvailable | Where-Object { $_.name -eq $itemName }

        # debug
        # write-host "Decrement quantity : $($itemName)" -foregroundColor Yellow
        
        if ($item) {
        
            # debug
            # write-host "Decrement quantity - item exist qty - : $($item.quantity)" -foregroundColor Yellow
        
            $item.quantity = [Math]::Max(0, $item.quantity - 1)
            # debug
            # write-host "Decrement quantity - threasholmd - : $($item.quantity)" -foregroundColor Yellow
        
            if ($item.quantity -eq 0) {
                # debug
                # write-host "Decrement quantity - removing Item - : $($item.name)" -foregroundColor Yellow
        
                $this.itemsAvailable.remove($item)

                # adding to itemSold
                
                $soldItem = $this.itemsSold | Where-Object { $_.name -eq $itemName }
                
                
                if ($solditem) {
                    # debug
                    # write-host "Decrement quantitys - olditem exist : $($soldItem.name) qty:$($soldItem.quantity)" -foregroundColor Yellow
                    
                    $solditem.quantity += 1
                    # debug
                    # write-host "Decrement quantity - solditem  $($soldItem.name) new qty:$($soldItem.quantity)" -foregroundColor Yellow
                   
                }
                else {
                    
                    $soldItem = [Item]::New($item.name, $item.description, $item.category, $item.price, $item.metadata)
                    
                    # debug
                    # write-host "Decrement quantity - solditem not exist creating: $($soldItem.name) qty:$($soldItem.quantity)" -foregroundColor Yellow
                    
                    $soldItem.quantity = 1
                    # debug
                    # write-host "Decrement quantity - solditem set: $($soldItem.name) qty:$($soldItem.quantity)" -foregroundColor Yellow
                    
                    
                    $this.itemsSold.add($soldItem)

                    # debug
                    # write-host "Decrement quantity - added to itemsSold: $($soldItem.name) qty:$($soldItem.quantity)" -foregroundColor Yellow
                    
                }

            }

        }
        # debug
        # write-host "Decrement quantity - New Qty $($item.quantity)" -foregroundColor Yellow
        # debug
        # write-host "Decrement quantity - Saving state " -foregroundColor Yellow
                    
        $this.Save()

    }


    [bool] IsAvailable([string] $itemName) {
        $item = $this.itemsAvailable | Where-Object { $_.name -eq $itemName }
        return $item -and $item.IsAvailable()
    }

    [int] GetQuantity([string] $itemName) {
        $item = $this.itemsAvailable | Where-Object { $_.name -eq $itemName }
        if ($item) { return $item.quantity }
        return 0
    }
    [string] GetJsonMenu() {

        $menu = @{
            title    = "Marchand"
            subtitle = "solde :  $([Wallet]::GetInstance().valeur) $([Wallet]::GetInstance().devise)"
            color    = "DarkYellow"
            options  = @()
        }
        $categoryColors = @{
            "sailor"  = "White"
            "bigfish" = "Cyan"
            "Cargo"   = "DarkYellow"
            "dock"    = "Green"
        }

        $optionIndex = 1
        $this.itemsAvailable 
        | Sort-Object -Property { $_.category + ' ' + ([String] $_.price).PadLeft(9, ' ') } 
        | ForEach-Object {
             
            if ($_.IsAvailable()) {
                $shortText = [ItemEffects]::Short($_)
                $short = if ($shortText) { " · $shortText" } else { "" }
                if ($_.isAffordable()) {
                    $optionColor = $categoryColors[$_.category]
                    $option = @{
                        key     = $optionIndex.ToString()
                        label   = "$($_.name) - $($_.price) $(if ([Wallet]::GetInstance().devise) { [Wallet]::GetInstance().devise } else { '$' }) (x$($_.quantity))$($short)"
                        command = @("[Merchant]::MerchantInspect('$($_.name.Replace("'", "''"))')", "exit")
                        color   = "$($optionColor)"
                    }
                }
                else {
                    $optionColor = "Gray"

                    $option = @{
                        key     = $optionIndex.ToString()
                        label   = "$($_.name) - $($_.price) $(if ([Wallet]::GetInstance().devise) { [Wallet]::GetInstance().devise } else { '$' }) (x$($_.quantity))$($short)"
                        command = @("Write-host 'Solde insuffisant' -ForegroundColor Red")
                        color   = "$($optionColor)"
                    }
                
                }
                $menu.options += $option
                $optionIndex++
            }
        
        }

        # Afficher les items indisponibles en grisé (optionnel)
        foreach ($item in $this.itemsSold) {

            if (-not $this.isAvailable($item.name)) {
                $option = @{
                    key   = '' # Pas de clé sélectionnable
                    label = "$($item.name) - épuisé"
                    color = "DarkGray"
                }
                $menu.options += $option
            }
        }

        $options = @{
            key      = "*"
            label    = "Au revoir ! (autre touche)"
            catchAll = $true
            command  = "back"
            color    = "Gray"
        }
        $menu.options += $options
        return $menu | ConvertTo-Json -Depth 5
    }

    static [void ] MerchantSell ([string] $itemName) {
        
        $merchant = [Merchant]::GetInstance()
        $bag = [Bag]::GetInstance()

        $wallet = [Wallet]::GetInstance()

        if (-not $merchant.IsAvailable($itemName)) {
            Write-Host "Désolé, cet article n'est pas disponible." -ForegroundColor Red
        }
        elseif ($merchant.SellItem($itemName, $bag, $wallet)) {
            Write-Host " ** Vous avez acheté : $itemName" -ForegroundColor Green
        }
        else {
            Write-Host "Solde insuffisant." -ForegroundColor Red
        }
    }

}


