class InventoryRenderer {
    # Couleur du nom d'un objet selon sa rarete ($fallback si aucune)
    static [string] NameColor([hashtable] $item, [string] $fallback) {
        return [Item]::RarityColor([int]$item['rarity'], $fallback)
    }

    # Option de menu : nom colore par la rarete, reste dans $color
    static [hashtable] ItemOption([string] $key, [hashtable] $item, [string] $rest, [string] $color) {
        return [PauseMenu]::OptSeg($key, @(
            @{ text = [string]$item['label']; color = [InventoryRenderer]::NameColor($item, $color) }
            @{ text = $rest }
        ), $color)
    }

    static [string] Describe([hashtable] $item) {
        $parts = @()
        if ($item['stats']) {
            $names = @{ atk = 'ATK'; def = 'DEF'; crit = 'Crit'; dodge = 'Esquive'; spd = 'SPD' }
            foreach ($k in $item['stats'].Keys) {
                $v = [int]$item['stats'][$k]
                $parts += "$($names[$k]) $(if ($v -gt 0) { '+' })$v"
            }
        }
        if ($item['perks']) {
            foreach ($k in $item['perks'].Keys) {
                $v = $item['perks'][$k]
                switch ($k) {
                    'healOnWin' { $parts += "+$v PV par victoire" }
                    'nullChance' { $parts += "$v % d'annuler un coup" }
                    'octetBonus' { $parts += "octets +$v %" }
                }
            }
        }
        if ($item['effect']) {
            $fx = $item['effect']
            switch ([string]$fx['type']) {
                'heal' { $parts += "soin $($fx['pct']) %" }
                'damage' { $parts += "$($fx['value']) dégâts" }
                'poison' { $parts += "poison $($fx['power'])/tour x $($fx['turns'])" }
                'rage' { $parts += "ATK +$($fx['power']) (combat)" }
                'block' { $parts += "blocage $($fx['power'])" }
                'escape' { $parts += 'fuite garantie' }
                'key' { $parts += 'ouvre une porte verrouillée' }
            }
        }
        return ($parts -join ', ')
    }
}

class InventoryMenu {
    # stats effectives et equipement porte
    static [object[]] HeaderLines([Player] $player, [hashtable] $equipped) {
        $e = $player.Effective()
        $lines = @([PauseMenu]::Seg("PV $($e.Hp)/$($e.HpMax)  ATK $($e.Atk)  DEF $($e.Def)  Crit $($e.Crit)%  Esquive $($e.Dodge)%  SPD $($e.Spd)", 'Cyan'))
        foreach ($slot in @(@('weapon', 'Arme      '), @('armor', 'Armure    '), @('accessory', 'Accessoire'))) {
            $item = $equipped[$slot[0]]
            if (-not $item) {
                $lines += [PauseMenu]::FieldLine($slot[1], '—', 'Magenta')
                continue
            }
            $lines += @{ segments = @(
                [PauseMenu]::Seg("$($slot[1]) : ", 'Gray')
                [PauseMenu]::Seg([string]$item['label'], [InventoryRenderer]::NameColor($item, 'Magenta'))
                [PauseMenu]::Seg(" ($([InventoryRenderer]::Describe($item)))", 'Magenta')
            ) }
        }
        return $lines
    }

    # $true : l'utilisateur a quitte depuis la pause
    static [bool] Run([DungeRun] $run) {
        while ($true) {
            $inventory = [RunInventory]::new($run.Id)
            $rows = $inventory.List()
            $options = @()
            $i = 0
            foreach ($r in $rows) {
                $i++
                $verb = if ($r.Item['slot'] -eq 'consumable') { 'utiliser' } else { 'équiper' }
                $options += [InventoryRenderer]::ItemOption("$i", $r.Item, " x$($r.Qty) — $([InventoryRenderer]::Describe($r.Item)) [$verb]", 'White')
            }
            if ($rows.Count -eq 0) { $options += [PauseMenu]::Line('Sac vide', 'DarkGray') }
            $options += [PauseMenu]::CatchAll('Q', 'Retour', 'Gray')
            $options += [PauseMenu]::Opt('!', 'Pause', 'DarkGray')

            $body = @([PauseMenu]::MessageLines($run)) + [InventoryMenu]::HeaderLines($run.Player(), $inventory.Equipped())
            $choice = [PauseMenu]::Ask([PauseMenu]::Json('~~ INVENTAIRE ~~', 'Équiper ou utiliser', $body, $options))

            if ($choice -eq 'Q') { break }
            if ($choice -eq '!') {
                if ([PauseMenu]::Show()) { return $true }
                continue
            }
            $run.UseItem([string]$rows[[int]$choice - 1].Key)
        }
        return $false
    }
}
