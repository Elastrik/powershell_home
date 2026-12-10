class FloorRenderer {
    static [string] MonsterLabel([object] $m) {
        $mark = switch ([string]$m.kind) { 'elite' { '[ÉLITE] ' } 'boss' { '[BOSS] ' } default { '' } }
        # type seul, le nom de fichier est reserve au combat ; un coffre ne devoile pas son mimic
        $label = if ($m.source_name -eq '<coffre>') { 'Coffre' } else { [DungeCatalog]::GetInstance().Type([string]$m.type_key)['label'] }
        if ($m.status -ne 'alive') { return "$mark$label — vaincu" }
        return "$mark$label — niv.$($m.level) — $($m.hp)/$($m.hp_max) PV"
    }

    # touche de la porte n (0..) : A..Z, puis AA, AB...
    static [string] DoorKey([int] $index) {
        $letters = $global:dunge_page_keys
        $key = ''
        $n = $index + 1
        while ($n -gt 0) {
            $n--
            $key = [string]$letters[$n % $letters.Length] + $key
            $n = [int][math]::Floor($n / $letters.Length)
        }
        return $key
    }
}

class FloorMenu {
    # Boucle du run : s'arrete quand le run est termine ou quitte
    static [void] Run([DungeRun] $run) {
        while ($true) {
            if ($run.Row().status -ne 'active') {
                [FloorMenu]::EndScreen($run)
                return
            }
            $pending = $run.PendingChoice()
            if ($null -ne $pending) {
                $quit = if ($pending['kind'] -eq 'class') { [ClassMenu]::Run($run) } else { [FloorMenu]::Choice($run) }
                if ($quit) { return }
                continue
            }
            if ($null -ne $run.CombatMonsterId()) {
                if ([CombatMenu]::Run($run)) { return }
                continue
            }
            if ([FloorMenu]::Floor($run)) { return }
        }
    }

    # chemin, etat du joueur et du dossier
    static [object[]] FloorLines([hashtable] $view) {
        $run = $view.Run
        $player = $view.Player
        $stage = [math]::Min([int]$run.floors_cleared + 1, [int]$run.floors_target)
        $tail = if ([int]$view.Floor.exhausted -eq 1) { 'dossier épuisé' } else { "page $($view.Floor.page), $($view.Remaining) monstre(s) restant(s)" }
        return @(
            [PauseMenu]::Seg([string]$view.Floor.path, 'Cyan')
            @{ segments = @(
                [PauseMenu]::Seg('Étage ', 'Gray')
                [PauseMenu]::Seg("$stage/$($run.floors_target)", 'Magenta')
                [PauseMenu]::Seg('   PV ', 'Gray')
                [PauseMenu]::Seg("$($player.Hp)/$($player.HpMax)", 'Yellow')
                [PauseMenu]::Seg('   Octets ', 'Gray')
                [PauseMenu]::Seg([string]$player.Octets, 'Yellow')
                [PauseMenu]::Seg("   $($global:economy_devise) ", 'Gray')
                [PauseMenu]::Seg([string]$view.Yen, 'Yellow')
            ) }
            [PauseMenu]::Seg("$tail   graine $($run.seed)", 'DarkGray')
        )
    }

