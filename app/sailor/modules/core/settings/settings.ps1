class SailorSettings {

    static [object[]] Definitions() {
        return @(
            @{ Name = 'fleet.tick_minutes';    Label = 'Intervalle du tick de la flotte (min)'; Type = 'int'; Default = [int]$global:sailor_setting_fleet_tick_minutes;    Min = 1; Max = 1440 }
            @{ Name = 'fleet.max_gb_per_trip'; Label = 'Volume max par voyage (Go)';            Type = 'int'; Default = [int]$global:sailor_setting_fleet_max_gb_per_trip; Min = 1; Max = 100 }
        )
    }

    hidden static [hashtable] Find([string] $name) {
        foreach ($def in [SailorSettings]::Definitions()) {
            if ($def.Name -eq $name) { return $def }
        }
        throw "Parametre inconnu : '$name'"
    }

    static [object] Get([string] $name) {
        $def = [SailorSettings]::Find($name)
        $raw = [SailorDb]::GetInstance().GetMeta("setting.$name")
        if ($null -ne $raw) {
            $parsed = 0
            if ([int]::TryParse([string]$raw, [ref]$parsed)) { return $parsed }
        }
        return [int]$def.Default
    }

    static [void] Set([string] $name, [object] $value) {
        $def = [SailorSettings]::Find($name)
        $text = [string]$value
        $parsed = 0
        if ($value -is [double] -or $value -is [single] -or $value -is [decimal] -or -not [int]::TryParse($text.Trim(), [ref]$parsed)) {
            throw "Valeur invalide pour '$name' : entier attendu (recu '$text')"
        }
        if ($parsed -lt $def.Min -or $parsed -gt $def.Max) {
            throw "Valeur hors bornes pour '$name' : $($def.Min) a $($def.Max) (recu $parsed)"
        }
        [SailorDb]::GetInstance().SetMeta("setting.$name", $parsed)
    }
}
