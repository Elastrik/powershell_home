# Tour par tour, un monstre : la plus grande SPD agit en premier (egalite : joueur)
class TurnCombatEngine : CombatEngine {

    [string[]] Actions() {
        # coup en preparation : il part au tour suivant, seul un objet peut le retarder
        if ($this.Player.Statuses.ContainsKey('charged')) { return @('wait', 'item') }
        $actions = @('attack', 'defend')
        if ($this.PlayerClass()) { $actions += 'ability' }
        return $actions + @('item', 'flee')
    }

    # les aptitudes qui frappent annoncent leur fourchette
    [string] ActionLabel([string] $action) {
        $labels = @{ attack = 'Attaquer'; defend = 'Défendre'; item = 'Objet'; flee = 'Fuir'; wait = 'En charge…' }
        if ($action -notin 'ability', 'wait') { return $labels[$action] }
        $class = $this.PlayerClass()
        $label = if ($action -eq 'ability') { [string]$class['label'] } else { $labels[$action] }
        $effect = $class['effect']
        if ($effect['type'] -notin 'strike', 'charge') { return $label }
        $range = $this.StrikeRange($this.Player, $this.Monster, [double]$effect['mult'])
        $later = if ($action -eq 'ability' -and $effect['type'] -eq 'charge') { ' au tour suivant' } else { '' }
        return "$label ($($range.min)–$($range.max)$later)"
    }

    hidden [hashtable] PlayerClass() {
        return [DungeCatalog]::GetInstance().Class($this.Player.ClassKey)
    }

    [bool] NeedsItem([string] $action) {
        return $action -eq 'item'
    }

    # degats d'une frappe avant critique, alea, garde et blocage
    hidden [double] BaseDamage([Combatant] $source, [Combatant] $target, [double] $mult) {
        return [math]::Max(1, $source.Effective().Atk - $target.Effective().Def) * $mult
    }

    # fourchette d'une frappe : sans critique, blocage ni garde
    hidden [hashtable] StrikeRange([Combatant] $source, [Combatant] $target, [double] $mult) {
        $base = $this.BaseDamage($source, $target, $mult)
        $spread = [DungeSettings]::Number('damage_spread')
        return @{
            min = [int][math]::Max(1, [math]::Round($base * (1 - $spread)))
            max = [int][math]::Max(1, [math]::Round($base * (1 + $spread)))
        }
    }

    [hashtable] AttackPreview() {
        $look = [DungeCatalog]::GetInstance().Intent('attack')
        $range = $this.StrikeRange($this.Player, $this.Monster, 1)
        return @{
            label = $look['label']; symbol = $look['symbol']; color = $look['color']
            min = $range.min; max = $range.max
            hidden = $false
        }
    }

    [hashtable] IntentPreview() {
        $catalog = [DungeCatalog]::GetInstance()
        $intent = $catalog.Intent($this.MonsterIntent())
        $preview = @{
            label = $intent['label']; symbol = $intent['symbol']; color = $intent['color']
            min = $null; max = $null
            hidden = [bool]$catalog.Type($this.Monster.TypeKey)['hideIntent']
        }
        if ($intent['effect']['type'] -eq 'strike') {
            $range = $this.StrikeRange($this.Monster, $this.Player, [double]$intent['effect']['mult'])
            $preview.min = $range.min
            $preview.max = $range.max
        }
        return $preview
    }

    [CombatResult] Act([string] $action, [string] $itemKey) {
        $result = [CombatResult]::new()
        $item = $null
        if ($action -eq 'item') {
            $item = [DungeCatalog]::GetInstance().Item($itemKey)
            if ($null -eq $item -or $item['usableIn'] -notin 'combat', 'both') {
                $result.Outcome = 'refused'
                $this.Say($result, "Cet objet ne s'utilise pas en combat.")
                return $result
            }
            $result.ConsumedItem = $itemKey
        }

        # la posture defensive ne dure qu'un tour
        $this.Player.Statuses.Remove('defend')

        if ($action -eq 'flee') {
            $this.Flee($result)
        }
        elseif ($action -eq 'item' -and $item['effect']['type'] -eq 'escape') {
            $this.UseItem($result, $item)
        }
        else {
            if ($action -eq 'defend') {
                $this.Player.SetStatus('defend', 1, 0)
                $this.Say($result, 'Vous vous mettez en garde.')
            }
            $monsterFirst = $this.Monster.Spd -gt $this.Player.Effective().Spd
            if ($monsterFirst) { $this.MonsterTurn($result) }
            if (-not $this.IsOver()) {
                if ($action -eq 'attack') { $this.Strike($result, $this.Player, $this.Monster, 1) }
                elseif ($action -eq 'item') { $this.UseItem($result, $item) }
                elseif ($action -eq 'ability') {
                    $class = $this.PlayerClass()
                    $this.ApplyEffect($class['effect'], $this.Player, $this.Monster, $result, [string]$class['label'])
                }
                elseif ($action -eq 'wait') {
                    $this.Player.Statuses.Remove('charged')
                    $this.Strike($result, $this.Player, $this.Monster, [double]$this.PlayerClass()['effect']['mult'])
                }
                $this.CheckEnd()
            }
            if (-not $monsterFirst -and -not $this.IsOver()) { $this.MonsterTurn($result) }
            $this.EndTurn($result)
        }

        $result.Outcome = $this.outcome
        return $result
    }

