# commande Cargo ->
# Initialise [Cargo] -> $global:sailor_cargo
#    
# Class [Cargo] : 
# - [CargoShip] $cargoShip
#
# - Execute([String[]] $param){
#       - pas de param : maimmenu
#       - load <[String] $filename> : $this.cargoShip.load() 
#       - deliver : $this.cargoShip.deliver()
# - }
# - load($filename)
#
# 
# Class [Parcel]
#   - [System.IO.FileInfo] $file
#
#   - Parcel([String] $fiename){} 
#   - Move([String] $locaton)
#
#
#
# Class [CargoShip]
# - [int] $nitialcapacity = 5
# - [System.Collections.Generic.List[Parcel]] $payload
#
# - GetCapacity() {this.initialCapacity + Bag}
# - Load([String $filname]){$this.payload.add([Parcel::New([String] $filename)])}
# - Deliver()
# 

# Class [CargoPrices] # gere les prix de transport
# - static [double] getOilPrice()
# - static [double] getTransportPrice()



# ### Classe de menu / rendering
# Class [CargoMenu] : 
# - static [String] GetMainMenu)([Cargo] $cargo) {}
# - static [String] GetSailingMenu([Cargo] $cargo) {}
# - static [String] GetLoadMenu([Cargo] $cargo) {}
# 

# Class [CargoRenderer] : 
#   RenderCargo() 
#   RenderCargoLoad()


# CLASSE PRINCIPALE DU JEU 
Class Cargo {
    [CargoShip]     $cargoShip

    static [Cargo] GetInstance() {
        if ($null -eq $global:sailor_cargo) {
            $global:sailor_cargo = [Cargo]::New()
        }
        return $global:sailor_cargo
    }

    Cargo() {
        $this.cargoShip = [CargoShip]::New()
    }

    [void] Execute([String[]] $param) {
        switch ($param[0]) {
            "load" { $this.Load($param[1]) }
            "deliver" { $this.Deliver() }
            "sail" { $this.Sail($param[1]) }
            "list" { $this.List() }
            "gear" { [EquipmentRenderer]::Render('cargo') }
            "help" { [CargoRenderer]::RenderHelp() }
            "sailtodock" { $this.SailToDock($param[1]) }
            "loadmatching" { $this.LoadMatching($param[1]) }
            "loadfilter" { $this.LoadMatching((Read-Host "Motif (ex. *.pdf)")) }

            default { 
                [CargoRenderer]::RenderMainMenu()
            }
        }
    }
    [void] SailToDock([string] $dest) {
        if (-not [Bag]::GetInstance().HasFlag('CanSailToDock')) {
            Write-Host "[Cargo] Boussole de port requise (CanSailToDock)" -ForegroundColor Red
        }
        elseif (-not $dest) {
            [CargoRenderer]::RenderDocksMenu()
        }
        else {
            $this.cargoShip.SailToDock($dest)
        }
    }

    [void] LoadMatching([string] $pattern) {
        if (-not [Bag]::GetInstance().HasFlag('CanBulkLoad')) {
            Write-Host "[Cargo] Grue de chargement requise (CanBulkLoad)" -ForegroundColor Red
        }
        elseif (-not $pattern) {
            Write-Host "[Cargo].LoadMatching() - no pattern"
        }
        else {
            $count = $this.cargoShip.LoadMatching($pattern)
            Write-Host "[Cargo] $($count) colis chargé(s) (motif : $($pattern))" -ForegroundColor Green
        }
    }

    [void] List() {
        write-host "Cargo Payload : "
        $this.cargoShip.payload | ForEach-Object {
            Write-Host "Parcel : $($_.startLocation) - price : $($_.price) - Route: $($_.route)"
        }
    }

    [void] Load([string] $param) {
        if (-not $param) {
            write-host "[Cargo].Load() - no parameter"  
        }
        else {

            if (Test-Path $param) {
                if ($this.cargoShip.Load($param)) {
                    Write-host "[Cargo] Load() - Parcel not Loaded" -ForegroundColor Red
                }
            }
            else {
                Write-Host "[Cargo].Load() - file not found : $($param)"
            }
        }
    }

    [void] Deliver() {
        # debug
        # write-host "[Cargo] Deliver()" -ForegroundColor Yellow

        $wallet = [Wallet]::GetInstance()
        # debug
        # write-host "[Cargo] Deliver() wallet loaded - value : $($wallet.Valeur)" -ForegroundColor Yellow
        [CargoRenderer]::RenderManifest()

        Write-Host "Voulez vous déplacer ces ficheirs vers le répertoire : " -ForegroundColor Yellow
        Write-Host "$((Get-Location).Path) ? " -ForegroundColor Yellow
        
        $confirm = Read-Host "[Y/N]"

        if ($confirm -eq "Y" -or $confirm -eq "y") {

            # modes exclusifs : move (defaut) / zip (CanCompress) / copy (CanSmuggle)
            $bag = [Bag]::GetInstance()
            $mode = 'move'
            $canZip = $bag.HasFlag('CanCompress')
            $canCopy = $bag.HasFlag('CanSmuggle')
            if ($canZip -or $canCopy) {
                $choices = "[M]ove"
                if ($canZip) { $choices += " / [Z]ip (+20 %)" }
                if ($canCopy) { $choices += " / [C]opie (gain ÷ 2)" }
                $answer = Read-Host "Mode de livraison $($choices)"
                if ($canZip -and $answer -eq "z") { $mode = 'zip' }
                elseif ($canCopy -and $answer -eq "c") { $mode = 'copy' }
            }

            $valueDelivered = $this.cargoShip.Deliver($mode)
            $wallet.addValue($valueDelivered)

            foreach ($line in $this.cargoShip.feedback) {
                Write-Host $line -ForegroundColor Cyan
            }
        }
        # debug

        # write-host "[Cargo] Deliver() wallet loaded - Value Delivered : $($valueDelivered)" -ForegroundColor Yellow


        # debug
        # write-host "[Cargo] Deliver() wallet updated  -wallet :  : $($wallet.valeur)" -ForegroundColor Yellow


    } 
    [Void] Sail([String] $param) {
        if (-not $param) {
            write-host "[Cargo].Sail() - no parameter"  
        }
        else {

            if (Test-Path $param) {
                $this.cargoShip.Sail($param)
            }
            else {
                Write-Host "[Cargo].Sail() - path not found : $($param)"
            }
        }
    }


} 


