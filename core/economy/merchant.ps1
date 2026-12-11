class Merchant {
    [System.Collections.Generic.List[Item]] $itemsAvailable;
    [System.Collections.Generic.List[Item]] $itemsSold;

    static [Merchant] GetInstance() {
        if ($null -eq $global:economy_merchant) {
            $global:economy_merchant = [Merchant]::new()
        }
        return $global:economy_merchant
    }

    Merchant() {
        $this.itemsAvailable = [System.Collections.Generic.List[Item]]::new()
        $this.itemsSold = [System.Collections.Generic.List[Item]]::new()
        $this.Load()
    }

    [void] Load() {
        try {
            $db = [EconomyDb]::GetInstance()
            $avail = [System.Collections.Generic.List[Item]]::new()
            $sold = [System.Collections.Generic.List[Item]]::new()
            $rows = $db.Query("SELECT s.qty_available, s.qty_sold, i.name, i.description, i.category, i.price, i.metadata, i.rarity FROM merchant_stock s JOIN item i ON i.name = s.item_name ORDER BY i.sort_order, i.name")
            foreach ($r in $rows) {
                $desc = if ($null -eq $r.description -or $r.description -is [DBNull]) { '' } else { [string]$r.description }
                $cat = if ($null -eq $r.category -or $r.category -is [DBNull]) { '' } else { [string]$r.category }
                if ([int]$r.qty_available -gt 0) {
                    $md = [hashtable]([EconomyDb]::FromJson([string]$r.metadata))
                    $it = [Item]::new([string]$r.name, $desc, $cat, [int]$r.price, [int]$r.qty_available, $md)
                    $it.rarity = [int]$r.rarity
                    $avail.Add($it)
                }
                if ([int]$r.qty_sold -gt 0) {
                    $md = [hashtable]([EconomyDb]::FromJson([string]$r.metadata))
                    $it = [Item]::new([string]$r.name, $desc, $cat, [int]$r.price, [int]$r.qty_sold, $md)
                    $it.rarity = [int]$r.rarity
                    $sold.Add($it)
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

    # Message d'action : lisible avant le réaffichage du menu
    static [void] Notice([string] $message, [string] $color) {
        Write-Host "  $message" -ForegroundColor $color
        Start-Sleep -Milliseconds 800
    }

    # Fiche d'un article en lignes "body"
    static [object[]] InspectLines([Item] $item) {
        $bag = [Bag]::GetInstance()
        $devise = if ([Wallet]::GetInstance().devise) { [Wallet]::GetInstance().devise } else { '$' }
        $lines = @(
            @{ segments = @(
                    @{ text = '  ' }
                    @{ text = $item.name; color = [Item]::RarityColor($item.rarity, 'Yellow') }
                    @{ text = " - $($item.price)$devise (stock : x$($item.quantity))"; color = 'Yellow' }
                ) }
            @{ segments = @(@{ text = '    ' }, @{ text = $item.description; color = 'Gray' }) }
        )
        $owned = $bag.GetItem($item.name)

        foreach ($entry in $item.Metadata.GetEnumerator()) {
            $key = [string] $entry.Key
            $lines += @{ segments = @(@{ text = '    • ' }, @{ text = [ItemEffects]::Describe($key, $entry.Value, 1) }) }
            $e = [ItemEffects]::Get($key)
            if ($null -eq $e) { continue }

            if ([string] $e["kind"] -eq "modifier") {
                if ($owned) {
                    $current = $bag.GetModifier($key)
                    $after = $current + [int] $entry.Value
                    if ($e.ContainsKey("max")) { $after = [Math]::Min($after, [int] $e["max"]) }
                    $fmt = [string] $e["format"]
                    $lines += @{ segments = @(
                            @{ text = '    '; color = 'Cyan' }
                            @{ text = "Vous possédez : x$($owned.quantity) — effet actuel $($fmt -f $current) → après achat $($fmt -f $after)"; color = 'Cyan' }
                        ) }
                }
            }
            elseif ([string] $e["kind"] -eq "flag") {
                if ($bag.HasFlag($key)) {
                    $lines += @{ text = '    Déjà possédé'; color = 'Cyan' }
                }
            }

            if ($e.ContainsKey("requires") -and -not $bag.HasFlag([string] $e["requires"])) {
                $req = [Merchant]::FindByEffect([string] $e["requires"])
                $reqName = if ($req) { $req.name } else { [string] $e["requires"] }
                $lines += @{ segments = @(@{ text = '    ⚠ '; color = 'Yellow' }, @{ text = "Nécessite : $reqName"; color = 'Yellow' }) }
            }
        }
        return $lines
    }

    # Fiche d'un article disponible : A achète, Q annule
    static [string] InspectMenu([string] $name) {
        $item = [Merchant]::GetInstance().itemsAvailable | Where-Object { $_.name -eq $name }
        $devise = if ([Wallet]::GetInstance().devise) { [Wallet]::GetInstance().devise } else { '$' }
        $menu = @{
            title    = "Marchand - Article"
            subtitle = "Acheter cet article ?"
            color    = "DarkYellow"
            mode     = "select"
            body     = @([Merchant]::InspectLines($item))
            options  = @(
                @{ key = "A"; label = "Acheter ($($item.price) $devise)"; command = "exit"; color = "Green" },
                @{ key = "Q"; label = "Annuler"; command = "exit"; color = "Gray"; catchAll = $true }
            )
        }
        return $menu | ConvertTo-Json -Depth 6
    }

    static [void] MerchantInspect([string] $name) {
        $item = [Merchant]::GetInstance().itemsAvailable | Where-Object { $_.name -eq $name }
        if (-not $item -or -not $item.IsAvailable()) {
            [Merchant]::Notice("Désolé, cet article n'est pas disponible.", 'Red')
            return
        }

        $choice = [Menu]::new([Merchant]::InspectMenu($name)).Show()
        if ($choice -eq 'A') {
            [Merchant]::MerchantSell($name)
            Start-Sleep -Milliseconds 800
        }
        else {
            [Merchant]::Notice('Achat annulé.', 'DarkGray')
        }
    }

    [bool]  SellItem([string] $itemName, [Bag] $bag, [Wallet] $wallet) {
        $item = $this.itemsAvailable | Where-Object { $_.name -eq $itemName }
        if (-not ($item -and $item.IsAvailable())) { return $false }
        if ($wallet.valeur -lt $item.price) { return $false }

        write-host "Selling : $itemName" -ForegroundColor Green
        $m = $this
        $db = [EconomyDb]::GetInstance()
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
            $wallet.Reload()
            throw
        }
        return $true
    }

    [void] DecrementQuantity([string] $itemName) {
        $item = $this.itemsAvailable | Where-Object { $_.name -eq $itemName }
        if (-not $item) { return }

        $db = [EconomyDb]::GetInstance()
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
                $soldItem.rarity = $item.rarity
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

    # Solde, puis équipement actif de l'app si fournie : body des écrans de rayons
    hidden static [object[]] ShopBody([string] $app) {
        $lines = @(@([EconomyLines]::Wallet())[0])
        if ($app) {
            $lines += ''
            $lines += [EconomyLines]::Equipment($app)
        }
        return $lines
    }

    # Menu racine "Rayons" : cles 1..n = rayons (ordre de GetCategories), 0 = Tout
    [string] GetShelvesMenu([string] $app) {
        $menu = @{
            title    = "Marchand - Rayons"
            subtitle = "Choisissez un rayon"
            color    = "DarkYellow"
            mode     = "select"
            body     = @([Merchant]::ShopBody($app))
            options  = @()
        }
        $categoryColors = $global:economy_category_colors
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
            key      = "Q"
            label    = "Au revoir"
            catchAll = $true
            command  = "exit"
            color    = "Gray"
        }
        return $menu | ConvertTo-Json -Depth 6
    }

    static [string] HelpMenu() {
        $menu = @{
            title    = "Marchand - Aide"
            subtitle = "Principe et couleurs"
            color    = "DarkYellow"
            mode     = "select"
            body     = @(
                "Principe : on achete des equipements et ameliorations pour les apps.",
                "Les numeros sont les rayons (0 = tout). On inspecte un article puis on l'achete.",
                "Article blanc : disponible ; rouge : solde insuffisant ; gris : indisponible.",
                "Nom vert : peu commun ; bleu : rare ; violet : epique ; orange : legendaire.",
                "Q ou Échap : sortir du marchand",
                "Commande : Merchant [-Category <rayon>]"
            )
            options  = @(
                @{ key = "Q"; label = "Retour"; command = "exit"; color = "Gray"; catchAll = $true }
            )
        }
        return $menu | ConvertTo-Json -Depth 6
    }

    # Articles disponibles d'un rayon ("" = tout), dans l'ordre des clés 1..n du menu
    [object[]] ShelfItems([string] $category) {
        return @($this.itemsAvailable
            | Where-Object { $_.IsAvailable() -and ((-not $category) -or ([Merchant]::NormCat($_.category) -eq [Merchant]::NormCat($category))) }
            | Sort-Object -Stable -Property { $_.category + ' ' + ([String] $_.price).PadLeft(9, ' ') })
    }

    # $root : rayon ouvert directement, Q quitte le marchand
    [string] GetJsonMenu([string] $category, [string] $app, [bool] $root) {

        $menu = @{
            title    = "Marchand"
            subtitle = "Choisissez un article"
            color    = "DarkYellow"
            mode     = "select"
            body     = @([Merchant]::ShopBody($app))
            options  = @()
        }
        if ($category) { $menu.title = "Marchand - $($category.ToLower())" }
        $stateColors = $global:economy_state_colors
        $devise = if ([Wallet]::GetInstance().devise) { [Wallet]::GetInstance().devise } else { '$' }

        $optionIndex = 1
        foreach ($item in $this.ShelfItems($category)) {
            $shortText = [ItemEffects]::Short($item)
            $short = if ($shortText) { " · $shortText" } else { "" }
            $color = if ($item.isAffordable()) { $stateColors.Available } else { $stateColors.TooExpensive }
            $opt = @{
                key     = $optionIndex.ToString()
                label   = "$($item.name) - $($item.price) $devise (x$($item.quantity))$($short)"
                command = "exit"
                color   = $color
            }
            if ($item.rarity -gt 0) {
                $opt.segments = @(
                    @{ text = $item.name; color = [Item]::RarityColor($item.rarity, $color) }
                    @{ text = " - $($item.price) $devise (x$($item.quantity))$($short)" }
                )
            }
            $menu.options += $opt
            $optionIndex++
        }

        # Articles indisponibles : affiches, sans cle
        foreach ($item in $this.itemsSold) {
            if ($category -and ([Merchant]::NormCat($item.category) -ne [Merchant]::NormCat($category))) { continue }

            if (-not $this.isAvailable($item.name)) {
                $menu.options += @{
                    key   = '' # Pas de clé sélectionnable
                    label = "$($item.name) - épuisé"
                    color = $stateColors.Unavailable
                }
            }
        }

        $menu.options += @{
            key      = "Q"
            label    = if ($root) { "Au revoir" } else { "Retour" }
            catchAll = $true
            command  = "exit"
            color    = "Gray"
        }
        return $menu | ConvertTo-Json -Depth 6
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


