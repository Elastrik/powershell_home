# FeeModel : frais fixes par palier (bornes incluses), pourcentage au-dela du dernier
class FeeModel {
    hidden [object[]] $tiers
    hidden [decimal] $abovePct

    FeeModel([hashtable]$settings) {
        $this.tiers = @($settings.Tiers)
        $this.abovePct = $settings.AbovePct
    }

    # Montants en centimes ; le pourcentage est arrondi au centime superieur
    [long] Fee([long]$gross) {
        foreach ($t in $this.tiers) {
            if ($gross -le $t.Max) { return [long]$t.Fixed }
        }
        return [long][Math]::Ceiling([decimal]$gross * $this.abovePct / 100)
    }
}