# gere les prix de transport
Class CargoPrices {
    static [double] getOilPrice() {
        $today = [int]::Parse((Get-Date -Format "yyyyMMdd"))
        $rng = [System.Random]::new($today)
        
        $min = 1.5
        $max = 2.5
        $price = $min + ($rng.NextDouble() * ($max - $min))
    
        # Arrondi à 2 décimales
        return [math]::Round($price, 2) 
    }

    # prix par mouvement
    static [double] getTransportPrice() {
        # Minimum
        $TransportPrice = 1
        # ajout du prix du pétrole
        $TransportPrice += [CargoPrices]::getOilPrice()

        return $TransportPrice
    }


} 
    



Class Parcel {
    [String]    $startLocation = ''
    [String]    $filename = ''
    [float]     $length = 0
    [int]       $price = 0
    [int]       $route = 0
    [System.Collections.Generic.List[string]] $feedback = [System.Collections.Generic.List[string]]::New()

    Parcel([String] $filename) {
        # debug
        # write-host "[Parcel] cstor - Making Parcel from $($fileName)"
        
        $file = Get-ChildItem -File | Where-Object { $_.Name -eq $filename } 
        if ($null -eq $file) {
            Write-Host "[Parcel] -> Parcel(<filename>) File $($filename) not found" -ForegroundColor "Red"
        }
        else {
            # debug
            # write-host "[Parcel] cstor -File exist"
        

            $this.startLocation = $file.FullName
            $this.filename = $file.Name
            $this.length = $file.Length
            
            $this.price = [math]::Ceiling($this.Length / 1MB / 10) 
            if ($this.price -eq 0) { $this.price = 1 } 

            $this.route = 0
        }
        
    } 

    [bool] StillThere() {

        # debug
        # write-host "[Parcel] Stillthere() - $($this.startLocation)"
        
        $stillthere = Test-Path $this.startLocation
        
        # debug
        # write-host "[Parcel] Stillthere() ?  $($stillthere)"
        

        return $stillthere
    }

    # part "route" brute (sans bonus)
    [double] GetRoutePart() {
        return $this.route * [CargoPrices]::getTransportPrice()
    }

    # gain non arrondi : price + route x (1 + RouteBonus %) -> x1.2 zip -> /2 copie -> x (1 + DockDeliveryBonus %) si port
    [double] Compute([string] $mode, [bool] $atDock) {
        $bag = [Bag]::GetInstance()
        $routePct = $bag.GetModifier('RouteBonus')
        $value = $this.price + ($this.GetRoutePart() * (1 + $routePct / 100))
        if ($mode -eq 'zip') { $value = $value * 1.2 }
        if ($mode -eq 'copy') { $value = $value / 2 }
        if ($atDock) { $value = $value * (1 + $bag.GetModifier('DockDeliveryBonus') / 100) }
        return $value
    }

    [int] GetTransportPrice() {
        return [Math]::Round($this.Compute('move', $false))
    }

    # bonus estime (prime de route + contrat portuaire si l'emplacement courant est un port)
    [int] EstimateBonus() {
        $atDock = [DockMap]::isDock((Get-Location).Path)
        $base = $this.price + $this.GetRoutePart()
        return [int]([Math]::Round($this.Compute('move', $atDock)) - [Math]::Round($base))
    }

    [int] Deliver() {
        return $this.Deliver('move')
    }

    [int] Deliver([string] $mode) {

        $totalGain = 0
        $devise = [Wallet]::GetInstance().devise
        $bag = [Bag]::GetInstance()
        $this.feedback = [System.Collections.Generic.List[string]]::New()

        if (-not $this.stillThere()) {
            if ($bag.HasFlag('CargoInsurance')) {
                $totalGain = $this.price
                $this.feedback.Add("Assurance fret : colis perdu remboursé (+$($totalGain)$($devise))")
            }
        }
        else {
            $atDock = [DockMap]::isDock((Get-Location).Path)
            $totalGain = [int][Math]::Round($this.Compute($mode, $atDock))

            $routePct = $bag.GetModifier('RouteBonus')
            if ($routePct -gt 0) {
                $routeGain = [int][Math]::Round($this.GetRoutePart() * $routePct / 100)
                $this.feedback.Add("Prime de route : +$($routePct) % (+$($routeGain)$($devise))")
            }
            if ($mode -eq 'zip') { $this.feedback.Add("Conteneur compresseur : livré en .zip, gain +20 %") }
            if ($mode -eq 'copy') { $this.feedback.Add("Pavillon de contrebande : copie livrée, gain ÷ 2") }
            if ($atDock) {
                $dockPct = $bag.GetModifier('DockDeliveryBonus')
                if ($dockPct -gt 0) {
                    $dockGain = $totalGain - [int][Math]::Round($this.Compute($mode, $false))
                    $this.feedback.Add("Contrat portuaire : +$($dockPct) % (+$($dockGain)$($devise))")
                }
            }

            switch ($mode) {
                'zip' { $this.Zip() }
                'copy' { $this.Copy() }
                default { $this.Move() }
            }

            $wallet = [Wallet]::GetInstance()
            $parcelCount = $wallet.GetMetaData("ParcelCount")

            # debug
            # write-host "[Parcel] Deliver() - Wallet ParcelCount loaded - $($parcelCount)"
            

            if ($null -eq $parcelCount) {
                $parcelCount = 1 
            }
            else {
                $parcelCount++
            }
            $wallet.SetMetadata("ParcelCount", $parcelCount)

        }
        return $totalGain
    }

    [void] Move() {
        # debug
        # write-host "[Parcel] Move() - from : $($this.startLocation) -to : $((Get-Location).Path) "
            
            
        Move-Item -Path $this.startLocation -Destination (Get-Location).Path
    }

    [void] Zip() {
        $dest = Join-Path (Get-Location).Path "$($this.filename).zip"
        Compress-Archive -Path $this.startLocation -DestinationPath $dest -Force
        Remove-Item -Path $this.startLocation -Force
    }

    [void] Copy() {
        Copy-Item -Path $this.startLocation -Destination (Get-Location).Path
    }

}


