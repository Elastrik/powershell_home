class EventResult {
    [System.Collections.Generic.List[string]] $Lines = [System.Collections.Generic.List[string]]::new()
    [System.Collections.Generic.List[string]] $Items = [System.Collections.Generic.List[string]]::new()  # a ajouter a l'inventaire
    [int] $Yen = 0
    [bool] $Mimic = $false
    [hashtable] $Choice       # choix en attente : @{ key; item }
}

# Applique un evenement au joueur (en memoire) ; la persistance est faite par DungeRun
class EventResolver {

    # evenement tire selon poids et profondeur, ou $null
    static [hashtable] Draw([int] $depth, [DungeRng] $rng) {
        $pool = @([DungeCatalog]::GetInstance().Events | Where-Object { $_['minDepth'] -le $depth })
        if ($pool.Count -eq 0) { return $null }
        $weights = [double[]]@(foreach ($e in $pool) { $e['weight'] })
        return $pool[$rng.Weighted($weights)]
    }

    static [EventResult] Resolve([hashtable] $definition, [Player] $player, [int] $depth, [DungeRng] $rng) {
        $r = [EventResult]::new()
        $o = $definition['outcome']
        $r.Lines.Add("$($definition['label']) : $($definition['text'])")
        switch ([string]$o['type']) {
            'heal' {
                $before = $player.Hp
                $player.Heal([int][math]::Ceiling($player.HpMax * $o['pct'] / 100))
                $r.Lines.Add("+$($player.Hp - $before) PV.")
            }
            'chest' {
                if ($rng.Chance([double]$o['mimicChance'])) {
                    $r.Mimic = $true
                    $r.Lines.Add("C'était un Mimic !")
                }
                else {
                    $item = [RunInventory]::RandomItem($depth, $rng, 1, $false)
                    $r.Items.Add($item['key'])
                    $r.Lines.Add("Vous trouvez : $($item['label']).")
                }
            }
            'altar' {
                if ($player.HpMax -gt $o['hpMaxCost']) {
                    $item = [RunInventory]::RandomItem($depth, $rng, [int]$o['rarity'], $true)
                    $r.Choice = @{ key = $definition['key']; item = $item['key'] }
                }
                else {
                    $r.Lines.Add("Vous êtes trop faible pour l'autel.")
                }
            }
            'yen' {
                $r.Yen = [int]$o['amount']
            }
            'trap' {
                $damage = [int][math]::Ceiling($player.HpMax * $o['pct'] / 100)
                $before = $player.Hp
                $player.Hp = [math]::Max(1, $player.Hp - $damage)   # un piege ne tue pas
                $r.Lines.Add("-$($before - $player.Hp) PV.")
            }
            'wanderer' {
                $r.Choice = @{ key = $definition['key']; item = $o['item'] }
            }
        }
        return $r
    }

    # libelles des choix : touche -> texte
    static [System.Collections.Specialized.OrderedDictionary] Choices([hashtable] $choice) {
        $catalog = [DungeCatalog]::GetInstance()
        $o = $catalog.EventByKey($choice['key'])['outcome']
        $label = $catalog.Item($choice['item'])['label']
        if ($o['type'] -eq 'altar') {
            return [ordered]@{ O = "Sacrifier $($o['hpMaxCost']) PV max contre : $label"; N = 'Passer son chemin' }
        }
        return [ordered]@{ O = "Accepter $($o['octets']) octets"; N = "Accepter : $label" }
    }

    static [EventResult] Answer([hashtable] $choice, [string] $answer, [Player] $player) {
        $r = [EventResult]::new()
        $catalog = [DungeCatalog]::GetInstance()
        $o = $catalog.EventByKey($choice['key'])['outcome']
        $label = $catalog.Item($choice['item'])['label']
        if ($o['type'] -eq 'altar') {
            if ($answer -eq 'O') {
                $player.HpMax -= [int]$o['hpMaxCost']
                $player.Hp = [math]::Max(1, [math]::Min($player.Hp, $player.HpMax))
                $r.Items.Add($choice['item'])
                $r.Lines.Add("L'autel vous offre : $label.")
            }
            else { $r.Lines.Add("Vous ignorez l'autel.") }
        }
        elseif ($answer -eq 'O') {
            $player.Octets += [int]$o['octets']
            $r.Lines.Add("+$($o['octets']) octets.")
        }
        else {
            $r.Items.Add($choice['item'])
            $r.Lines.Add("Vous recevez : $label.")
        }
        return $r
    }
}
