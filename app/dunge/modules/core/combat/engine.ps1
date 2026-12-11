class CombatResult {
    [string] $Outcome = 'continue'      # continue | victory | defeat | fled | refused
    [System.Collections.Generic.List[string]] $Lines = [System.Collections.Generic.List[string]]::new()
    [string] $ConsumedItem
}

# Base des moteurs de combat, sans UI. Un moteur = une classe derivee + une cle dans dunge_combat_engines.
class CombatEngine {
    [Player] $Player
    [Foe] $Monster
    [DungeRng] $Rng
    [System.Collections.Generic.List[string]] $Log = [System.Collections.Generic.List[string]]::new()
    hidden [string] $outcome = 'continue'

    [void] Init([Player] $player, [Foe] $monster, [DungeRng] $rng) {
        $this.Player = $player
        $this.Monster = $monster
        $this.Rng = $rng
    }

    [string[]] Actions() { return @() }

    [string] ActionLabel([string] $action) { return $action }

    # $true : l'ecran demande un consommable de combat avant d'appeler Act
    [bool] NeedsItem([string] $action) { return $false }

    # prochaine action annoncee : @{ label; symbol; color; min; max; hidden }, ou $null
    [hashtable] IntentPreview() { return $null }

    # attaque de base du joueur, meme forme qu'IntentPreview, ou $null
    [hashtable] AttackPreview() { return $null }

    [CombatResult] Act([string] $action, [string] $itemKey) {
        throw "CombatEngine.Act : a surcharger"
    }

    [bool] IsOver() {
        return $this.outcome -ne 'continue'
    }
}