Class CargoShip {

    [int] $initialcapacity = 5
    [System.Collections.Generic.List[Parcel]] $payload
    
    CargoShip() {
        $this.payload = [System.Collections.Generic.List[Parcel]]::New()
    
    }

    #  Needs the bag to be loaded
    #  cargo main function declared in sailor/config/functions.ps1 should test if the bag is loaded
    [int] GetCapacity() {
        return $this.initialcapacity + [Bag]::GetInstance().GetModifier('CargoCapacity')
    }

    # charge les fichiers du dossier courant correspondant au motif, jusqu'a capacite
    [int] LoadMatching([string] $pattern) {
        $count = 0
        foreach ($file in @(Get-ChildItem -File | Where-Object { $_.Name -like $pattern })) {
            if ($this.payload.count -ge $this.GetCapacity()) { break }
            if (-not $this.isLoaded($file.Name)) {
                if ($this.Load($file.Name)) { $count++ }
            }
        }
        return $count
    }

    # nombre de segments entre deux chemins via l'ancetre commun (montees + descentes)
    static [int] PathDistance([string] $from, [string] $to) {
        $a = @($from -split '[\\/]' | Where-Object { $_ })
        $b = @($to -split '[\\/]' | Where-Object { $_ })
        $common = 0
        while ($common -lt $a.Count -and $common -lt $b.Count -and $a[$common] -eq $b[$common]) { $common++ }
        return ($a.Count - $common) + ($b.Count - $common)
    }

    [void] SailToDock([string] $dest) {
        if (Test-Path $dest) {
            $segments = [CargoShip]::PathDistance((Get-Location).Path, (Resolve-Path $dest).Path)
            foreach ($p in $this.payload) { $p.route += $segments }
            Set-Location $dest
        }
        else {
            Write-host "[Cargoship] SailToDock() - location not found : $dest"
        }
    }

    [bool] Load([String] $filename) {
        $loaded = $false

        if (-not $this.payload.contains($filename)) {
            
            if ($this.payload.count -lt $this.GetCapacity()) {
                $loaded = $true
                $this.payload.add([Parcel]::New($filename)) 
            }
            else {
                Write-Host "[Cargoship] cannot load - max capacity reached : $($this.GetCapacity())" -ForegroundColor Red
            }

        }
        return $loaded
    }


    [System.Collections.Generic.List[string]] $feedback = [System.Collections.Generic.List[string]]::New()

    [int] Deliver() {
        return $this.Deliver('move')
    }

    [int] Deliver([string] $mode) {
        $gain = 0
        $this.feedback = [System.Collections.Generic.List[string]]::New()

        # debug
        # write-host "[Cargoship] Deliver()"
        
        #  @() permet de passer une copie de l'obet car on ne peut pas moifier la liste quand on la lit avec forEach
        @($this.payload) | ForEach-Object {
            # debug
            # write-host "[Cargoship] Deliver() - Parcel filename : $($parcel.filename) delivering" 
        
            $gain += $_.Deliver($mode)
            foreach ($line in $_.feedback) { $this.feedback.Add("[$($_.filename)] $($line)") }


            #  on retire le parce le la liste
            $this.payload.Remove($_)
        } 

        return $gain
    }

    [CargoShip] Sail([String] $location) {
        if (Test-Path $location) {
            $this.payload | ForEach-Object {
                $_.route++
            }
            Set-Location $location

        }
        else {
            Write-host "[Cargoship] Sail() - location not found : $location"
        }

        return $this
    }

    
    [bool] isLoaded([String] $filename) {
        $res = $false
        $res = $this.payload.Exists({ param($p) $p.filename -eq $filename })
        return $res
    }

}

    