    hidden [void] Say([CombatResult] $result, [string] $line) {
        $result.Lines.Add($line)
        $this.Log.Add($line)
    }

    hidden [void] CheckEnd() {
        if (-not $this.Player.IsAlive()) { $this.outcome = 'defeat' }
        elseif (-not $this.Monster.IsAlive()) { $this.outcome = 'victory' }
    }

    hidden [void] Flee([CombatResult] $result) {
        $chance = [DungeSettings]::Number('flee_base') + ($this.Player.Effective().Spd - $this.Monster.Spd) * [DungeSettings]::Number('flee_per_spd')
        $chance = [math]::Min([DungeSettings]::Number('flee_max'), [math]::Max([DungeSettings]::Number('flee_min'), $chance))
        if ($this.Rng.Chance($chance)) {
            $this.Say($result, 'Vous prenez la fuite.')
            $this.outcome = 'fled'
        }
        else {
            $this.Say($result, 'Fuite ratée !')
            $this.MonsterTurn($result)
            $this.EndTurn($result)
        }
    }

    # intention annoncee ; 'attack' si aucune n'a ete tiree
    hidden [string] MonsterIntent() {
        $key = [string]$this.Monster.Intent['key']
        if ($key) { return $key }
        return 'attack'
    }

    hidden [void] MonsterTurn([CombatResult] $result) {
        $intent = [DungeCatalog]::GetInstance().Intent($this.MonsterIntent())
        $this.ApplyEffect($intent['effect'], $this.Monster, $this.Player, $result, "$($this.Monster.Name) — $($intent['label'])")
        $this.CheckEnd()
    }

    # fin de tour complet : poison, expiration des statuts, intention suivante
    hidden [void] EndTurn([CombatResult] $result) {
        if ($this.IsOver()) { return }
        foreach ($c in @($this.Player, $this.Monster)) {
            $damage = $c.PoisonDamage()
            if ($damage -le 0) { continue }
            $c.Hp = [math]::Max(0, $c.Hp - $damage)
            $this.Say($result, "Le poison ronge $($this.Who($c)) : $damage dégâts.")
        }
        $this.CheckEnd()
        if ($this.IsOver()) { return }
        $this.Player.ExpireStatuses()
        $this.Monster.ExpireStatuses()
        [IntentPicker]::Next($this.Monster, $this.Rng)
    }

    hidden [string] Who([Combatant] $c) {
        if ([object]::ReferenceEquals($c, $this.Player)) { return 'vous' }
        return $c.Name
    }

