class MerchantItemRenderer {
    [void] RenderItem([Item] $item) {
        $statusColor = if ($item.IsAvailable()) { "Yellow" } else { "DarkGray" }
        $statusText = if ($item.IsAvailable()) { "$($item.name) - $($item.price) (x$($item.quantity))" } else { "$($item.name) - INDISPONIBLE" }
        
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

    static [Merchant] GetInstance() {
        if ($null -eq $global:sailor_merchant) {
            $global:sailor_merchant = [Merchant]::new()
        }
        return $global:sailor_merchant
    }

    Merchant() {
        $this.itemsAvailable = [System.Collections.Generic.List[Item]]::new()
        $this.itemsSold = [System.Collections.Generic.List[Item]]::new()
        $this.Load()
    }

    [void] Load() {
        try {
            $db = [SailorDb]::GetInstance()
            $avail = [System.Collections.Generic.List[Item]]::new()
            $sold = [System.Collections.Generic.List[Item]]::new()
            $rows = $db.Query("SELECT s.qty_available, s.qty_sold, i.name, i.description, i.category, i.price, i.metadata FROM merchant_stock s JOIN item i ON i.name = s.item_name ORDER BY i.sort_order, i.name")
            foreach ($r in $rows) {
                $desc = if ($null -eq $r.description -or $r.description -is [DBNull]) { '' } else { [string]$r.description }
                $cat = if ($null -eq $r.category -or $r.category -is [DBNull]) { '' } else { [string]$r.category }
                if ([int]$r.qty_available -gt 0) {
                    $md = [hashtable]([SailorDb]::FromJson([string]$r.metadata))
                    $avail.Add([Item]::new([string]$r.name, $desc, $cat, [int]$r.price, [int]$r.qty_available, $md))
                }
                if ([int]$r.qty_sold -gt 0) {
                    $md = [hashtable]([SailorDb]::FromJson([string]$r.metadata))
                    $sold.Add([Item]::new([string]$r.name, $desc, $cat, [int]$r.price, [int]$r.qty_sold, $md))
                }
            }
            $this.itemsAvailable = $avail
            $this.itemsSold = $sold
        }
        catch {
            Write-Host "Merchant.Load : $($_.Exception.Message)" -ForegroundColor Red
        }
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
        $m = $this
        $db = [SailorDb]::GetInstance()
        $body = {
            $m.DecrementQuantity($itemName)
            $bag.AddItem($item)
            $wallet.AddValue(- $item.price)
        }.GetNewClosure()
        try {
            $db.InTx($body)
        }
        catch {
            $this.Load()
            $bag.Load()
            $v = $db.Scalar('SELECT valeur FROM wallet WHERE id=1')
            if ($null -ne $v) { $wallet.valeur = [long]$v }
            throw
        }
        return $true
    }

    [void] DecrementQuantity([string] $itemName) {
        $item = $this.itemsAvailable | Where-Object { $_.name -eq $itemName }
        if (-not $item) { return }

        $db = [SailorDb]::GetInstance()
        $db.InTx({
                $db.Query('UPDATE merchant_stock SET qty_available = qty_available - 1 WHERE item_name=@n AND qty_available > 0', @{ n = $itemName }) | Out-Null
                $changed = $db.Scalar('SELECT changes()')
                if ($null -eq $changed -or [int]$changed -lt 1) { throw "Stock epuise : $itemName (vente annulee)" }
                $db.Query('UPDATE merchant_stock SET qty_sold = qty_sold + 1 WHERE item_name=@n AND qty_available=0', @{ n = $itemName }) | Out-Null
            }.GetNewClosure())

        $item.quantity = [Math]::Max(0, $item.quantity - 1)
        if ($item.quantity -eq 0) {
            $this.itemsAvailable.Remove($item) | Out-Null
            $soldItem = $this.itemsSold | Where-Object { $_.name -eq $itemName }
            if ($soldItem) {
                $soldItem.quantity += 1
            }
            else {
                $soldItem = [Item]::New($item.name, $item.description, $item.category, $item.price, $item.metadata)
                $soldItem.quantity = 1
                $this.itemsSold.Add($soldItem)
            }
        }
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
    # Rayons : categories distinctes (minuscules, triees) avec le nombre d'items disponibles
    # Categorie vide -> 'divers'
    static [string] NormCat([object] $c) {
        $s = ([string]$c).Trim().ToLower()
        if ($s -eq '') { return 'divers' }
        return $s
    }

    [object[]] GetCategories() {
        $cats = @()
        $groups = $this.itemsAvailable | Where-Object { $_.IsAvailable() } | Group-Object -Property { [Merchant]::NormCat($_.category) } | Sort-Object Name
        foreach ($g in $groups) {
            $cats += [PSCustomObject]@{ Name = $g.Name; Count = $g.Count }
        }
        return $cats
    }

    # Menu racine "Rayons" : cles 1..n = rayons (ordre de GetCategories), 0 = Tout
    [string] GetShelvesMenu() {
        $menu = @{
            title    = "Marchand - Rayons"
            subtitle = "solde :  $([Wallet]::GetInstance().valeur) $([Wallet]::GetInstance().devise)"
            color    = "DarkYellow"
            options  = @()
        }
        $categoryColors = @{
            "sailor"   = "White"
            "bigfish"  = "Cyan"
            "cargo"    = "DarkYellow"
            "dock"     = "Green"
            "shortcut" = "Magenta"
        }
        $i = 1
        $total = 0
        foreach ($c in $this.GetCategories()) {
            $color = $categoryColors[$c.Name]
            if (-not $color) { $color = "White" }
            $menu.options += @{
                key     = $i.ToString()
                label   = "$($c.Name) ($($c.Count))"
                command = "exit"
                color   = $color
            }
            $total += $c.Count
            $i++
        }
        $menu.options += @{
            key     = "0"
            label   = "Tout ($total)"
            command = "exit"
            color   = "White"
        }
        $menu.options += @{
            key     = "?"
            label   = "Aide"
            command = "exit"
            color   = "Cyan"
        }
        $menu.options += @{
            key      = "*"
            label    = "Au revoir ! (autre touche)"
            catchAll = $true
            command  = "back"
            color    = "Gray"
        }
        return $menu | ConvertTo-Json -Depth 5
    }

    static [void] ShowHelp() {
        Write-Host ""
        Write-Host "~~ AIDE MARCHAND ~~" -ForegroundColor Cyan
        Write-Host "Principe : on achete des equipements et ameliorations pour les apps sailor."
        Write-Host "Les numeros sont les rayons (0 = tout). On inspecte un article puis on l'achete ; un article grise est trop cher."
        Write-Host "Toute autre touche fait sortir du marchand."
        Write-Host "Commandes : Merchant [-App <rayon>]   shortcut shop"
        Write-Host ""
        Read-Host 'Entree pour continuer' | Out-Null
    }

    [string] GetJsonMenu() {
        return $this.GetJsonMenu("")
    }

    [string] GetJsonMenu([string] $category) {

        $menu = @{
            title    = "Marchand"
            subtitle = "solde :  $([Wallet]::GetInstance().valeur) $([Wallet]::GetInstance().devise)"
            color    = "DarkYellow"
            options  = @()
        }
        if ($category) { $menu.title = "Marchand - $($category.ToLower())" }
        $categoryColors = @{
            "sailor"   = "White"
            "bigfish"  = "Cyan"
            "cargo"    = "DarkYellow"
            "dock"     = "Green"
            "shortcut" = "Magenta"
        }

        $optionIndex = 1
        $this.itemsAvailable
        | Where-Object { (-not $category) -or ([Merchant]::NormCat($_.category) -eq [Merchant]::NormCat($category)) }
        | Sort-Object -Property { $_.category + ' ' + ([String] $_.price).PadLeft(9, ' ') } 
        | ForEach-Object {
             
            if ($_.IsAvailable()) {
                $shortText = [ItemEffects]::Short($_)
                $short = if ($shortText) { " · $shortText" } else { "" }
                if ($_.isAffordable()) {
                    $optionColor = $categoryColors[([string]$_.category).ToLower()]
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
            if ($category -and ([Merchant]::NormCat($item.category) -ne [Merchant]::NormCat($category))) { continue }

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


