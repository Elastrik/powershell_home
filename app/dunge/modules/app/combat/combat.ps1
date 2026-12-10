class CombatRenderer {
    static [string] Bar([int] $hp, [int] $max) {
        $width = 20
        $full = if ($max -gt 0) { [int][math]::Ceiling($width * [math]::Max(0, $hp) / $max) } else { 0 }
        $full = [math]::Min($width, $full)
        return ('█' * $full) + ('░' * ($width - $full))
    }

    # ▲ ou ▼ quand les statuts modifient la valeur
    static [string] Stat([string] $label, [int] $value, [int] $base) {
        $mark = if ($value -gt $base) { '▲' } elseif ($value -lt $base) { '▼' } else { '' }
        return "$label $value$mark"
    }

    static [string] TypeLabel([Foe] $foe) {
        return [string][DungeCatalog]::GetInstance().Type($foe.TypeKey)['label']
    }
}

class CombatMenu {
    # statuts d'un combattant sur une ligne ; vide si aucun
    static [object[]] StatusSegments([Combatant] $c) {
        $looks = [ordered]@{
            rage       = @('rage +{0}', 'Green')
            block      = @('blocage {0}', 'Green')
            defend     = @('en garde', 'Green')
            charged    = @('en charge', 'Green')
            weak       = @('faible −{0}', 'Magenta')
            vulnerable = @('exposé −{0}', 'Magenta')
            poison     = @('poison {0}', 'DarkGreen')
        }
        $segments = @()
        foreach ($k in $looks.Keys) {
            if (-not $c.Statuses.ContainsKey($k)) { continue }
            $s = $c.Statuses[$k]
            $text = $looks[$k][0] -f $s['power']
            # defend ne dure qu'un tour : pas de compteur
            if ($k -ne 'defend' -and [int]$s['turns'] -gt 0) { $text += " ($($s['turns'])t)" }
            if ($segments.Count -gt 0) { $segments += [PauseMenu]::Seg(', ', 'DarkGray') }
            $segments += [PauseMenu]::Seg($text, $looks[$k][1])
        }
        return $segments
    }

    # annonce a cote du titre : intention du monstre, attaque du joueur
    static [object[]] IntentSegments([hashtable] $intent) {
        if ($null -eq $intent) { return @() }
        if ($intent.hidden) { return @([PauseMenu]::Seg('  (???)', 'DarkGray')) }
        $text = "$($intent.symbol) $($intent.label)"
        if ($null -ne $intent.min) { $text += " $($intent.min)–$($intent.max)" }
        return @(
            [PauseMenu]::Seg('  (', 'DarkGray')
            [PauseMenu]::Seg($text, $intent.color)
            [PauseMenu]::Seg(')', 'DarkGray')
        )
    }

    # $subtitle : ligne blanche sous le titre, vide = aucune
    static [object[]] CombatantLines([Combatant] $c, [string] $title, [string] $titleColor, [string] $subtitle, [string] $color, [hashtable] $intent) {
        $e = $c.Effective()
        $base = $c.Without(@($c.Statuses.Keys))
        $lines = @(@{ segments = @([PauseMenu]::Seg($title, $titleColor)) + [CombatMenu]::IntentSegments($intent) })
        if ($subtitle) { $lines += [PauseMenu]::Seg($subtitle, 'White') }
        $lines += @{ segments = @(
            [PauseMenu]::Seg("$([CombatRenderer]::Bar($c.Hp, $c.HpMax)) ", $color)
            [PauseMenu]::Seg("$($c.Hp)/$($c.HpMax) PV", 'Yellow')
            [PauseMenu]::Seg("  $([CombatRenderer]::Stat('ATK', $e.Atk, $base.Atk))  $([CombatRenderer]::Stat('DEF', $e.Def, $base.Def))  SPD $($e.Spd)", 'Gray')
        ) }
        $statuses = [CombatMenu]::StatusSegments($c)
        if ($statuses.Count -gt 0) { $lines += @{ segments = $statuses } }
        return $lines
    }

    # monstre, joueur et fin du journal
    static [object[]] CombatLines([CombatEngine] $engine, [int] $count) {
        $lines = @([CombatMenu]::CombatantLines($engine.Monster, [CombatRenderer]::TypeLabel($engine.Monster), 'Cyan', $engine.Monster.Name, 'Red', $engine.IntentPreview()))
        $class = [DungeCatalog]::GetInstance().Class($engine.Player.ClassKey)
        $you = if ($class) { "Vous · $($class['label'])" } else { 'Vous' }
        $lines += [CombatMenu]::CombatantLines($engine.Player, $you, 'Green', '', 'Green', $engine.AttackPreview())
        $lines += [PauseMenu]::Separator()
        foreach ($line in ($engine.Log | Select-Object -Last $count)) {
            $lines += [PauseMenu]::Seg([string]$line, 'DarkGray')
        }
        return $lines
    }

    # $true : l'utilisateur a quitte depuis la pause
    static [bool] Run([DungeRun] $run) {
        while ($run.Row().status -eq 'active' -and $null -ne $run.CombatMonsterId()) {
            $run.EnsureIntent()
            $engine = $run.Engine()
            $actions = $engine.Actions()
            $options = @()
            $i = 0
            foreach ($a in $actions) {
                $i++
                $options += [PauseMenu]::Opt("$i", $engine.ActionLabel($a), 'White')
            }
            $options += [PauseMenu]::CatchAll('!', 'Pause', 'DarkGray')

            $body = @([PauseMenu]::MessageLines($run)) + [CombatMenu]::CombatLines($engine, [DungeSettings]::Int('log_lines'))
            $choice = [PauseMenu]::Ask([PauseMenu]::Json('~~ COMBAT ~~', [CombatRenderer]::TypeLabel($engine.Monster), $body, $options))

            if ($choice -eq '!') {
                if ([PauseMenu]::Show()) { return $true }
                continue
            }
            $action = $actions[[int]$choice - 1]
            $itemKey = ''
            if ($engine.NeedsItem($action)) {
                $picked = [CombatMenu]::PickItem($run)
                if ($picked.Quit) { return $true }
                if (-not $picked.Key) { continue }
                $itemKey = $picked.Key
            }
            $run.CombatAct($action, $itemKey)
        }
        return $false
    }

    static [hashtable] PickItem([DungeRun] $run) {
        $rows = @([RunInventory]::new($run.Id).List() | Where-Object { $_.Item['slot'] -eq 'consumable' -and $_.Item['usableIn'] -in 'combat', 'both' })
        if ($rows.Count -eq 0) {
            $run.Say('Aucun objet utilisable en combat.', 'DarkGray')
            return @{ Key = ''; Quit = $false }
        }
        $options = @()
        $i = 0
        foreach ($r in $rows) {
            $i++
            $options += [InventoryRenderer]::ItemOption("$i", $r.Item, " x$($r.Qty) — $([InventoryRenderer]::Describe($r.Item))", 'White')
        }
        $options += [PauseMenu]::CatchAll('Q', 'Retour', 'Gray')
        $options += [PauseMenu]::Opt('!', 'Pause', 'DarkGray')
        while ($true) {
            $choice = [PauseMenu]::Ask([PauseMenu]::Json('~~ OBJET ~~', 'Consommables de combat', @(), $options))
            if ($choice -eq 'Q') { break }
            if ($choice -eq '!') {
                if ([PauseMenu]::Show()) { return @{ Key = ''; Quit = $true } }
                continue
            }
            return @{ Key = [string]$rows[[int]$choice - 1].Key; Quit = $false }
        }
        return @{ Key = ''; Quit = $false }
    }
}
