# Choix de la prochaine action d'un monstre, d'apres son type (seed/monsters.json)
class IntentPicker {

    # met a jour foe.Intent = @{ key ; last (precedente) ; step (position dans le cycle) }
    static [void] Next([Foe] $foe, [DungeRng] $rng) {
        $type = [DungeCatalog]::GetInstance().Type($foe.TypeKey)
        $last = [string]$foe.Intent['key']
        $step = [int]$foe.Intent['step']
        if ($last -eq 'charge') {
            # le coup prepare suit toujours, sans avancer le cycle
            $key = 'heavy'
        }
        elseif ($type['cycle']) {
            $cycle = @($type['cycle'])
            $key = [string]$cycle[$step % $cycle.Count]
            $step = ($step + 1) % $cycle.Count
        }
        elseif ($type['intents']) {
            # anti-repetition : seule l'attaque peut revenir deux fois de suite
            $pool = @($type['intents'] | Where-Object { $_['key'] -eq 'attack' -or $_['key'] -ne $last })
            $key = [string]$pool[$rng.Weighted([double[]]@($pool | ForEach-Object { $_['weight'] }))]['key']
        }
        else {
            $key = 'attack'
        }
        $foe.Intent = @{ key = $key; last = $last; step = $step }
    }
}
