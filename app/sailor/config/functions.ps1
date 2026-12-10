############
# modules  #
############

# dependance app -> core economy (wallet, bag, merchant)
if (-not ('Wallet' -as [type])) {
    Write-Warning "app sailor : core economy requis (a placer dans core.txt)"
    return
}

# catalogue de jeu et couleurs des rayons (enregistrement seul, sans acces base)
Add-EconomyCatalog -Name 'sailor' -Path $global:sailor_catalog_path -CategoryColors @{ sailor = 'White'; bigfish = 'Cyan'; cargo = 'DarkYellow'; dock = 'Green'; shortcut = 'Magenta' }

### core
# sailordb
$sailordb_class = Join-Path $global:sailor_db_module_path "sailordb.ps1"
. $sailordb_class
$global:sailor_db = $null

# settings
$settings_class = Join-Path $global:sailor_settings_path "settings.ps1"
. $settings_class

# screen : aides des menus (avant dockMap, reef et les app)
$screen_class = Join-Path $global:sailor_screen_path "screen.ps1"
. $screen_class

# wallet (core economy ; enveloppe joueur)
function Wallet() {
    [Fleet]::NotifyOnce()

    Show-Wallet
}


# bag (core economy ; enveloppe joueur)
function Bag {
    [Fleet]::NotifyOnce()

    Show-Bag
}


# merchant (core economy ; enveloppe joueur)
function Merchant {
    param([string]$Category)

    [Fleet]::NotifyOnce()

    Show-Merchant -Category $Category
}

# dock
$dock_class = Join-Path $global:sailor_dock_path "dockMap.ps1"
. $dock_class

function Dock {
    [DockMapMenu]::Show()
}

# fleet (apres dockMap et wallet)
$fleet_class = Join-Path $global:sailor_fleet_path "fleet.ps1"
. $fleet_class
$global:sailor_fleet = $null
$global:sailor_fleet_notified = $false

# dependance app -> core scheduler (job de flotte) : avertissement seul, le reste du jeu fonctionne
if (-not [Fleet]::HasScheduler()) {
    Write-Warning "app sailor : core scheduler requis, la flotte n'avance pas seule. Pour corriger : $([Fleet]::SchedulerHint())."
}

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

    [ReefMenu]::Run()
}

function setDock {
  
    if (-not [Bag]::GetInstance().HasFlag('CanSetDock')) {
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

# Exempter le repertoire des logs du scheduler (chemin potentiellement sous un depot git)
# Ajoute le chemin courant ET le chemin par defaut (migration eventuelle vers un chemin hors-repo)
if ('FleetGuard' -as [type]) {
    $_sched_paths = @(
        [string]$global:scheduler_logs,
        (Join-Path $global:persistent_data "scheduler/logs")
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique
    foreach ($_sp in $_sched_paths) {
        if ([FleetGuard]::AllowedOverride -notcontains $_sp) {
            [FleetGuard]::AllowedOverride += $_sp
        }
    }
    Remove-Variable _sched_paths, _sp -ErrorAction SilentlyContinue
}
