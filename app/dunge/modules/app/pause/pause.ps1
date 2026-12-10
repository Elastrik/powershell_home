class PauseMenu {
    # Option selectionnable : la cle est renvoyee par Menu.Show()
    static [hashtable] Opt([string] $key, [string] $label, [string] $color) {
        return @{ key = $key; label = $label; command = 'exit'; color = $color }
    }

    # Option prise par Echap (et executee par Menu.Show() pour une cle inconnue, cf. Ask)
    static [hashtable] CatchAll([string] $key, [string] $label, [string] $color) {
        return @{ key = $key; label = $label; command = 'exit'; color = $color; catchAll = $true }
    }

    # Option selectionnable a segments colores : Label = concatenation des textes (cf. core/menu)
    static [hashtable] OptSeg([string] $key, [object[]] $segments, [string] $color) {
        return @{ key = $key; segments = $segments; command = 'exit'; color = $color }
    }

    # Option d'affichage, non selectionnable
    static [hashtable] Line([string] $label, [string] $color) {
        return @{ key = ''; label = $label; color = $color }
    }

    # --- Elements de body ---

    static [hashtable] Seg([string] $text, [string] $color) {
        return @{ text = $text; color = $color }
    }

    # Ligne « libelle : valeur » ; libelles alignes par l'appelant
    static [hashtable] FieldLine([string] $label, [string] $value, [string] $color) {
        return @{ segments = @([PauseMenu]::Seg("$label : ", 'Gray'), [PauseMenu]::Seg($value, $color)) }
    }

    static [hashtable] Separator() {
        return [PauseMenu]::Seg('─────', 'DarkGray')
    }

    # messages du run (suivis d'un separateur), puis liste videe ; rien si aucun
    static [object[]] MessageLines([DungeRun] $run) {
        if ($run.Messages.Count -eq 0) { return @() }
        $lines = @(foreach ($m in $run.Messages) { [PauseMenu]::Seg($m.Text, $m.Color) })
        $lines += [PauseMenu]::Separator()
        $run.Messages.Clear()
        return $lines
    }

    # --- Menus ---

    static [string] Json([string] $title, [string] $subtitle, [object[]] $body, [object[]] $options) {
        return [PauseMenu]::Json($title, $subtitle, $body, $options, 'DarkRed')
    }

    static [string] Json([string] $title, [string] $subtitle, [object[]] $body, [object[]] $options, [string] $color) {
        $menu = @{ title = $title; subtitle = $subtitle; color = $color; mode = 'select'; body = $body; options = $options }
        return ($menu | ConvertTo-Json -Depth 6)
    }

    # Message affiche le temps d'etre lu avant le redessin du menu
    static [void] Notice([string] $text, [string] $color) {
        Write-Host "  $text" -ForegroundColor $color
        Start-Sleep -Milliseconds 800
    }

    # Affiche le menu jusqu'a une cle existante : cle inconnue ou numero hors bornes -> message,
    # le meme ecran reste (contenu conserve), aucune action
    static [string] Ask([string] $json) {
        $menu = [Menu]::new($json)
        $choice = ''
        while ($true) {
            $choice = $menu.Show()
            if ($choice -and $menu.Options.Key -contains $choice) { break }
            [PauseMenu]::Notice('Choix invalide.', 'Red')
        }
        return $choice
    }

    # $true : quitter (le run reste actif)
    static [bool] Show() {
        $options = @(
            [PauseMenu]::CatchAll('R', 'Reprendre', 'Green')
            [PauseMenu]::Opt('Q', 'Quitter (le run est conservé)', 'Yellow')
        )
        return ([PauseMenu]::Ask([PauseMenu]::Json('~~ PAUSE ~~', 'Rien ne sera perdu', @(), $options)) -eq 'Q')
    }
}
