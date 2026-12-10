# instances (singletons, remplies par GetInstance)
$global:economy_db       = $null
$global:economy_bank     = $null
$global:economy_wallet   = $null
$global:economy_bag      = $null
$global:economy_merchant = $null

# API publique (points d'entree d'affichage et accesseurs)
function Show-Wallet {
    [Menu]::WriteBody(@(@{ text = 'WALLET'; color = 'Cyan' }) + [EconomyLines]::Wallet())
}

function Show-Bag {
    [Menu]::WriteBody(@('', @{ text = 'INVENTAIRE'; color = 'Cyan' }) + [EconomyLines]::Bag([Bag]::GetInstance()) + @(''))
}

function Show-Equipment {
    param([Parameter(Mandatory)][string]$App)
    [Menu]::WriteBody(@('', @{ text = 'ÉQUIPEMENT ACTIF'; color = 'Cyan' }) + [EconomyLines]::Equipment($App) + @(''))
}

# Lignes "body" de menu, pour les apps (aucun affichage)
function Get-EconomyWalletLines {
    [EconomyLines]::Wallet()
}

function Get-EconomyBagLines {
    [EconomyLines]::Bag([Bag]::GetInstance())
}

function Get-EconomyEquipmentLines {
    param([Parameter(Mandatory)][string]$App)
    [EconomyLines]::Equipment($App)
}

function Get-Wallet {
    [Wallet]::GetInstance()
}

function Get-Bag {
    [Bag]::GetInstance()
}

function Show-Bank {
    [BankMenu]::Run()
}

function Get-Bank {
    [Bank]::GetInstance()
}

# Enregistrements en memoire, sans acces base ; un meme nom remplace l'entree.
# Preview recoit le code du compte et renvoie des lignes ; Execute recoit le code.
function Register-AccountCloseHook {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][scriptblock]$Preview,
        [Parameter(Mandatory)][scriptblock]$Execute
    )
    $global:economy_close_hooks[$Name] = @{ Preview = $Preview; Execute = $Execute }
}

# Value recoit (actif, quantite) et renvoie la valeur en centimes, ou $null si l'actif n'est pas le sien
function Register-AccountValuer {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][scriptblock]$Value
    )
    $global:economy_valuers[$Name] = $Value
}

# Ecritures d'une app (Body, dans Store.InTx) + mouvement wallet : tout ou rien.
# Amount en unites du wallet, signe (negatif = debit) ; Body ne renvoie rien.
function Invoke-EconomyLinked {
    param(
        [Parameter(Mandatory)][object]$Store,
        [Parameter(Mandatory)][long]$Amount,
        [Parameter(Mandatory)][scriptblock]$Body,
        [Parameter(Mandatory)][string]$Label
    )
    $w = [Wallet]::GetInstance()
    if ($Amount -lt 0 -and [long]$w.valeur -lt -$Amount) { throw "Solde insuffisant : $(-$Amount) $($w.devise) requis (solde $($w.valeur) $($w.devise))" }

    # Hashtable : GetNewClosure copie les variables, un booleen ne remonterait pas.
    $state = @{ posted = $false }
    $tx = {
        & $Body
        # mouvement economy en dernier : son echec annule la transaction de l'app
        if ($Amount -ne 0) { $w.AddValue($Amount) }
        $state.posted = $true
    }.GetNewClosure()
    try {
        $Store.InTx($tx)
    }
    catch {
        $err = $_
        # mouvement passe mais COMMIT de l'app refuse : compensation
        if ($state.posted -and $Amount -ne 0) {
            try { $w.AddValue(-$Amount) }
            catch {
                $comp = $_.Exception.Message
                try { $w.Reload() } catch {}
                $verb = if ($Amount -lt 0) { 'recréditer' } else { 'débiter' }
                throw "$Label annulé ($($err.Exception.Message)) mais compensation impossible : $([Math]::Abs($Amount)) $($w.devise) à $verb ($comp)"
            }
        }
        $w.Reload()
        throw $err
    }
}

# Compte lie a la cle (defaut : wallet)
function Get-EconomyAccount {
    param([Parameter(Mandatory)][string]$Key)
    [Bank]::GetInstance().Resolve($Key)
}
function Show-Merchant {
    param(
        [string]$Category,
        [string]$App   # ajoute l'équipement actif de l'app aux écrans
    )

    $merchant = [Merchant]::GetInstance()

    # Écran d'un rayon : reste ouvert jusqu'à Q / Échap
    $showShelf = {
        param([string]$Shelf, [bool]$Root)
        while ($true) {
            $items = @($merchant.ShelfItems($Shelf))
            $choice = [Menu]::new($merchant.GetJsonMenu($Shelf, $App, $Root)).Show()
            if ($choice -notmatch '^\d+$') { return }
            $n = 0
            if (-not [int]::TryParse($choice, [ref]$n) -or $n -lt 1 -or $n -gt $items.Count) {
                [Merchant]::Notice('Numéro invalide.', 'Red')
            }
            elseif (-not $items[$n - 1].isAffordable()) {
                [Merchant]::Notice('Solde insuffisant.', 'Red')
            }
            else {
                [Merchant]::MerchantInspect($items[$n - 1].name)
            }
        }
    }

    if ($Category) {
        & $showShelf $Category $true
        return
    }

    # Menu racine des rayons
    while ($true) {
        $cats = @($merchant.GetCategories())
        $choice = [Menu]::new($merchant.GetShelvesMenu($App)).Show()
        if ($choice -eq '?') {
            [Menu]::new([Merchant]::HelpMenu()).Show() | Out-Null
            continue
        }
        if ($choice -notmatch '^\d+$') { return }
        $n = 0
        if (-not [int]::TryParse($choice, [ref]$n) -or $n -gt $cats.Count) {
            [Merchant]::Notice('Numéro invalide.', 'Red')
        }
        elseif ($n -eq 0) {
            & $showShelf '' $false
        }
        else {
            & $showShelf $cats[$n - 1].Name $false   # 'divers' = categorie vide (NormCat)
        }
    }
}
function Add-EconomyCatalog {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Path,
        [hashtable]$CategoryColors
    )
    # enregistrement seul, sans acces base : le semis a lieu au premier GetInstance()
    $global:economy_catalog_sources = @($global:economy_catalog_sources | Where-Object { $_.Name -ne $Name }) + @(@{ Name = $Name; Path = $Path })
    if ($CategoryColors) {
        foreach ($k in $CategoryColors.Keys) { $global:economy_category_colors[[string]$k] = [string]$CategoryColors[$k] }
    }
    # base deja ouverte dans cette session : on seme tout de suite
    if ($null -ne $global:economy_db) { $global:economy_db.SeedCatalogs() }
}