    # esquive, max(1, ATK - DEF) x mult, critique, alea, puis garde et blocage
    hidden [void] Strike([CombatResult] $result, [Combatant] $source, [Combatant] $target, [double] $mult) {
        $toPlayer = [object]::ReferenceEquals($target, $this.Player)
        $from = if ($toPlayer) { $source.Name } else { 'Vous' }
        $to = $this.Who($target)
        $attacker = $source.Effective()
        $defense = $target.Effective()
        if ($this.Rng.NextDouble() * 100 -lt $defense.Dodge) {
            $this.Say($result, "$from → $to : esquivé.")
            return
        }
        if ($toPlayer -and $this.Player.Perk('nullChance') -gt 0 -and $this.Rng.NextDouble() * 100 -lt $this.Player.Perk('nullChance')) {
            $this.Say($result, "Le talisman envoie le coup dans /dev/null.")
            return
        }
        $damage = $this.BaseDamage($source, $target, $mult)
        $crit = $this.Rng.NextDouble() * 100 -lt $attacker.Crit
        if ($crit) { $damage *= [DungeSettings]::Number('crit_mult') }
        $spread = [DungeSettings]::Number('damage_spread')
        $damage *= 1 - $spread + $this.Rng.NextDouble() * 2 * $spread
        if ($target.Statuses.ContainsKey('defend')) { $damage *= [DungeSettings]::Number('defend_mult') }
        $final = [int][math]::Max(1, [math]::Round($damage))

        $absorbed = 0
        if ($target.Statuses.ContainsKey('block')) {
            $block = $target.Statuses['block']
            $absorbed = [math]::Min($final, [int]$block['power'])
            $block['power'] = [int]$block['power'] - $absorbed
            if ($block['power'] -le 0) { $target.Statuses.Remove('block') }
            $final -= $absorbed
        }
        $target.Hp = [math]::Max(0, $target.Hp - $final)

        $text = "$from → $to : $final dégâts"
        if ($crit) { $text += ' (critique)' }
        if ($absorbed -gt 0) { $text += " ($absorbed bloqués)" }
        $this.Say($result, "$text.")
    }

    # puissance fixe, ou pct d'une stat (of) de la source ou de la cible (on), sans le statut repose
    hidden [int] EffectPower([hashtable] $fx, [Combatant] $source, [Combatant] $target) {
        if ($fx.ContainsKey('power')) { return [int]$fx['power'] }
        if (-not $fx.ContainsKey('of')) { return 0 }
        $holder = if ($fx['on'] -eq 'target') { $target } else { $source }
        $stats = $holder.Without(@([string]$fx['type']))
        $base = switch ([string]$fx['of']) { 'atk' { $stats.Atk } 'def' { $stats.Def } 'hpmax' { $stats.HpMax } }
        return [int][math]::Max([double]$fx['min'], [math]::Round($base * $fx['pct'] / 100))
    }

    # executeur unique : objets, intentions et aptitudes. Ajouter un effet = un cas ici
    hidden [void] ApplyEffect([hashtable] $fx, [Combatant] $source, [Combatant] $opponent, [CombatResult] $result, [string] $label) {
        $type = [string]$fx['type']
        $target = if ($type -in 'heal', 'rage', 'block', 'charge') { $source } else { $opponent }
        $power = $this.EffectPower($fx, $source, $target)
        $turns = [int]$fx['turns']
        $isPlayer = [object]::ReferenceEquals($target, $this.Player)
        switch ($type) {
            'strike' { $this.Strike($result, $source, $target, [double]$fx['mult']) }
            'damage' {
                $target.Hp = [math]::Max(0, $target.Hp - [int]$fx['value'])
                $this.Say($result, "$label : $($fx['value']) dégâts.")
            }
            'heal' {
                $before = $target.Hp
                $target.Heal([int][math]::Ceiling($target.HpMax * $fx['pct'] / 100))
                $this.Say($result, "$label : +$($target.Hp - $before) PV.")
            }
            'poison' {
                $target.SetStatus('poison', $turns, $power)
                $state = if ($isPlayer) { 'vous êtes empoisonné' } else { "$($target.Name) est empoisonné" }
                $this.Say($result, "$label : $state.")
            }
            'rage' {
                $target.SetStatus('rage', 0, $power)
                $this.Say($result, "$label : ATK +$power pour ce combat.")
            }
            'block' {
                $target.SetStatus('block', 0, $power)
                $this.Say($result, "$label : blocage $power.")
            }
            'weak' {
                $target.SetStatus('weak', $turns, $power)
                $this.Say($result, "$label : ATK −$power pour $($this.Who($target)) ($turns tours).")
            }
            'vulnerable' {
                $target.SetStatus('vulnerable', $turns, $power)
                $this.Say($result, "$label : DEF −$power pour $($this.Who($target)) ($turns tours).")
            }
            'charge' {
                # seul le joueur porte le statut : le monstre annonce son coup par son intention
                if ($isPlayer) { $target.SetStatus('charged', 0, 0) }
                $this.Say($result, "$label : un coup se prépare.")
            }
            'escape' {
                $this.Say($result, "$label : vous disparaissez.")
                $this.outcome = 'fled'
            }
        }
    }

    hidden [void] UseItem([CombatResult] $result, [hashtable] $item) {
        $this.ApplyEffect($item['effect'], $this.Player, $this.Monster, $result, [string]$item['label'])
    }
}
