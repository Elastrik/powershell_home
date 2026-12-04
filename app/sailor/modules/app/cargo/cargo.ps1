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
        $site = [Fleet]::IsSite((Get-Location).Path)
        if ($site) {
            Write-Host "Dossier en chantier (bateau $site)" -ForegroundColor Red
            return
        }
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
        $site = [Fleet]::IsSite((Get-Location).Path)
        if ($site) {
            Write-Host "Dossier en chantier (bateau $site)" -ForegroundColor Red
            return
        }
        if (-not $param) {
            write-host "[Cargo].Load() - no parameter"  
        }
        else {

            if (Test-Path -LiteralPath $param) {
                if (-not $this.cargoShip.Load($param)) {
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

            if (Test-Path -LiteralPath $param) {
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

    [bool]      $delivered = $false

    Parcel([String] $filename) {
        $file = Get-Item -LiteralPath $filename -ErrorAction SilentlyContinue
        if ($null -eq $file -or $file.PSIsContainer) {
            throw "[Parcel] File $($filename) not found"
        }
        $this.Init([System.IO.FileInfo] $file)
    }

    Parcel([System.IO.FileInfo] $file) {
        $this.Init($file)
    }

    hidden [void] Init([System.IO.FileInfo] $file) {
        $this.startLocation = $file.FullName
        $this.filename = $file.Name
        $this.length = $file.Length

        $this.price = [math]::Ceiling($this.Length / 1MB / 10)
        if ($this.price -eq 0) { $this.price = 1 }

        $this.route = 0
    }

    [bool] StillThere() {

        # debug
        # write-host "[Parcel] Stillthere() - $($this.startLocation)"
        
        $stillthere = Test-Path -LiteralPath $this.startLocation
        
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
        $this.delivered = $false

        if (-not $this.stillThere()) {
            # colis perdu : retire de la cale dans tous les cas
            $this.delivered = $true
            if ($bag.HasFlag('CargoInsurance')) {
                $totalGain = $this.price
                $this.feedback.Add("Assurance fret : colis perdu remboursé (+$($totalGain)$($devise))")
            }
        }
        else {
            $here = (Get-Location).Path.TrimEnd('\', '/')
            $sourceDir = ([System.IO.Path]::GetDirectoryName($this.startLocation)).TrimEnd('\', '/')
            if ([string]::Equals($here, $sourceDir, [System.StringComparison]::OrdinalIgnoreCase)) {
                $this.feedback.Add("Livraison refusée : le dossier de destination est le dossier source")
                return 0
            }

            $atDock = [DockMap]::isDock((Get-Location).Path)
            $totalGain = [int][Math]::Round($this.Compute($mode, $atDock))

            $ok = $false
            switch ($mode) {
                'zip' { $ok = $this.Zip() }
                'copy' { $ok = $this.Copy() }
                default { $ok = $this.Move() }
            }
            if (-not $ok) { return 0 }
            $this.delivered = $true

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

    [bool] Move() {
        try {
            Move-Item -LiteralPath $this.startLocation -Destination (Get-Location).Path -ErrorAction Stop
            return $true
        }
        catch {
            $this.feedback.Add("Echec du déplacement : $($_.Exception.Message)")
            return $false
        }
    }

    [bool] Zip() {
        $dest = Join-Path (Get-Location).Path "$($this.filename).zip"
        if (Test-Path -LiteralPath $dest) {
            $this.feedback.Add("Echec : l'archive existe déjà ($($dest))")
            return $false
        }
        try {
            Compress-Archive -LiteralPath $this.startLocation -DestinationPath $dest -ErrorAction Stop
        }
        catch {
            $this.feedback.Add("Echec de la compression : $($_.Exception.Message)")
            return $false
        }
        try {
            Remove-Item -LiteralPath $this.startLocation -Force -ErrorAction Stop
        }
        catch {
            $this.feedback.Add("Archive créée mais source non supprimée : $($_.Exception.Message)")
        }
        return $true
    }

    [bool] Copy() {
        try {
            Copy-Item -LiteralPath $this.startLocation -Destination (Get-Location).Path -ErrorAction Stop
            return $true
        }
        catch {
            $this.feedback.Add("Echec de la copie : $($_.Exception.Message)")
            return $false
        }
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
            if ($this.Load([System.IO.FileInfo] $file)) { $count++ }
        }
        return $count
    }

    [void] SailToDock([string] $dest) {
        if (Test-Path -LiteralPath $dest) {
            $full = (Resolve-Path -LiteralPath $dest).Path
            if (-not [DockMap]::isDock($full)) {
                Write-host "[Cargoship] SailToDock() - not a dock : $dest"
                return
            }
            $segments = [DockMap]::PathDistance((Get-Location).Path, $full)
            foreach ($p in $this.payload) { $p.route += $segments }
            Set-Location -LiteralPath $dest
        }
        else {
            Write-host "[Cargoship] SailToDock() - location not found : $dest"
        }
    }

    [bool] Load([String] $filename) {
        $file = Get-Item -LiteralPath $filename -ErrorAction SilentlyContinue
        if ($null -eq $file -or $file.PSIsContainer) {
            Write-Host "[Cargoship] Load() - file not found : $($filename)" -ForegroundColor Red
            return $false
        }
        return $this.Load([System.IO.FileInfo] $file)
    }

    [bool] Load([System.IO.FileInfo] $file) {
        if ($this.isLoaded($file.FullName)) { return $false }

        if ($this.payload.count -ge $this.GetCapacity()) {
            Write-Host "[Cargoship] cannot load - max capacity reached : $($this.GetCapacity())" -ForegroundColor Red
            return $false
        }
        try {
            $this.payload.add([Parcel]::New($file))
        }
        catch {
            Write-Host "[Cargoship] Load() - $($_.Exception.Message)" -ForegroundColor Red
            return $false
        }
        return $true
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
        foreach ($parcel in @($this.payload)) {
            $parcelGain = $parcel.Deliver($mode)
            foreach ($line in $parcel.feedback) { $this.feedback.Add("[$($parcel.filename)] $($line)") }

            #  on retire et credite uniquement les colis livres
            if ($parcel.delivered) {
                $gain += $parcelGain
                [void] $this.payload.Remove($parcel)
            }
        }

        return $gain
    }

    [void] Sail([String] $location) {
        if (Test-Path -LiteralPath $location) {
            $segments = [DockMap]::PathDistance((Get-Location).Path, (Resolve-Path -LiteralPath $location).Path)
            if ($segments -gt 0) {
                foreach ($p in $this.payload) { $p.route += $segments }
            }
            Set-Location -LiteralPath $location
        }
        else {
            Write-host "[Cargoship] Sail() - location not found : $location"
        }
    }


    [bool] isLoaded([String] $filename) {
        if ([System.IO.Path]::IsPathRooted($filename)) { $full = $filename }
        else { $full = Join-Path (Get-Location).Path $filename }
        $full = [System.IO.Path]::GetFullPath($full)
        foreach ($p in $this.payload) {
            if ([string]::Equals($p.startLocation, $full, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
        return $false
    }

}

    

# Class [CargoMenu] : 
# - static [String] GetMainMenu)([Cargo] $cargo) {}
# - static [String] GetSailingMenu([Cargo] $cargo) {}
# - static [String] GetLoadMenu([Cargo] $cargo) {}
# 

class CargoMenu {

    # dossier courant ; prefixe EN_CHANTIER_ devant le nom du dossier s'il est en chantier (affichage seul)
    static [string] LocationLabel() {
        $here = (Get-Location).Path
        if (-not [Fleet]::IsSite($here)) { return $here }
        $parent = Split-Path $here -Parent
        $label = 'EN_CHANTIER_' + (Split-Path $here -Leaf)
        if ($parent) { return Join-Path $parent $label }
        return $label
    }

    static [String] GetMainMenu() {

        $cargo = [Cargo]::GetInstance()

        $menu = @{
            title    = "~~ CARGO MENU PRINCIPAL~~"
            subtitle = "Transport de fichier - "
            color    = "DarkGray"
            options  = @()
        }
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
            key     = "?"
            label   = "Aide"
            command = @("exit", "[CargoMenu]::ShowHelp()", "[CargoRenderer]::RenderMainMenu()")
            color   = "Cyan"
        }
        $menu.options += $options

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

    static [void] ShowHelp() {
        Write-Host ""
        Write-Host "~~ AIDE CARGO ~~" -ForegroundColor Cyan
        Write-Host "Principe : charger des fichiers (colis), naviguer vers un autre dossier, puis decharger."
        Write-Host "Le fichier est deplace dans le dossier courant et paye selon la distance."
        Write-Host "Touches : N naviguer, C charger, R briser un récif, L manifeste, D decharger (si la cale n'est pas vide)."
        [CargoRenderer]::RenderHelp()
        Read-Host 'Entree pour continuer' | Out-Null
    }
    static [String] GetSailingMenu() {
        $cargo = [Cargo]::GetInstance()

        $menu = @{
            title    = "~~ CARGO MENU NAVIGATION ~~ "
            subtitle = "Emplacement : $([CargoMenu]::LocationLabel())"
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

        
        $detect = [Reef]::CanDetect()
        Get-ChildItem -Directory | ForEach-Object {

            $location = $_.FullName
            if ([DockMap]::isDock($location)) {
                $label = "$($_.Name) [PORT]"
                $color = "Green"
            }
            elseif ($detect -and [Reef]::IsReef($location)) {
                $label = "$($_.Name) [RÉCIF]"
                $color = "DarkCyan"
            }
            else {
                $label = $_.Name
                $color = "Blue"
            }
            $options = @{
                key     = ($optionKey++).toString()
                label   = $label
                command = @("cargo sail '$($location.Replace("'", "''"))'", "exit", "[CargoRenderer]::RenderSailingMenu()")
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

        if ($detect) {
            $nbReefs = [Reef]::Count((Get-Location).Path)
            if ($nbReefs -gt 0) {
                $menu.options += @{
                    key     = "R"
                    label   = "Briser un récif ($nbReefs)"
                    command = @("exit", "Reef", "[CargoRenderer]::RenderSailingMenu()")
                    color   = "DarkCyan"
                }
            }
        }
        else {
            $menu.options += [Merchant]::LockedOption('CanBreakReefs', 'Briser un récif', 'R')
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
            subtitle = "Emplacement : $([CargoMenu]::LocationLabel())"
            color    = "DarkGray"
            options  = @()
        }
        $optionKey = 1
        foreach ($dock in @([DockMap]::dockLocations)) {
            if ($dock) {
                $options = @{
                    key     = ($optionKey++).toString()
                    label   = $dock
                    command = @("cargo sailtodock '$($dock.Replace("'", "''"))'", "exit", "[CargoRenderer]::RenderSailingMenu()")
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
            subtitle = "Emplacement : $([CargoMenu]::LocationLabel())"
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
            $command = @("cargo load '$($label.Replace("'", "''"))'", "exit", "[CargoRenderer]::RenderLoadingMenu()")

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
            Write-Host "$(([String] $_.route).PadLeft(5,' '))" -ForegroundColor Yellow -NoNewLine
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
        Write-Host "$(([String]$totalPrice + $devise).PadLeft(5,' '))" -ForegroundColor White 
        Read-Host " "
         

    }

}
