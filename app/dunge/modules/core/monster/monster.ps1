# Generation deterministe des monstres (graine de run + chemin)
class MonsterFactory {
    [long] $Seed
    # une regle par critere : param($stats, $file, $cfg) ; ajouter une regle = ajouter un element
    hidden [scriptblock[]] $rules

    MonsterFactory([long] $seed) {
        $this.Seed = $seed
        $this.rules = @(
            # taille -> PV
            { param($s, $file, $cfg) $s.hp += [math]::Floor([math]::Log($file.Length + 1, 2) * $cfg['hpPerLog2']) }
            # age -> ATK
            {
                param($s, $file, $cfg)
                $years = [math]::Max(0, [math]::Floor(([datetime]::Now - $file.LastWriteTime).TotalDays / 365.25))
                $s.atk += [math]::Min($years * $cfg['atkPerYear'], $cfg['atkYearCap'])
            }
            # nom court -> SPD
            {
                param($s, $file, $cfg)
                $len = [System.IO.Path]::GetFileNameWithoutExtension($file.Name).Length
                $s.spd += [math]::Max(0, $cfg['nameSpeedLength'] - $len) / 2
            }
            # attributs
            {
                param($s, $file, $cfg)
                if ($file.Attributes -band [System.IO.FileAttributes]::ReadOnly) { $s.def += $cfg['readOnlyDef'] }
                if ($file.Attributes -band [System.IO.FileAttributes]::Hidden) { $s.dodge += $cfg['hiddenDodge'] }
            }
        )
    }

    [hashtable] FromFile([System.IO.FileInfo] $file, [int] $depth, [bool] $elite) {
        $catalog = [DungeCatalog]::GetInstance()
        $cfg = $catalog.Monsters['scaling']
        $typeKey = $catalog.TypeForExtension($file.Extension)
        $type = $catalog.Type($typeKey)
        $stats = [MonsterFactory]::Copy($type['base'])
        foreach ($rule in $this.rules) { & $rule $stats $file $cfg }

        $mult = 1.0
        $reward = [double]$type['reward']
        $kind = 'file'
        if ($elite) {
            $kind = 'elite'
            $mult = [double]$catalog.Monsters['elite']['mult']
            $reward *= [double]$catalog.Monsters['elite']['rewardMult']
        }
        $rng = [DungeRng]::For("$($this.Seed)|$($file.FullName)|$($file.Name)")
        return $this.Finish($kind, $file.Name, $typeKey, $stats, $mult, $reward, $depth, $rng)
    }

    # Gardien d'une porte : stats selon le nombre d'entrees du sous-dossier
    [hashtable] FromDoor([string] $dirPath, [string] $dirName, [int] $entryCount, [int] $depth) {
        $guardian = [DungeCatalog]::GetInstance().Monsters['guardian']
        $stats = [MonsterFactory]::Copy($guardian['base'])
        $log = [math]::Log($entryCount + 1, 2)
        $stats.hp += [math]::Floor($log * $guardian['hpPerLog2'])
        $stats.atk += [math]::Floor($log * $guardian['atkPerLog2'])
        $rng = [DungeRng]::For("$($this.Seed)|$dirPath|$dirName")
        return $this.Finish('guardian', $dirName, 'guardian', $stats, 1.0, [double]$guardian['reward'], $depth, $rng)
    }

    [hashtable] Boss([string] $dirPath, [string] $dirName, [int] $depth) {
        $boss = [DungeCatalog]::GetInstance().Monsters['boss']
        $stats = [MonsterFactory]::Copy($boss['base'])
        $rng = [DungeRng]::For("$($this.Seed)|$dirPath|boss")
        return $this.Finish('boss', $dirName, 'boss', $stats, [double]$boss['mult'], [double]$boss['reward'], $depth, $rng)
    }

    # Mimic elite sorti d'un coffre ('<' est interdit dans un nom de fichier : aucune collision)
    [hashtable] Chest([string] $dirPath, [int] $depth) {
        $catalog = [DungeCatalog]::GetInstance()
        $type = $catalog.Type('mimic')
        $elite = $catalog.Monsters['elite']
        $stats = [MonsterFactory]::Copy($type['base'])
        $rng = [DungeRng]::For("$($this.Seed)|$dirPath|coffre")
        return $this.Finish('elite', '<coffre>', 'mimic', $stats, [double]$elite['mult'], [double]$type['reward'] * [double]$elite['rewardMult'], $depth, $rng)
    }

    static [hashtable] Copy([hashtable] $base) {
        $s = @{}
        foreach ($k in 'hp', 'atk', 'def', 'crit', 'dodge', 'spd') { $s[$k] = [double]$base[$k] }
        return $s
    }

    # variation +-10 %, multiplicateur (elite/boss), profondeur, niveau
    hidden [hashtable] Finish([string] $kind, [string] $name, [string] $typeKey, [hashtable] $stats, [double] $mult, [double] $reward, [int] $depth, [System.Random] $rng) {
        $cfg = [DungeCatalog]::GetInstance().Monsters['scaling']
        $depthMult = 1 + $depth * [double]$cfg['depthFactor']
        $spread = [double]$cfg['variation']
        $m = @{ kind = $kind; source_name = $name; type_key = $typeKey }
        foreach ($k in 'hp', 'atk', 'def', 'crit', 'dodge', 'spd') {
            $variation = 1 + ($rng.NextDouble() * 2 - 1) * $spread
            # crit et esquive sont des pourcentages : pas de multiplicateur elite/boss, et un plafond
            if ($k -eq 'crit' -or $k -eq 'dodge') {
                $m[$k] = [int][math]::Min([math]::Round($stats[$k] * $variation * $depthMult), [double]$cfg["${k}Cap"])
            }
            else {
                $m[$k] = [int][math]::Round($stats[$k] * $variation * $mult * $depthMult)
            }
        }
        $m.hp = [int][math]::Max(1, $m.hp)
        $m.atk = [int][math]::Max(1, $m.atk)
        $m.hp_max = $m.hp
        $m.level = [int][math]::Floor(($m.hp + $m.atk * 3 + $m.def * 3) / 10)
        $m.reward_octets = [int][math]::Round($reward * $depthMult)
        return $m
    }
}
