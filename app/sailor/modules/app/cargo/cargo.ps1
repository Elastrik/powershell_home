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
            "gear" { Show-Equipment -App cargo }
            "help" { [CargoRenderer]::RenderHelp() }
            "sailtodock" { $this.SailToDock($param[1]) }
            "loadmatching" { $this.LoadMatching($param[1]) }
            "loadfilter" { $this.LoadMatching((Read-Host "Motif (ex. *.pdf)")) }

            default { $this.Run('main') }
        }
    }

    # boucle d'ecrans : les options positionnent l'ecran suivant ([CargoMenu]::Go) puis font "exit"
    [void] Run([string] $start) {
        [CargoMenu]::Go($start)
        $from = 'main'   # ecran d'origine du manifeste et de l'aide
        while ($global:sailor_cargo_screen -ne 'quit') {
            $screen = $global:sailor_cargo_screen
            $json = switch ($screen) {
                'sailing' { [CargoMenu]::GetSailingMenu() }
                'docks' { [CargoMenu]::GetDocksMenu() }
                'loading' { [CargoMenu]::GetLoadingMenu() }
                'manifest' { [CargoMenu]::GetManifestMenu($from) }
                'help' { [CargoMenu]::GetHelpMenu($from) }
                'port' { [DockMenu]::main() }
                default { [CargoMenu]::GetMainMenu() }
            }
            $menu = [Menu]::New($json)
            $choice = $menu.Show()
            if ([SailorScreen]::BadNumber($menu, $choice)) { [CargoMenu]::Go($screen) }
            elseif ($screen -eq 'port') {
                # DockMenu ne connait pas cargo : sa cle decide de la suite
                if ($choice -eq 'Q') { [CargoMenu]::Go('quit') }
                else { [CargoMenu]::Go('sailing') }
            }
            if ($global:sailor_cargo_screen -ne $screen) { $from = $screen }
        }
        $global:sailor_cargo_screen = $null
    }

    [void] SailToDock([string] $dest) {
        if (-not [Bag]::GetInstance().HasFlag('CanSailToDock')) {
            Write-Host "[Cargo] Boussole de port requise (CanSailToDock)" -ForegroundColor Red
        }
        elseif (-not $dest) {
            $this.Run('docks')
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
        [Menu]::WriteBody([CargoMenu]::ManifestScreenLines())

        Write-Host "Voulez vous déplacer ces ficheirs vers le répertoire : " -ForegroundColor Yellow
        Write-Host "$((Get-Location).Path) ? " -ForegroundColor Yellow
        
        $confirm = Read-Host "[Y/N]"

        if ($confirm -eq "Y" -or $confirm -eq "y") {

            # modes exclusifs : move (defaut) / zip (CanCompress) / copy (CanSmuggle)
            $bag = [Bag]::GetInstance()
            $mode = 'move'
            if ($bag.HasFlag('CanCompress') -or $bag.HasFlag('CanSmuggle')) {
                switch ([SailorScreen]::Choose([CargoMenu]::DeliveryModeMenu())) {
                    'M' { $mode = 'move' }
                    'Z' { $mode = 'zip' }
                    'C' { $mode = 'copy' }
                    default { return }
                }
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

    

# Class [CargoMenu] : ecrans du menu cargo (JSON + lignes body)

class CargoMenu {
    static [string[]] $logoname = @(
        " ██████╗ █████╗ ██████╗  ██████╗  ██████╗ "
        "██╔════╝██╔══██╗██╔══██╗██╔════╝ ██╔═══██╗"
        "██║     ███████║██████╔╝██║  ███╗██║   ██║"
        "██║     ██╔══██║██╔══██╗██║   ██║██║   ██║"
        "╚██████╗██║  ██║██║  ██║╚██████╔╝╚██████╔╝"
        " ╚═════╝╚═╝  ╚═╝╚═╝  ╚═╝ ╚═════╝  ╚═════╝ "
    )
    static [string[]] $logoColor = @("White", "Gray", "DarkGray", "DarkGray", "DarkRed", "DarkRed")

    # Positionne l'ecran suivant de la boucle Cargo.Run
    static [void] Go([string] $screen) {
        $global:sailor_cargo_screen = $screen
    }

    # commandes d'une option : action eventuelle, ecran suivant ('' : inchange), sortie du menu
    static [string[]] Then([string] $action, [string] $screen) {
        $commands = @()
        if ($action) { $commands += $action }
        if ($screen) { $commands += "[CargoMenu]::Go('$screen')" }
        return $commands + 'exit'
    }

    static [hashtable] Back([string] $label, [string] $screen) {
        $option = [SailorScreen]::Back($label)
        $option.command = [CargoMenu]::Then('', $screen)
        return $option
    }

    # logo, [solde,] cale, prix du petrole, equipement
    static [object[]] HeaderLines([bool] $withWallet) {
        $ship = [Cargo]::GetInstance().cargoShip
        $lines = @()
        for ($i = 0; $i -lt [CargoMenu]::logoname.Length; $i++) {
            $lines += @{ text = [CargoMenu]::logoname[$i]; color = [CargoMenu]::logoColor[$i] }
        }
        if ($withWallet) {
            $lines += ''
            $lines += [SailorScreen]::WalletLines()
        }
        $lines += ''
        $lines += @{ text = "Cargoship Payload [$($ship.payload.count)/$($ship.GetCapacity())]"; color = 'DarkGray' }
        $lines += @{ text = "~ Oil Price : $([CargoPrices]::getOilPrice())"; color = 'DarkGray' }
        $lines += [SailorScreen]::EquipmentLines('cargo')
        return $lines
    }

    # lignes du manifeste (cargo : $raw = $false ; cale de bateau : $raw = $true, sans bonus)
    static [object[]] ManifestLines([object[]] $parcels, [bool] $raw, [string] $emptyMessage) {
        $devise = [Wallet]::GetInstance().devise
        $totalPrice = 0
        $lines = @('', @{ text = '~~ [MANIFESTE DE CHARGEMENT] ~~ '; color = 'Magenta' })
        if ($parcels.Count -eq 0 -and $emptyMessage -ne '') {
            $lines += @{ text = " $emptyMessage"; color = 'DarkGray' }
        }
        foreach ($parcel in $parcels) {
            if ($raw) { $transport = [int][Math]::Round($parcel.price + $parcel.GetRoutePart()) }
            else { $transport = $parcel.getTransportPrice() }
            $lines += @{ segments = @(
                    @{ text = '> '; color = 'DarkMagenta' }
                    @{ text = "[$($parcel.filename)]("; color = 'DarkYellow' }
                    @{ text = "$($parcel.price)$($devise)"; color = 'Yellow' }
                    @{ text = ')/Routes '; color = 'DarkMagenta' }
                    @{ text = "$($parcel.route)"; color = 'Yellow' }
                    @{ text = ' -> '; color = 'DarkMagenta' }
                    @{ text = "$transport$devise"; color = 'White' }
                    @{ text = '-[Origine: '; color = 'Magenta' }
                    @{ text = $parcel.startLocation; color = 'Gray' }
                    @{ text = ']'; color = 'Magenta' }
                ) }

            if (-not $raw) {
                $estimate = $parcel.EstimateBonus()
                $estimateLabel = "prime de route"
                if ([DockMap]::isDock((Get-Location).Path)) { $estimateLabel += " + port" }
                $lines += @{ segments = @(
                        @{ text = ">  bonus estimé ($($estimateLabel)) : "; color = 'DarkMagenta' }
                        @{ text = "+$($estimate)$($devise)"; color = 'Green' }
                    ) }
            }

            $totalPrice += $transport
        }
        $lines += @{ text = '~~ [FIN DU MANIFESTE] ~~ '; color = 'Magenta' }
        $lines += @{ segments = @(
                @{ text = '> Total : '; color = 'DarkRed' }
                @{ text = "$totalPrice$devise".PadLeft(5, ' '); color = 'White' }
            ) }
        return $lines
    }

    # entete + manifeste de la cale (ecran manifeste et livraison)
    static [object[]] ManifestScreenLines() {
        $payload = @([Cargo]::GetInstance().cargoShip.payload)
        return [CargoMenu]::HeaderLines($false) + [CargoMenu]::ManifestLines($payload, $false, '')
    }

    # dossier courant ; prefixe EN_CHANTIER_ devant le nom du dossier s'il est en chantier (affichage seul)
    static [string] LocationLabel() {
        $here = (Get-Location).Path
        if (-not [Fleet]::IsSite($here)) { return $here }
        $parent = Split-Path $here -Parent
        $label = 'EN_CHANTIER_' + (Split-Path $here -Leaf)
        if ($parent) { return Join-Path $parent $label }
        return $label
    }

    static [string] GetMainMenu() {
        $cargo = [Cargo]::GetInstance()

        $options = @(
            @{ key = 'N'; label = "Naviguer"; command = [CargoMenu]::Then('', 'sailing'); color = "White" }
            @{ key = 'C'; label = "Charger"; command = [CargoMenu]::Then('', 'loading'); color = "Yellow" }
            @{ key = 'L'; label = "Manifeste de chargement"; command = [CargoMenu]::Then('', 'manifest'); color = "White" }
        )

        if ($cargo.cargoShip.payload.count -gt 0) {
            $options += [CargoMenu]::DeliverOption()
        }

        $options += @{ key = '?'; label = "Aide"; command = [CargoMenu]::Then('', 'help'); color = "Cyan" }
        $options += [CargoMenu]::Back('Quitter', 'quit')

        return [SailorScreen]::Json("~~ CARGO MENU PRINCIPAL~~", "Transport de fichier - ", "DarkGray", $options, [CargoMenu]::HeaderLines($true))
    }

    static [hashtable] DeliverOption() {
        $commands = @('cargo deliver', '[SailorScreen]::Pause()') + [CargoMenu]::Then('', 'main')
        return @{ key = 'D'; label = "Décharger"; command = $commands; color = "DarkYellow" }
    }

    static [string] GetSailingMenu() {
        $cargo = [Cargo]::GetInstance()
        $options = @()
        $optionKey = 1

        if ([Bag]::GetInstance().HasFlag('CanShowMap')) {
            $options += @{ key = "M"; label = "Afficher la carte"; command = [CargoMenu]::Then('dock', ''); color = "DarkYellow" }
        }
        else {
            $options += [Merchant]::LockedOption('CanShowMap', 'Afficher la carte', 'M')
        }

        if ([Bag]::GetInstance().HasFlag('CanSailToDock')) {
            $options += @{ key = "G"; label = "Boussole : naviguer vers un port"; command = [CargoMenu]::Then('', 'docks'); color = "Cyan" }
        }
        else {
            $options += [Merchant]::LockedOption('CanSailToDock', 'Naviguer vers un port', 'G')
        }

        $options += @{ key = "B"; label = "Demi-tour (..)"; command = [CargoMenu]::Then('Set-Location ..', ''); color = "Blue" }

        # a la racine d'un lecteur : une option par autre lecteur FileSystem pret (route comptee par Sail)
        $curPath = (Get-Location).Path
        if ($curPath -match '^[A-Za-z]:\\?$') {
            $curDrive = $curPath.Substring(0, 1).ToUpper()
            foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
                if (-not $d.IsReady) { continue }
                $letter = $d.Name.Substring(0, 1).ToUpper()
                if ($letter -eq $curDrive) { continue }
                $options += @{
                    key     = "$($letter):"
                    label   = "Lecteur $($d.Name)"
                    command = [CargoMenu]::Then("cargo sail '$($d.Name)'", '')
                    color   = "Blue"
                }
            }
        }

        $detect = [Reef]::CanDetect()
        foreach ($dir in @(Get-ChildItem -Directory)) {
            $location = $dir.FullName
            if ([DockMap]::isDock($location)) {
                $label = "$($dir.Name) [PORT]"
                $color = "Green"
            }
            elseif ($detect -and [Reef]::IsReef($location)) {
                $label = "$($dir.Name) [RÉCIF]"
                $color = "DarkCyan"
            }
            else {
                $label = $dir.Name
                $color = "Blue"
            }
            $options += @{
                key     = ($optionKey++).toString()
                label   = $label
                command = [CargoMenu]::Then("cargo sail '$($location.Replace("'", "''"))'", '')
                color   = $color
            }
        }

        if ([DockMap]::isDock((Get-Location).Path)) {
            $options += @{ key = "P"; label = "Aller au port"; command = [CargoMenu]::Then('', 'port'); color = "Green" }
        }
        elseif ([Bag]::GetInstance().HasFlag('CanSetDock')) {
            $options += @{ key = "S"; label = "Poser un quai d'appoint"; command = [CargoMenu]::Then('setdock', ''); color = "DarkGreen" }
        }
        else {
            $options += [Merchant]::LockedOption('CanSetDock', "Poser un quai d'appoint", 'S')
        }

        if ($detect) {
            $nbReefs = [Reef]::Count((Get-Location).Path)
            if ($nbReefs -gt 0) {
                $options += @{ key = "R"; label = "Briser un récif ($nbReefs)"; command = [CargoMenu]::Then('Reef', ''); color = "DarkCyan" }
            }
        }
        else {
            $options += [Merchant]::LockedOption('CanBreakReefs', 'Briser un récif', 'R')
        }

        $options += @{ key = "C"; label = "Charger"; command = [CargoMenu]::Then('', 'loading'); color = "Yellow" }
        $options += @{ key = "L"; label = "Manifeste de chargement"; command = [CargoMenu]::Then('', 'manifest'); color = "White" }

        if ($cargo.cargoShip.payload.count -gt 0) {
            $options += [CargoMenu]::DeliverOption()
        }
        $options += [CargoMenu]::Back('Menu principal', 'main')

        return [SailorScreen]::Json("~~ CARGO MENU NAVIGATION ~~ ", "Emplacement : $([CargoMenu]::LocationLabel())", "DarkGray", $options, [CargoMenu]::HeaderLines($false))
    }

    static [string] GetDocksMenu() {
        if ($null -eq [DockMap]::dockLocations) { [DockMap]::init() }

        $options = @()
        $optionKey = 1
        foreach ($dock in @([DockMap]::dockLocations)) {
            if ($dock) {
                $options += @{
                    key     = ($optionKey++).toString()
                    label   = $dock
                    command = [CargoMenu]::Then("cargo sailtodock '$($dock.Replace("'", "''"))'", 'sailing')
                    color   = "Green"
                }
            }
        }
        $options += [CargoMenu]::Back('Retour navigation', 'sailing')

        return [SailorScreen]::Json("~~ CARGO BOUSSOLE - PORTS ~~ ", "Emplacement : $([CargoMenu]::LocationLabel())", "DarkGray", $options, [CargoMenu]::HeaderLines($false))
    }

    static [string] GetLoadingMenu() {
        $cargo = [Cargo]::GetInstance()
        $capacity = $cargo.cargoShip.GetCapacity()
        $loadcount = $cargo.cargoShip.payload.count

        $options = @()
        $optionKey = 1

        foreach ($file in @(Get-ChildItem -File)) {

            # Cas classique
            $label = $file.Name
            $color = "DarkYellow"
            $action = "cargo load '$($label.Replace("'", "''"))'"

            # Cas plus de place
            if ($loadcount -ge $capacity) {
                $action = ''
                $color = 'Red'
                $label = "$($label) - plus de place"
            }
            elseif ($cargo.cargoShip.isLoaded($file.Name)) {
                # cas deja chargé
                $action = ''
                $color = 'Green'
                $label = "$($label) - Deja chargé"
            }

            $options += @{
                key     = ($optionKey++).toString()
                label   = $label
                command = [CargoMenu]::Then($action, '')
                color   = $color
            }
        }

        if ([Bag]::GetInstance().HasFlag('CanBulkLoad')) {
            $options += @{ key = "A"; label = "Tout charger"; command = [CargoMenu]::Then("cargo loadmatching '*'", ''); color = "Yellow" }
            $options += @{ key = "F"; label = "Charger par filtre"; command = [CargoMenu]::Then('cargo loadfilter', ''); color = "Yellow" }
        }
        else {
            $options += [Merchant]::LockedOption('CanBulkLoad', 'Tout charger', 'A')
            $options += [Merchant]::LockedOption('CanBulkLoad', 'Charger par filtre', 'F')
        }

        $options += [CargoMenu]::Back('Menu principal', 'main')

        return [SailorScreen]::Json("~~ CARGO MENU DE CHARGEMENT ~~ ", "Emplacement : $([CargoMenu]::LocationLabel())", "DarkRed", $options, [CargoMenu]::HeaderLines($false))
    }

    static [string] GetManifestMenu([string] $from) {
        return [SailorScreen]::Json("~~ CARGO MANIFESTE ~~", "Emplacement : $([CargoMenu]::LocationLabel())", "DarkGray", @([CargoMenu]::Back('Retour', $from)), [CargoMenu]::ManifestScreenLines())
    }

    static [string] GetHelpMenu([string] $from) {
        $lines = @(
            "Principe : charger des fichiers (colis), naviguer vers un autre dossier, puis decharger."
            "Le fichier est deplace dans le dossier courant et paye selon la distance."
            "Touches : N naviguer, C charger, R briser un récif, L manifeste, D decharger (si la cale n'est pas vide)."
        ) + [CargoRenderer]::HelpLines()
        return [SailorScreen]::Json("~~ AIDE CARGO ~~", "Aide", "Cyan", @([CargoMenu]::Back('Retour', $from)), $lines)
    }

    # mode de livraison (Q : pas de livraison)
    static [string] DeliveryModeMenu() {
        $bag = [Bag]::GetInstance()
        $options = @(@{ key = 'M'; label = 'Move'; command = 'exit'; color = 'White' })
        if ($bag.HasFlag('CanCompress')) { $options += @{ key = 'Z'; label = 'Zip (+20 %)'; command = 'exit'; color = 'Green' } }
        if ($bag.HasFlag('CanSmuggle')) { $options += @{ key = 'C'; label = 'Copie (gain ÷ 2)'; command = 'exit'; color = 'Yellow' } }
        $options += [SailorScreen]::Back('Annuler')
        return [SailorScreen]::Json('~~ MODE DE LIVRAISON ~~', 'Choisir le mode de livraison', 'Cyan', $options, @())
    }
}

# Class [CargoRenderer] : aide console (cargo help)

class CargoRenderer {

    static [object[]] HelpLines() {
        return @(
            ''
            @{ text = '~~ [AIDE CARGO] ~~'; color = 'Magenta' }
            "cargo                      : menu principal"
            "cargo load <fichier>       : charger un fichier"
            "cargo loadmatching <motif> : charger par motif (ex. *.pdf) [Grue de chargement]"
            "cargo loadfilter           : charger par filtre (saisie du motif) [Grue de chargement]"
            "cargo sail <chemin>        : naviguer"
            "cargo sailtodock [chemin]  : saut direct vers un port [Boussole de port]"
            "cargo deliver              : livrer (zip [Conteneur compresseur], copie [Pavillon de contrebande])"
            "cargo list                 : contenu de la cale"
            "cargo gear                 : équipement actif"
            "cargo help                 : cette aide"
            "Bonus passifs : [Prime de route] [Contrat portuaire] [Assurance fret]"
            ''
        )
    }

    static [void] RenderHelp() {
        [Menu]::WriteBody([CargoRenderer]::HelpLines())
    }
}