    # $true : quitter
    static [bool] Floor([DungeRun] $run) {
        $view = $run.View()
        $options = @()
        $monsters = @{}
        $i = 0
        foreach ($m in $view.Monsters) {
            if ($m.status -ne 'alive') {
                $options += [PauseMenu]::Line([FloorRenderer]::MonsterLabel($m), 'DarkGray')
                continue
            }
            $i++
            $monsters["$i"] = [long]$m.id
            $color = [string][DungeCatalog]::GetInstance().Type([string]$m.type_key)['color']
            $options += [PauseMenu]::Opt("$i", [FloorRenderer]::MonsterLabel($m), $color)
        }
        $doors = @{}
        $states = @{ guarded = @('gardée', 'White'); open = @('ouverte', 'Green'); locked = @('verrouillée', 'DarkYellow'); looted = @('pillée', 'DarkGray') }
        $d = 0
        foreach ($door in $view.Doors) {
            $key = [FloorRenderer]::DoorKey($d)
            $d++
            $doors[$key] = $door.Name
            $options += [PauseMenu]::Opt($key, "▸ $($door.Name) ($($states[$door.State][0]))", $states[$door.State][1])
        }
        if ($view.HasParent) { $options += [PauseMenu]::Opt('..', 'Dossier parent', 'Gray') }
        if ($view.HasShop) { $options += [PauseMenu]::Opt('M', 'Marchand', 'Cyan') }
        $options += [PauseMenu]::Opt('+', 'Inventaire et équipement', 'Magenta')
        $options += [PauseMenu]::CatchAll('!', 'Pause', 'DarkGray')

        $body = @([PauseMenu]::MessageLines($run)) + [FloorMenu]::FloorLines($view)
        $title = [System.IO.DirectoryInfo]::new([string]$view.Floor.path).Name
        $choice = [PauseMenu]::Ask([PauseMenu]::Json("~~ $title ~~", "Profondeur $($view.Floor.depth)", $body, $options))

        if ($choice -eq '!') { return [PauseMenu]::Show() }
        if ($choice -eq '+') { return [InventoryMenu]::Run($run) }
        if ($choice -eq 'M' -and $view.HasShop) { return [ShopMenu]::Run($run) }
        if ($choice -eq '..') { $run.GoUp() }
        elseif ($monsters.ContainsKey($choice)) { $run.StartCombat($monsters[$choice]) }
        elseif ($doors.ContainsKey($choice)) { $run.ChooseDoor($doors[$choice]) }
        return $false
    }

    # choix d'un evenement ; $true : quitter
    static [bool] Choice([DungeRun] $run) {
        $options = @()
        $choices = [EventResolver]::Choices($run.PendingChoice())
        foreach ($k in $choices.Keys) { $options += [PauseMenu]::Opt($k, $choices[$k], 'White') }
        $options += [PauseMenu]::CatchAll('!', 'Pause', 'DarkGray')
        $body = [PauseMenu]::MessageLines($run)
        $answer = [PauseMenu]::Ask([PauseMenu]::Json('~~ RENCONTRE ~~', 'Que faites-vous ?', $body, $options))
        if ($answer -eq '!') { return [PauseMenu]::Show() }
        $run.AnswerChoice($answer)
        return $false
    }

    static [object[]] EndLines([object] $row) {
        $values = [ordered]@{
            'Étages franchis'                  = "$($row.floors_cleared)/$($row.floors_target)"
            'Monstres vaincus'                 = "$($row.kills)"
            'Octets gagnés'                    = "$($row.octets_earned)"
            "$($global:economy_devise) gagnés" = "$($row.yen_earned)"
            'Graine'                           = "$($row.seed)"
        }
        return @(foreach ($k in $values.Keys) { [PauseMenu]::FieldLine($k.PadRight(17), $values[$k], 'Yellow') })
    }

    static [void] EndScreen([DungeRun] $run) {
        $row = $run.Row()
        $title = if ($row.status -eq 'won') { 'VICTOIRE' } elseif ($row.status -eq 'dead') { 'VOUS ÊTES MORT' } else { 'RUN ABANDONNÉ' }
        $color = if ($row.status -eq 'won') { 'Green' } else { 'DarkRed' }
        $body = @([PauseMenu]::MessageLines($run)) + [FloorMenu]::EndLines($row)
        $json = [PauseMenu]::Json("~~ $title ~~", 'Fin du run', $body, @([PauseMenu]::CatchAll('Q', 'Continuer', 'Gray')), $color)
        $global:dunge_run = $null
        [PauseMenu]::Ask($json) | Out-Null
    }
}