# Class [CargoMenu] : 
# - static [String] GetMainMenu)([Cargo] $cargo) {}
# - static [String] GetSailingMenu([Cargo] $cargo) {}
# - static [String] GetLoadMenu([Cargo] $cargo) {}
# 

class CargoMenu {

    static [String] GetMainMenu() {

        $cargo = [Cargo]::GetInstance()

        $menu = @{
            title    = "~~ CARGO MENU PRINCIPAL~~"
            subtitle = "Transport de fichier - "
            color    = "DarkGray"
            options  = @()
        }
        $optionIndex = 1
        $options = @{
            key     = 'N'
            label   = "Naviguer"
            # command = "[Menu]::New([BigFishMenu]::SailingMenu()).show()"
            command = @("exit", "[CargoRenderer]::RenderSailingMenu()")
            color   = "White"
        }
        $menu.options += $options

        $options = @{
            key     = "C"
            label   = "Charger"
            command = @("exit", "[CargoRenderer]::RenderLoadingMenu()")
            color   = "Yellow"
        }
        $menu.options += $options

        $options = @{
            key     = "L"
            label   = "Manifeste de chargement"
            command = @("exit", "[CargoRenderer]::RenderManifest()", "[CargoRenderer]::RenderMainMenu()")
            color   = "White"
        }
        $menu.options += $options

        if ($cargo.cargoShip.payload.count -gt 0) {
            $options = @{
                key     = "D"
                label   = "Décharger"
                command = @("exit", "cargo deliver", "[CargoRenderer]::RenderMainMenu()")
                color   = "DarkYellow"
            }
            $menu.options += $options
        }

        $options = @{
            key      = "*"
            label    = "Quitter CARGO (autre touche)"
            command  = "exit"
            color    = "Gray"
            catchAll = $true
        }
        $menu.options += $options


        
        return $menu | ConvertTo-Json -Depth 5
    }
    static [String] GetSailingMenu() {
        $cargo = [Cargo]::GetInstance()

        $menu = @{
            title    = "~~ CARGO MENU NAVIGATION ~~ "
            subtitle = "Emplacement : $((Get-Location).Path)"
            color    = "DarkGray"
            options  = @()
        }
        $optionKey = 1

        if ([Bag]::GetInstance().CanShowMap()) {
            $options = @{
                key     = "M"
                label   = "Afficher la carte"
                command = "dock"
                color   = "DarkYellow"
            }
            $menu.options += $options
        }
        else {
            $menu.options += [Merchant]::LockedOption('CanShowMap', 'Afficher la carte', 'M')
        }

        if ([Bag]::GetInstance().HasFlag('CanSailToDock')) {
            $options = @{
                key     = "G"
                label   = "Boussole : naviguer vers un port"
                command = @("exit", "[CargoRenderer]::RenderDocksMenu()")
                color   = "Cyan"
            }
            $menu.options += $options
        }
        else {
            $menu.options += [Merchant]::LockedOption('CanSailToDock', 'Naviguer vers un port', 'G')
        }

        $options = @{
            key     = "B"
            label   = "Demi-tour (..)"
            command = @("set-Location ..", "exit", "[CargoRenderer]::RenderSailingMenu()")
            color   = "Blue"
        }
        $menu.options += $options

        
        Get-ChildItem -Directory | ForEach-Object {

            $location = $_.FullName
            if ([DockMap]::isDock($location)) {
                $label = "$($_.Name) [PORT]"
                $color = "Green"
            }
            else {
                $label = $_.Name
                $color = "Blue"
            }
            $options = @{
                key     = ($optionKey++).toString()
                label   = $label
                command = @("cargo sail '$location'", "exit", "[CargoRenderer]::RenderSailingMenu()")
                color   = $color
            }

            $menu.options += $options
        }   

        
        # write-host " is dock ? $((Get-Location).Path)"
        $location = "$((Get-Location).Path)"
        $isDock = ([DockMap]::isDock($location) )
        if ($isDock) {
            $options = @{
                key     = "P"
                label   = "Aller au port"
                command = @("exit", "[Menu]::New([DockMenu]::Main()).show()")
                color   = "Green"
            }
            $menu.options += $options
        }
        else {
            if ([Bag]::GetInstance().CanSetDock()) {
                $options = @{
                    key     = "S"
                    label   = "Poser un quai d'appoint"
                    command = @("setdock", "exit", "[CargoRenderer]::RenderSailingMenu()")
                    color   = "DarkGreen"
                }
                $menu.options += $options
            }
            else {
                $menu.options += [Merchant]::LockedOption('CanSetDock', "Poser un quai d'appoint", 'S')
            }
        }


        $options = @{
            key     = "C"
            label   = "Charger"
            command = @("exit", "[CargoRenderer]::RenderLoadingMenu()")
            color   = "Yellow"
        }
        $menu.options += $options

        $options = @{
            key     = "L"
            label   = "Manifeste de chargement"
            command = @("exit", "[CargoRenderer]::RenderManifest()", "[CargoRenderer]::RenderMainMenu()")
            color   = "White"
        }
        $menu.options += $options

        if ($cargo.cargoShip.payload.count -gt 0) {
            $options = @{
                key     = "D"
                label   = "Décharger"
                command = @("exit", "cargo deliver", "[CargoRenderer]::RenderMainMenu()")
                color   = "DarkYellow"
            }
            $menu.options += $options
        }
        $options = @{
            key      = "*"
            label    = "Menu Principal (autre touche)"
            command  = @("exit", "[CargoRenderer]::RenderMainMenu()")
            color    = "Gray"
            catchAll = $true
        }
        $menu.options += $options
        
        return $menu | ConvertTo-Json -Depth 5
    }

