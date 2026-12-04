############
# modules  #
############

### core
# sailordb
$sailordb_class = Join-Path $global:sailor_db_module_path "sailordb.ps1"
. $sailordb_class
$global:sailor_db = $null

# settings
$settings_class = Join-Path $global:sailor_settings_path "settings.ps1"
. $settings_class

# wallet
$wallet_class = Join-Path $global:sailor_wallet_path "wallet.ps1"
. $wallet_class


$global:sailor_wallet = $null

function Wallet() {
    [Fleet]::NotifyOnce()

    [WalletRenderer]::RenderWallet()
}


# bag
$bag_class = Join-Path $global:sailor_bag_path "bag.ps1"
. $bag_class
$global:sailor_bag = $null
function Bag {


    $bag = [Bag]::GetInstance()
    

    $renderer = [BagRenderer]::new()
    $renderer.RenderBag($bag)
}


# merchant
$merchant_class = Join-Path $global:sailor_merchant_path "merchant.ps1"
. $merchant_class

$global:sailor_merchant = $null
function Merchant {
    param([string]$App)

    $merchant = [Merchant]::GetInstance()

    # Liste d'un rayon : boucle tant qu'un achat (choix numerique) est fait
    $showShelf = {
        param([string]$Category)
        $menu = [Menu]::new($merchant.GetJsonMenu($Category))
        $choice = $menu.Show()
        while ($choice -match '^\d+$') {
            $menu = [Menu]::new($merchant.GetJsonMenu($Category))
            $choice = $menu.Show()
        }
    }

    if ($App) {
        & $showShelf $App
        return
    }

    # Menu racine des rayons
    do {
        $menu = [Menu]::new($merchant.GetShelvesMenu())
        $choice = $menu.Show()
        if ($choice -eq '?') { [Merchant]::ShowHelp() }
        if ($choice -match '^\d+$') {
            if ($choice -eq "0") {
                & $showShelf ""
            }
            else {
                $cats = @($merchant.GetCategories())
                $idx = [int]$choice - 1
                if ($idx -ge 0 -and $idx -lt $cats.Count) { & $showShelf $cats[$idx].Name }  # 'divers' = categorie vide (NormCat)
            }
        }
    } while ($choice -match '^\d+$' -or $choice -eq '?')
}

# dock
$dock_class = Join-Path $global:sailor_dock_path "dockMap.ps1"
. $dock_class

function Dock {
    [DockMapRenderer]::RenderDockMap()
}

# fleet (apres dockMap et wallet)
$fleet_class = Join-Path $global:sailor_fleet_path "fleet.ps1"
. $fleet_class
$global:sailor_fleet = $null
$global:sailor_fleet_notified = $false

# reef / Briseroc (apres bag, wallet, dockMap, fleet)
$reef_class = Join-Path $global:sailor_reef_path "reef.ps1"
. $reef_class

function Reef {
    if (-not [Reef]::CanDetect()) {
        Write-Host "Il vous faut un Briseroc (marchand)." -ForegroundColor Red
        return
    }
    if ([Reef]::Count((Get-Location).Path) -eq 0) {
        Write-Host "Aucun récif ici." -ForegroundColor DarkGray
        Start-Sleep -Milliseconds 800
        return
    }
    # boucle : on peut briser plusieurs recifs a la suite
    do {
        $choice = [Menu]::new([ReefMenu]::Menu()).Show()
    } while ($choice -match '^\d+$' -and [Reef]::Count((Get-Location).Path) -gt 0)
}

function setDock {
  
    if (-not [Bag]::GetInstance().CanSetDock()) {
        Write-Host "Vous ne pouvez pas poser de port pour le moment (verrouillé)." -ForegroundColor Red
        return
    }
    if ([DockMap]::isDock((Get-Location).Path)) {
        Write-Host "Il y a deja un port ici" -ForegroundColor Red
    
    }
    else {
        $currentPath = (Get-Location).Path
        [DockMap]::addDock($currentPath) 
        Write-Host "Nouveau dock : $currentPath" -ForegroundColor Yellow
    }
}



### app
# bigfish
$bigfish_class = Join-Path $global:sailor_bigfish_path  "bigfish.ps1" 
. $bigfish_class

# - fonction associées
$global:sailor_bigfish_instance = $null
function bigfish {
    [Fleet]::NotifyOnce()
    [BigFish]::GetInstance().Execute($args)
}


# cargo
$cargo_app = Join-Path $global:sailor_cargo_path  "cargo.ps1" 
. $cargo_app

$global:sailor_cargo = $null 
function cargo () {
    [Fleet]::NotifyOnce()
    $cargo = [Cargo]::getInstance()
    # command controler
    $cargo.Execute($args)
}


# shortcut
$shortcut_app = Join-Path $global:sailor_shortcut_path "shortcut.ps1"
. $shortcut_app

$global:sailor_shortcut = $null
function shortcut {
    [Shortcut]::GetInstance().Execute($args)
}


# shipyard (workers de la flotte ; apres fleet, bigfish, cargo)
$shipyard_app = Join-Path $global:sailor_shipyard_path "shipyard.ps1"
. $shipyard_app

# chantier / sailor (apres shipyard)
function chantier {
    [Fleet]::NotifyOnce()
    [ShipyardMenu]::new().Run()
}

function sailor {
    [Fleet]::NotifyOnce()
    [SailorMenu]::Run()
}
