# JSON des menus de gestion des apps (mode select, retour = Q)
class AppsMenu {

    static [hashtable] Opt([string] $key, [string] $label, [string] $color) {
        return @{ key = $key; label = $label; command = 'exit'; color = $color }
    }

    # Option affichée sans clé : non sélectionnable
    static [hashtable] Disabled([string] $label) {
        return @{ key = ''; label = $label; command = ''; color = 'DarkGray' }
    }

    static [hashtable] Back([string] $label) {
        return @{ key = 'Q'; label = $label; command = 'exit'; color = 'Gray'; catchAll = $true }
    }

    static [string] ToJson([string] $subtitle, [object[]] $body, [object[]] $options) {
        $menu = @{ title = '~~ APPS ~~'; subtitle = $subtitle; color = 'DarkCyan'; mode = 'select'; options = $options }
        if ($body.Count -gt 0) { $menu.body = $body }
        return ($menu | ConvertTo-Json -Depth 6)
    }

    # $keys : table Key -> app, remplie pour les options sélectionnables
    static [string] GetLaunchJson([object[]] $apps, [hashtable] $keys) {
        $body = @()
        $options = [System.Collections.Generic.List[object]]::new()
        $i = 0
        foreach ($app in $apps) {
            if (-not $app.Loaded) {
                if ($app.Enabled) { $options.Add([AppsMenu]::Disabled("$($app.Label) — redémarrage requis")) }
                continue
            }
            if ($app.Error) {
                $options.Add([AppsMenu]::Disabled("$($app.Label) — $($app.Error)"))
                continue
            }
            $i++
            $keys["$i"] = $app
            $options.Add([AppsMenu]::Opt("$i", $app.Label, 'White'))
        }
        if ($options.Count -eq 0) {
            $body = @(@{ text = '(aucune app chargée — voir « Apps au démarrage »)'; color = 'DarkGray' })
        }
        $options.Add([AppsMenu]::Back('Retour'))
        return [AppsMenu]::ToJson('Lancer', $body, $options.ToArray())
    }

    # Sous-menu d'une app à plusieurs entrées
    static [string] GetEntriesJson([object] $app) {
        $options = @(foreach ($entry in $app.Entries) { [AppsMenu]::Opt($entry.key, $entry.label, 'White') })
        $options += [AppsMenu]::Back('Retour')
        return [AppsMenu]::ToJson($app.Label, @(), $options)
    }

    # $notes : lignes de body sur la dernière bascule
    static [string] GetStartupJson([object[]] $apps, [hashtable] $keys, [object[]] $notes, [bool] $pending) {
        $body = [System.Collections.Generic.List[object]]::new()
        $body.AddRange($notes)
        if ($pending) { $body.Add(@{ text = 'Redémarrez le terminal pour appliquer.'; color = 'Yellow' }) }

        $options = [System.Collections.Generic.List[object]]::new()
        $i = 0
        foreach ($app in $apps) {
            if ($app.Error) {
                $options.Add([AppsMenu]::Disabled("$($app.Label) — $($app.Error)"))
                continue
            }
            $i++
            $keys["$i"] = $app
            $color = if ($app.Enabled) { 'White' } else { 'DarkGray' }
            $options.Add([AppsMenu]::Opt("$i", $app.Label, $color))
        }
        $options.Add([AppsMenu]::Back('Retour'))
        return [AppsMenu]::ToJson('Apps au démarrage', $body.ToArray(), $options.ToArray())
    }
}
