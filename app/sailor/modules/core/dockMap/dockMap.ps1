
class DockMap {
    static [System.Collections.Generic.List[String]]    $dockLocations

    static [void] init() {
        $list = [System.Collections.Generic.List[String]]::new()
        foreach ($r in @([SailorDb]::GetInstance().Query('SELECT path FROM dock ORDER BY rowid'))) {
            $list.Add([string]$r.path)
        }
        [DockMap]::dockLocations = $list
    }

    static [void] listDocks() {
        if ($null -eq [DockMap]::dockLocations) {
            [DockMap]::init()
        }
        
        [DockMap]::dockLocations | ForEach-Object {
            Write-Host $_
        }
    }

    # Chemin absolu sans separateur final (sauf racine type C:\)
    static [string] normalize([string] $path) {
        if ([string]::IsNullOrWhiteSpace($path)) { return '' }
        $full = [IO.Path]::GetFullPath($path)
        $root = [IO.Path]::GetPathRoot($full)
        if ($full.Length -gt $root.Length) { $full = $full.TrimEnd('\') }
        return $full
    }

    static [bool] containsPath([string] $path) {
        $n = [DockMap]::normalize($path)
        foreach ($d in [DockMap]::dockLocations) {
            if ([string]::Equals([DockMap]::normalize($d), $n, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
        return $false
    }

    static [bool] isDock([string] $path) {

        if ($null -eq [DockMap]::dockLocations) {
            [DockMap]::init()
        }

        return [DockMap]::containsPath($path)
    }

    static [void] addDock([string] $path) {
        if ($null -eq [DockMap]::dockLocations) {
            [DockMap]::init()
        }
        $n = [DockMap]::normalize($path)
        if ($n -eq '') { return }
        if (-not [DockMap]::containsPath($n)) {
            $db = [SailorDb]::GetInstance()
            $exists = $db.Scalar('SELECT 1 FROM dock WHERE lower(path)=lower(@p)', @{ p = $n })
            if ($null -eq $exists) {
                $db.Query('INSERT OR IGNORE INTO dock (path,added_at) VALUES (@p,@a)', @{ p = $n; a = [SailorDb]::Now() }) | Out-Null
            }
            [DockMap]::dockLocations.Add($n)
        }
    }

    static [void] removeDock([string] $path) {
        if ($null -eq [DockMap]::dockLocations) {
            [DockMap]::init()
        }
        $n = [DockMap]::normalize($path)
        [SailorDb]::GetInstance().Query('DELETE FROM dock WHERE lower(path)=lower(@p)', @{ p = $n }) | Out-Null
        $toRemove = @([DockMap]::dockLocations | Where-Object { [string]::Equals([DockMap]::normalize($_), $n, [StringComparison]::OrdinalIgnoreCase) })
        foreach ($d in $toRemove) { [DockMap]::dockLocations.Remove($d) | Out-Null }
    }

    # Port le plus proche : port courant sinon plus long prefixe commun (segments, insensible a la casse), puis ecart de profondeur
    static [string] closestDock([string] $current) {
        if ($null -eq [DockMap]::dockLocations) { [DockMap]::init() }
        if ([DockMap]::containsPath($current)) { return $current }
        $cur = @([DockMap]::normalize($current).Split('\') | Where-Object { $_ -ne '' })
        $best = ''
        $bestCommon = -1
        $bestGap = [int]::MaxValue
        foreach ($d in [DockMap]::dockLocations) {
            $seg = @([DockMap]::normalize($d).Split('\') | Where-Object { $_ -ne '' })
            $common = 0
            $max = [math]::Min($cur.Count, $seg.Count)
            while ($common -lt $max -and [string]::Equals($cur[$common], $seg[$common], [StringComparison]::OrdinalIgnoreCase)) { $common++ }
            $gap = [math]::Abs($cur.Count - $seg.Count)
            if ($common -gt $bestCommon -or ($common -eq $bestCommon -and $gap -lt $bestGap)) {
                $best = $d; $bestCommon = $common; $bestGap = $gap
            }
        }
        return $best
    }

    # nombre de segments entre deux chemins via l'ancetre commun (montees + descentes)
    static [int] PathDistance([string] $from, [string] $to) {
        $a = @($from -split '[\\/]' | Where-Object { $_ })
        $b = @($to -split '[\\/]' | Where-Object { $_ })
        $common = 0
        while ($common -lt $a.Count -and $common -lt $b.Count -and $a[$common] -eq $b[$common]) { $common++ }
        return ($a.Count - $common) + ($b.Count - $common)
    }

}

class DockMapRenderer {
    # lignes body de la carte des ports
    static [object[]] MapLines() {
        if ($null -eq [DockMap]::dockLocations) { [DockMap]::init() }

        $current = (Get-Location).Path
        $side = @{ text = ' ║'; color = 'DarkYellow' }
        $lines = @(
            @{ text = ' ╔══════════════════════════════════════════  '; color = 'DarkYellow' }
            @{ segments = @($side, @{ text = '    ~  C A R T E   D E S   P O R T S  ~'; color = 'Magenta' }) }
            @{ text = ' ╠══════════════════════════════════════════  '; color = 'DarkYellow' }
            $side
            @{ text = ' ║--> Emplacement actuel :'; color = 'DarkYellow' }
            @{ segments = @($side, @{ text = "   $current"; color = 'White' }) }
            $side
            @{ text = ' ║~~ Ports connus :'; color = 'Yellow' }
            $side
        )

        $closest = [DockMap]::closestDock($current)
        $inDock = [DockMap]::isDock($current)

        foreach ($dock in @([DockMap]::dockLocations)) {
            $isCurrent = [string]::Equals([DockMap]::normalize($dock), [DockMap]::normalize($current), [StringComparison]::OrdinalIgnoreCase)

            $color = if ($isCurrent) { "Green" } else { "White" }
            $tag = if ($isCurrent) { " ◄ vous êtes ici" } else { "" }

            $lines += @{ segments = @(
                    @{ text = ' ║> '; color = 'Yellow' }
                    @{ text = $dock; color = $color }
                    @{ text = $tag; color = 'Green' }
                ) }
        }

        $lines += $side
        $lines += @{ text = ' ╠≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈'; color = 'DarkYellow' }
        if (-not $inDock -and $closest -ne "") {
            $lines += @{ segments = @(@{ text = ' ║  Port le plus proche : '; color = 'DarkGray' }, @{ text = $closest; color = 'Green' }) }
        }
        elseif ($inDock) {
            $lines += @{ segments = @(@{ text = ' ║  '; color = 'DarkYellow' }, @{ text = 'Vous êtes dans un port !'; color = 'Magenta' }) }
        }
        else {
            $lines += @{ segments = @(@{ text = ' ║ '; color = 'DarkYellow' }, @{ text = 'Aucun port enregistré.'; color = 'Red' }) }
        }
        $lines += @{ text = ' ╚≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈≈'; color = 'DarkYellow' }
        return $lines
    }
}

class DockMapMenu {
    static [string] Menu() {
        return [SailorScreen]::Json('~~ CARTE ~~', 'Ports connus', 'DarkYellow', @([SailorScreen]::Back('Retour')), [DockMapRenderer]::MapLines())
    }

    static [void] Show() {
        [void][SailorScreen]::Choose([DockMapMenu]::Menu())
    }
}
Class DockMenu {
    static [string] main() {
        $menu = @{
            title    = "~~ PORT ~~"
            subtitle = "Bienvenue au port [$((Get-Location).Path)]"
            color    = "Green"
            mode     = "select"
            options  = @()
        }
        $optionIndex = 1

        $options = @{
            key     = ($optionIndex++).ToString()
            label   = "Aller au marchand"
            command = "merchant"
            color   = "DarkYellow"
        }
        $menu.options += $options

        
        $options = @{
            key      = "R"
            label    = "Retour"
            command  = "back"
            color    = "Gray"
            catchAll = $true
        }
        $menu.options += $options

        # Quitter
        $options = @{
            key     = "Q"
            label   = "Quitter le programme"
            command = "exit"
            color   = "Gray"
        }
        $menu.options += $options
        return $menu | ConvertTo-Json -Depth 5
    }
}