    static [String] GetDocksMenu() {
        if ($null -eq [DockMap]::dockLocations) { [DockMap]::init() }

        $menu = @{
            title    = "~~ CARGO BOUSSOLE - PORTS ~~ "
            subtitle = "Emplacement : $((Get-Location).Path)"
            color    = "DarkGray"
            options  = @()
        }
        $optionKey = 1
        foreach ($dock in @([DockMap]::dockLocations)) {
            if ($dock) {
                $options = @{
                    key     = ($optionKey++).toString()
                    label   = $dock
                    command = @("cargo sailtodock '$dock'", "exit", "[CargoRenderer]::RenderSailingMenu()")
                    color   = "Green"
                }
                $menu.options += $options
            }
        }
        $options = @{
            key      = "*"
            label    = "Retour navigation (autre touche)"
            command  = @("exit", "[CargoRenderer]::RenderSailingMenu()")
            color    = "Gray"
            catchAll = $true
        }
        $menu.options += $options

        return $menu | ConvertTo-Json -Depth 5
    }

    static [String] GetLoadingMenu() {
        $cargo = [Cargo]::GetInstance()
        $capacity = $cargo.cargoShip.GetCapacity()
        $loadcount = $cargo.cargoShip.payload.count

        $menu = @{
            title    = "~~ CARGO MENU DE CHARGEMENT ~~ "
            subtitle = "Emplacement : $((Get-Location).Path)"
            color    = "DarkRed"
            options  = @()
        }
        $optionKey = 1

        Get-ChildItem -File | ForEach-Object {

            # debug
            # write-Host "SailingMenu - Listing " : $_.Name
         
            # Cas classique
            $label = $_.Name
            $color = "DarkYellow"
            $command = @("cargo load '$label'", "exit", "[CargoRenderer]::RenderLoadingMenu()")

            # Cas plus de place 
            if ($loadcount -ge $capacity) {
                $command = @( "exit", "[CargoRenderer]::RenderLoadingMenu()")
                $color = 'Red'
                $label = "$($label) - plus de place"
            }
            else {
                if ($cargo.cargoShip.isLoaded($_.Name)) {

                    # cas deja chargé
                    $command = @( "exit", "[CargoRenderer]::RenderLoadingMenu()")
                    $color = 'Green'
                    $label = "$($label) - Deja chargé"
                }
            }

            $options = @{
                key     = ($optionKey++).toString()
                label   = $label
                command = $command
                color   = $color
            }
            $menu.options += $options
        }

        if ([Bag]::GetInstance().HasFlag('CanBulkLoad')) {
            $options = @{
                key     = "A"
                label   = "Tout charger"
                command = @("cargo loadmatching '*'", "exit", "[CargoRenderer]::RenderLoadingMenu()")
                color   = "Yellow"
            }
            $menu.options += $options

            $options = @{
                key     = "F"
                label   = "Charger par filtre"
                command = @("cargo loadfilter", "exit", "[CargoRenderer]::RenderLoadingMenu()")
                color   = "Yellow"
            }
            $menu.options += $options
        }
        else {
            $menu.options += [Merchant]::LockedOption('CanBulkLoad', 'Tout charger', 'A')
            $menu.options += [Merchant]::LockedOption('CanBulkLoad', 'Charger par filtre', 'F')
        }

        $options = @{
            key      = "*"
            label    = "Menu Principal (autre touche)"
            command  = @("exit", "[CargoRenderer]::RenderMainMenu()")
            color    = "Gray"
            catchAll = $true
        }
        $menu.options += $options
        
        return $menu | ConvertTo-Json -Depth 5
    }
}

