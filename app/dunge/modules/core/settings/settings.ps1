# Reglages : valeur de la table setting, sinon globale dunge_default_<cle> ou dunge_<cle>
class DungeSettings {
    static [string[]] $Keys = @('start_dir', 'floors_target', 'page_size', 'show_hidden', 'merchant_chance',
        'event_chance', 'combat_engine', 'victory_reward', 'player_base', 'seed')

    static [string] Default([string] $key) {
        foreach ($name in "dunge_default_$key", "dunge_$key") {
            $v = Get-Variable -Name $name -Scope Global -ValueOnly -ErrorAction Ignore
            if ($null -ne $v) { return [string]$v }
        }
        return ''
    }

    static [string] Get([string] $key) {
        $v = [DungeDb]::GetInstance().Scalar('SELECT value FROM setting WHERE key=@k', @{ k = $key })
        if ($null -eq $v) { return [DungeSettings]::Default($key) }
        return [string]$v
    }

    static [int] Int([string] $key) {
        return [int][DungeSettings]::Get($key)
    }

    static [double] Number([string] $key) {
        return [double][DungeSettings]::Get($key)
    }

    static [bool] Flag([string] $key) {
        return ([DungeSettings]::Get($key) -eq 'true')
    }

    static [void] Set([string] $key, [string] $value) {
        [DungeDb]::GetInstance().Query('INSERT INTO setting (key,value,updated_at) VALUES (@k,@v,@d) ON CONFLICT(key) DO UPDATE SET value=excluded.value, updated_at=excluded.updated_at',
            @{ k = $key; v = $value; d = [DungeDb]::Now() }) | Out-Null
    }

    static [void] Reset([string] $key) {
        [DungeDb]::GetInstance().Query('DELETE FROM setting WHERE key=@k', @{ k = $key }) | Out-Null
    }

    # Valeur normalisee, ou $null si le format est inutilisable
    static [object] Normalize([string] $key, [string] $value) {
        $v = $value.Trim()
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        $int = 0
        $num = 0.0
        if ($key -in 'floors_target', 'page_size') {
            if ([int]::TryParse($v, [ref]$int) -and $int -ge 1) { return [string]$int }
            return $null
        }
        if ($key -in 'victory_reward', 'seed') {
            if ([int]::TryParse($v, [ref]$int) -and $int -ge 0) { return [string]$int }
            return $null
        }
        if ($key -in 'merchant_chance', 'event_chance') {
            if ([double]::TryParse($v.Replace(',', '.'), [System.Globalization.NumberStyles]::Float, $inv, [ref]$num)) { return $num.ToString($inv) }
            return $null
        }
        if ($key -eq 'show_hidden') {
            if ($v -match '^(true|oui|o|1)$') { return 'true' }
            if ($v -match '^(false|non|n|0)$') { return 'false' }
            return $null
        }
        if ($key -eq 'combat_engine') {
            if ($global:dunge_combat_engines.ContainsKey($v)) { return $v }
            return $null
        }
        if ($key -eq 'start_dir') {
            return (dunge_ResolveDir $v)
        }
        if ($key -eq 'player_base') {
            try {
                $h = ConvertFrom-Json -InputObject $v -AsHashtable
                foreach ($stat in 'hp', 'atk', 'def', 'crit', 'dodge', 'spd') {
                    if (-not $h.ContainsKey($stat)) { return $null }
                    $int = [int]$h[$stat]
                }
                return $v
            } catch { return $null }
        }
        return $v
    }
}
