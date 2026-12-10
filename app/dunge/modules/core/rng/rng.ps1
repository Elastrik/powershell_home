# RNG de run : chaque tirage derive de (graine, compteur) ; le compteur est persiste avec le run
class DungeRng {
    [long] $Seed
    [long] $Counter

    DungeRng([long] $seed, [long] $counter) {
        $this.Seed = $seed
        $this.Counter = $counter
    }

    # FNV-1a 32 bits sur la chaine en minuscules : stable entre sessions (pas de GetHashCode)
    static [long] Fnv1a([string] $text) {
        [long] $h = 2166136261
        foreach ($b in [System.Text.Encoding]::UTF8.GetBytes($text.ToLowerInvariant())) {
            $h = (($h -bxor $b) * 16777619) -band 4294967295
        }
        return $h
    }

    static [System.Random] For([string] $text) {
        return [System.Random]::new([int]([DungeRng]::Fnv1a($text) -band 2147483647))
    }

    # [0, 1[
    [double] NextDouble() {
        $r = [DungeRng]::For("$($this.Seed)|$($this.Counter)")
        $this.Counter++
        return $r.NextDouble()
    }

    # [min, max] bornes incluses
    [int] NextInt([int] $min, [int] $max) {
        if ($max -le $min) { return $min }
        return $min + [int][math]::Floor($this.NextDouble() * ($max - $min + 1))
    }

    [bool] Chance([double] $probability) {
        return ($this.NextDouble() -lt $probability)
    }

    # Tirage pondere : renvoie l'index
    [int] Weighted([double[]] $weights) {
        $total = 0.0
        foreach ($w in $weights) { $total += $w }
        $roll = $this.NextDouble() * $total
        for ($i = 0; $i -lt $weights.Count; $i++) {
            $roll -= $weights[$i]
            if ($roll -lt 0) { return $i }
        }
        return $weights.Count - 1
    }
}