# Class [CargoRenderer] : 
#   RenderLogo()
#   RenderHeader()
#   RenderCargo() 
#   RenderCargoLoad()

Class CargoRenderer {
    static [String[]] $logoname = @(
        " ██████╗ █████╗ ██████╗  ██████╗  ██████╗ "
        "██╔════╝██╔══██╗██╔══██╗██╔════╝ ██╔═══██╗"
        "██║     ███████║██████╔╝██║  ███╗██║   ██║"
        "██║     ██╔══██║██╔══██╗██║   ██║██║   ██║"
        "╚██████╗██║  ██║██║  ██║╚██████╔╝╚██████╔╝"
        " ╚═════╝╚═╝  ╚═╝╚═╝  ╚═╝ ╚═════╝  ╚═════╝ "
    )
    static [String[]] $logoColor = @("White", "Gray", "DarkGray", "DarkGray", "DarkRed", "DarkRed")

    static [void] RenderLogo() {
        write-host ""
        for ($i = 0; $i -lt [CargoRenderer]::logoname.Length; $i++) {
            Write-Host "$([CargoRenderer]::logoname[$i])" -ForegroundColor "$([CargoRenderer]::logoColor[$i])"
        }
    }
    static [void] RenderCargoshipInfo() {
        write-host "_______________________________________________________" -ForegroundColor DarkGray
        write-host "█                                                     █" -ForegroundColor DarkGray
        $cargo = [Cargo]::GetInstance()
        $payload_count = $cargo.cargoShip.payload.count
        $capacity = $cargo.cargoShip.GetCapacity()
        $payload_label = "Cargoship Payload [$($payload_count)/$($capacity)]" 
        Write-host "█ $($payload_label.PadRight(51,' ')) █"  -ForegroundColor DarkGray

        Write-host "█ ~ Oil Price : $(([String] [CargoPrices]::getOilPrice()).PadRight(5,' '))"   -ForegroundColor DarkGray -NoNewLine
        write-host "                                 █" -ForegroundColor DarkGray
        
        write-host "█_____________________________________________________█" -ForegroundColor DarkGray

        [EquipmentRenderer]::Render('cargo')
    }

    static [void] RenderHelp() {
        Write-Host ""
        Write-Host "~~ [AIDE CARGO] ~~" -ForegroundColor Magenta
        Write-Host "cargo                      : menu principal"
        Write-Host "cargo load <fichier>       : charger un fichier"
        Write-Host "cargo loadmatching <motif> : charger par motif (ex. *.pdf) [Grue de chargement]"
        Write-Host "cargo loadfilter           : charger par filtre (saisie du motif) [Grue de chargement]"
        Write-Host "cargo sail <chemin>        : naviguer"
        Write-Host "cargo sailtodock [chemin]  : saut direct vers un port [Boussole de port]"
        Write-Host "cargo deliver              : livrer (zip [Conteneur compresseur], copie [Pavillon de contrebande])"
        Write-Host "cargo list                 : contenu de la cale"
        Write-Host "cargo gear                 : équipement actif"
        Write-Host "cargo help                 : cette aide"
        Write-Host "Bonus passifs : [Prime de route] [Contrat portuaire] [Assurance fret]"
        Write-Host ""
    }

    static [void] RenderDocksMenu() {
        [CargoRenderer]::RenderLogo()
        [CargoRenderer]::RenderCargoshipInfo()
        [Menu]::New(
            [CargoMenu]::GetDocksMenu()
        ).show()
    }
    static [void] RenderMainMenu() {
        
        [CargoRenderer]::RenderLogo()
        wallet
        [CargoRenderer]::RenderCargoshipInfo()
        [Menu]::New(
            [CargoMenu]::GetMainMenu()
        ).show()
    }
    static [void] RenderSailingMenu() {
        [CargoRenderer]::RenderLogo()
        [CargoRenderer]::RenderCargoshipInfo()
        [Menu]::New(
            [CargoMenu]::GetSailingMenu()
        ).show()
    }
    static [void] RenderLoadingMenu() {
        [CargoRenderer]::RenderLogo()
        [CargoRenderer]::RenderCargoshipInfo()
        [Menu]::New(
            [CargoMenu]::GetLoadingMenu()
        ).show()
    }

    static [void] RenderManifest() {
        [CargoRenderer]::RenderLogo()
        [CargoRenderer]::RenderCargoshipInfo()
        
        #  a faire - detail de tout ce qu'il y a dans le payload
        $cargo = [Cargo]::GetInstance()
        $devise = [Wallet]::GetInstance().devise 
        $totalPrice = 0
        Write-Host ""
        Write-Host "~~ [MANIFESTE DE CHARGEMENT] ~~ " -ForegroundColor Magenta
        $cargo.cargoShip.payload | ForEach-Object {
            Write-Host "> " -ForegroundColor DarkMagenta -NoNewLine
            Write-Host "[$($_.filename)](" -ForegroundColor DarkYellow  -NoNewLine
            Write-Host "$(([String] $_.price).PadLeft(5,' '))$($devise)" -ForegroundColor Yellow -NoNewLine
            Write-Host ") / Routes " -ForegroundColor DarkMagenta -NoNewLine
            Write-Host "$(([String] $_.route).PadLeft(5,' '))$($devise)" -ForegroundColor Yellow -NoNewLine
            Write-Host " -> " -ForegroundColor DarkMagenta -NoNewline
            Write-Host "$(([String]$_.getTransportPrice() + $devise).PadLeft(5,' '))" -ForegroundColor White 
            
            $estimate = $_.EstimateBonus()
            $estimateLabel = "prime de route"
            if ([DockMap]::isDock((Get-Location).Path)) { $estimateLabel += " + port" }
            Write-Host ">  bonus estimé ($($estimateLabel)) : " -ForegroundColor DarkMagenta -NoNewLine
            Write-Host "+$($estimate)$($devise)" -ForegroundColor Green

            Write-Host ">  -[ Origine : " -ForegroundColor Magenta -NoNewLine
            Write-Host " $($_.startLocation)" -ForegroundColor Gray -NoNewline
            Write-Host " ]" -ForegroundColor Magenta
            
            Write-Host " "

            $totalPrice += $_.getTransportPrice()

        }
        Write-Host "~~ [FIN DU MANIFESTE] ~~ " -ForegroundColor Magenta
        Write-Host "> Total : " -ForegroundColor DarkRed -NoNewline
        Write-Host "$(([String]$totalPrice + $devise).PadLeft(5,0))" -ForegroundColor White 
        Read-Host " "
         

    }

}
