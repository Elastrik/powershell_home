class Combatant {
    [string] $Name
    [int] $Hp
    [int] $HpMax
    [int] $Atk
    [int] $Def
    [int] $Crit       # %
    [int] $Dodge      # %
    [int] $Spd
    [hashtable] $Statuses = @{}   # cle -> @{ turns; power } ; fresh/active : pose pendant ce tour

    # copie avec les valeurs de combat : bonus puis statuts
    [Combatant] Effective() {
        $e = [Combatant]::new()
        foreach ($p in 'Name', 'Hp', 'HpMax', 'Atk', 'Def', 'Crit', 'Dodge', 'Spd', 'Statuses') { $e.$p = $this.$p }
        $this.AddBonuses($e)
        $e.Atk = [math]::Max(0, $e.Atk + $this.Power('rage') - $this.Power('weak'))
        $e.Def = [math]::Max(0, $e.Def - $this.Power('vulnerable'))
        return $e
    }

    # bonus hors statuts (equipement)
    hidden [void] AddBonuses([Combatant] $e) { }

    # valeurs effectives en ignorant certains statuts
    [Combatant] Without([string[]] $keys) {
        $saved = $this.Statuses
        $this.Statuses = $saved.Clone()
        foreach ($k in $keys) { $this.Statuses.Remove($k) }
        $e = $this.Effective()
        $this.Statuses = $saved
        return $e
    }

    [int] Power([string] $key) {
        if (-not $this.Statuses.ContainsKey($key)) { return 0 }
        return [int]$this.Statuses[$key]['power']
    }

    [bool] IsAlive() {
        return $this.Hp -gt 0
    }

    [void] Heal([int] $amount) {
        $this.Hp = [math]::Min($this.HpMax, $this.Hp + $amount)
    }

    # turns = 0 : tout le combat. Reappliquer ecrase ; 'active' retient que le statut agissait deja
    [void] SetStatus([string] $key, [int] $turns, [int] $power) {
        $old = $this.Statuses[$key]
        $active = $null -ne $old -and (-not $old['fresh'] -or [bool]$old['active'])
        $this.Statuses[$key] = @{ turns = $turns; power = $power; fresh = $true; active = $active }
    }

    # le poison frappe a partir du tour qui suit sa pose
    [int] PoisonDamage() {
        $poison = $this.Statuses['poison']
        if ($null -eq $poison -or ($poison['fresh'] -and -not $poison['active'])) { return 0 }
        return [int]$poison['power']
    }

    # fin de tour complet : un statut pose pendant ce tour n'est pas decompte
    [void] ExpireStatuses() {
        foreach ($key in @($this.Statuses.Keys)) {
            $status = $this.Statuses[$key]
            if ($status['fresh']) {
                $status.Remove('fresh')
                $status.Remove('active')
                continue
            }
            if ([int]$status['turns'] -le 0) { continue }
            $status['turns'] = [int]$status['turns'] - 1
            if ($status['turns'] -le 0) { $this.Statuses.Remove($key) }
        }
    }

    # Depuis une ligne run_monster ou run_player
    [void] LoadRow([object] $row) {
        $this.Hp = [int]$row.hp
        $this.HpMax = [int]$row.hp_max
        $this.Atk = [int]$row.atk
        $this.Def = [int]$row.def
        $this.Crit = [int]$row.crit
        $this.Dodge = [int]$row.dodge
        $this.Spd = [int]$row.spd
        $this.Statuses = [DungeDb]::FromJson($row.statuses)
    }
}

class Player : Combatant {
    [string] $ClassKey         # aptitude du run (seed/classes.json), vide si aucune
    [int] $Octets
    [object[]] $Equipment = @()   # items du catalogue equipes

    # stats de base (bonus meta inclus) + equipement
    hidden [void] AddBonuses([Combatant] $e) {
        $e.Atk += $this.Bonus('atk')
        $e.Def += $this.Bonus('def')
        $e.Crit = [math]::Max(0, $e.Crit + $this.Bonus('crit'))
        $e.Dodge = [math]::Max(0, $e.Dodge + $this.Bonus('dodge'))
        $e.Spd += $this.Bonus('spd')
    }

    [int] Bonus([string] $stat) {
        $total = 0
        foreach ($item in $this.Equipment) {
            if ($item['stats'] -and $item['stats'].ContainsKey($stat)) { $total += [int]$item['stats'][$stat] }
        }
        return $total
    }

    # effet special d'accessoire (healOnWin, nullChance, octetBonus)
    [int] Perk([string] $name) {
        $total = 0
        foreach ($item in $this.Equipment) {
            if ($item['perks'] -and $item['perks'].ContainsKey($name)) { $total += [int]$item['perks'][$name] }
        }
        return $total
    }
}

# Monstre : symetrique de Player
class Foe : Combatant {
    [string] $TypeKey
    [string] $Kind
    [hashtable] $Intent = @{}   # @{ key; last; step }

    # Depuis une ligne run_monster
    [void] LoadRow([object] $row) {
        ([Combatant]$this).LoadRow($row)
        $this.TypeKey = [string]$row.type_key
        $this.Kind = [string]$row.kind
        $this.Intent = [DungeDb]::FromJson($row.intent)
    }
}
