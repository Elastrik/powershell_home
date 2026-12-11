# Aides communes aux ecrans sailor (menus en mode select, contenu dans le body)
class SailorScreen {

    # JSON d'un menu select ; body : lignes au format [MenuLine]
    static [string] Json([string] $title, [string] $subtitle, [string] $color, [object[]] $options, [object[]] $body) {
        $menu = @{
            title    = $title
            subtitle = $subtitle
            color    = $color
            mode     = 'select'
            body     = $body
            options  = $options
        }
        return ($menu | ConvertTo-Json -Depth 6)
    }

    # option de sortie d'un ecran : Q, aussi choisie par Echap
    static [hashtable] Back([string] $label) {
        return @{ key = 'Q'; label = $label; command = 'exit'; color = 'Gray'; catchAll = $true }
    }

    static [void] Pause() { Read-Host 'Entrée pour continuer' | Out-Null }

    # numero tape hors bornes : message, l'appelant laisse l'ecran ouvert
    static [bool] BadNumber([Menu] $menu, [string] $choice) {
        if ($choice -notmatch '^\d+$') { return $false }
        if (@($menu.Options | ForEach-Object { $_.Key }) -contains $choice) { return $false }
        Write-Host 'Numéro invalide.' -ForegroundColor Red
        Start-Sleep -Milliseconds 800
        return $true
    }

    # affiche un menu dont les options font "exit" ; renvoie la saisie
    static [string] Choose([string] $json) {
        $choice = ''
        do {
            $menu = [Menu]::New($json)
            $choice = ([string]$menu.Show()).Trim()
        } while ([SailorScreen]::BadNumber($menu, $choice))
        return $choice
    }

    # menu de choix : une option numerotee par element (@{ label ; color }), Q annule
    static [string] PickJson([string] $title, [string] $subtitle, [object[]] $items) {
        $options = @()
        $i = 0
        foreach ($item in $items) {
            $i++
            $options += @{ key = [string]$i; label = [string]$item.label; command = 'exit'; color = [string]$item.color }
        }
        $options += [SailorScreen]::Back('Annuler')
        return [SailorScreen]::Json($title, $subtitle, 'Cyan', $options, @())
    }

    # index (base 0) de l'element choisi dans un PickJson ; -1 : annulation
    static [int] Pick([string] $json) {
        $choice = [SailorScreen]::Choose($json)
        if ($choice -match '^\d+$') { return [int]$choice - 1 }
        return -1
    }

    # titre + equipement actif d'une app
    static [object[]] EquipmentLines([string] $app) {
        return @('', @{ text = 'ÉQUIPEMENT ACTIF'; color = 'Cyan' }) + @(Get-EconomyEquipmentLines -App $app)
    }

    # titre + solde et metadonnees
    static [object[]] WalletLines() {
        return @(@{ text = 'WALLET'; color = 'Cyan' }) + @(Get-EconomyWalletLines)
    }
}
