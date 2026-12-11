# shipyard : workers de la flotte (fisher, cargo)
# Contrat worker : Work($boat,$site), Unload($boat,$site) (cargo), Remaining($site)
# Le B d'un cargo est dans $boat.site_target (affectation), le A dans $site.path.
# Valeurs de vente : sans Bag/Wallet (pas de bonus), sans Get-Location.

class ShipyardHelper {

    # dossier exclu du parcours : lien/jonction, depot git, port, dossier d'un autre chantier
    static [bool] IsExcludedDir([System.IO.DirectoryInfo] $d) {
        if ($d.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return $true }
        if (Test-Path -LiteralPath (Join-Path $d.FullName '.git')) { return $true }
        if ($null -eq [DockMap]::dockLocations) { [DockMap]::init() }
        if ([DockMap]::isDock($d.FullName)) { return $true }
        if ([Fleet]::IsSite($d.FullName) -ne '') { return $true }
        return $false
    }

    # sous-dossiers de la portee (A exclu), largeur d'abord : @{ Path; Depth }
    # non recursif = enfants directs ; un dossier exclu n'est ni renvoye ni parcouru
    static [hashtable[]] ScopeDirs([string] $root, [bool] $recursive) {
        $res = [System.Collections.Generic.List[hashtable]]::new()
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { return $res.ToArray() }
        $queue = [System.Collections.Generic.Queue[hashtable]]::new()
        $queue.Enqueue(@{ Path = $root; Depth = 0 })
        while ($queue.Count -gt 0) {
            $cur = $queue.Dequeue()
            foreach ($d in @(Get-ChildItem -LiteralPath $cur.Path -Directory -ErrorAction SilentlyContinue)) {
                if ([ShipyardHelper]::IsExcludedDir($d)) { continue }
                $h = @{ Path = $d.FullName; Depth = [int]$cur.Depth + 1 }
                $res.Add($h)
                if ($recursive) { $queue.Enqueue($h) }
            }
        }
        return $res.ToArray()
    }

    # fichiers de la portee : racine d'abord, puis profondeur croissante, plus gros d'abord
    static [object[]] ScopeFiles([string] $root, [bool] $recursive) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { return @() }
        $all = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($f in @(Get-ChildItem -LiteralPath $root -File -ErrorAction SilentlyContinue)) {
            $all.Add(@{ F = $f; D = 0 })
        }
        if ($recursive) {
            foreach ($d in @([ShipyardHelper]::ScopeDirs($root, $true))) {
                foreach ($f in @(Get-ChildItem -LiteralPath $d.Path -File -ErrorAction SilentlyContinue)) {
                    $all.Add(@{ F = $f; D = [int]$d.Depth })
                }
            }
        }
        $sorted = @($all.ToArray() | Sort-Object @{ Expression = { $_.D } }, @{ Expression = { $_.F.Length }; Descending = $true })
        return @($sorted | ForEach-Object { $_.F })
    }

    # fichiers deja 'skipped'/'failed' sur ce chantier : sinon re-selectionnes a chaque voyage
    static [System.Collections.Generic.HashSet[string]] Failed([int] $siteId) {
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($r in @([SailorDb]::GetInstance().Query("SELECT DISTINCT source FROM fleet_log WHERE site_id = @s AND action IN ('skipped','failed')", @{ s = $siteId }))) {
            [void]$set.Add([string]$r.source)
        }
        return $set
    }

    # fichiers en transit dans la cale d'un autre cargo du chantier
    static [System.Collections.Generic.HashSet[string]] InTransit([int] $siteId, [long] $exceptBoatId) {
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($r in @([SailorDb]::GetInstance().Query("SELECT cargo_payload FROM fleet_boat WHERE site_id = @s AND id <> @b AND cargo_payload IS NOT NULL AND cargo_payload <> ''", @{ s = $siteId; b = $exceptBoatId }))) {
            foreach ($p in @(ConvertFrom-Json -InputObject ([string]$r.cargo_payload))) {
                if (-not [string]::IsNullOrEmpty([string]$p)) { [void]$set.Add([string]$p) }
            }
        }
        return $set
    }

    # fichiers du chantier hors echecs et hors transit, limites capacite et Go par voyage
    static [object[]] SelectFiles([hashtable] $site, [int] $capacity, [long] $boatId) {
        $failed = [ShipyardHelper]::Failed([int]$site.id)
        $transit = [ShipyardHelper]::InTransit([int]$site.id, $boatId)
        $files = @([ShipyardHelper]::ScopeFiles([string]$site.path, ([int]$site.recursive -eq 1)) | Where-Object { -not $failed.Contains($_.FullName) -and -not $transit.Contains($_.FullName) })
        $maxBytes = [double][SailorSettings]::Get('fleet.max_gb_per_trip') * 1GB
        $sel = [System.Collections.Generic.List[object]]::new()
        $total = [double]0
        foreach ($f in $files) {
            if ($sel.Count -ge $capacity) { break }
            if ($sel.Count -gt 0 -and ($total + $f.Length) -gt $maxBytes) { continue }
            $sel.Add($f)
            $total += $f.Length
        }
        return $sel.ToArray()
    }

    # recifs de la portee (dossiers vides), hors echecs de casse, profondeur decroissante
    static [object[]] FindReefs([hashtable] $site) {
        $failed = [ShipyardHelper]::Failed([int]$site.id)
        $dirs = @([ShipyardHelper]::ScopeDirs([string]$site.path, ([int]$site.recursive -eq 1)) | Sort-Object @{ Expression = { $_.Depth }; Descending = $true })
        return @($dirs | Where-Object { -not $failed.Contains([string]$_.Path) -and [Reef]::IsReef([string]$_.Path) })
    }

    static [bool] SiteCanBreak([hashtable] $site) {
        if ([int]$site.break_reefs -ne 1) { return $false }
        foreach ($b in @([Fleet]::GetInstance().GetSiteBoats([int]$site.id))) {
            if ([bool]$b.can_break_reefs) { return $true }
        }
        return $false
    }

    # reste a faire : fichiers a traiter + recifs a briser
    static [int] Remaining([hashtable] $site) {
        $failed = [ShipyardHelper]::Failed([int]$site.id)
        $transit = [ShipyardHelper]::InTransit([int]$site.id, 0)
        $n = @([ShipyardHelper]::ScopeFiles([string]$site.path, ([int]$site.recursive -eq 1)) | Where-Object { -not $failed.Contains($_.FullName) -and -not $transit.Contains($_.FullName) }).Count
        if ([ShipyardHelper]::SiteCanBreak($site)) { $n += @([ShipyardHelper]::FindReefs($site)).Count }
        return $n
    }

    # simulation a la pose
    static [hashtable] Simulate([string] $path, [bool] $recursive, [bool] $breakReefs) {
        $files = @([ShipyardHelper]::ScopeFiles($path, $recursive))
        $bytes = [long]0
        foreach ($f in $files) { $bytes += $f.Length }
        $reefs = 0
        if ($breakReefs) {
            foreach ($d in @([ShipyardHelper]::ScopeDirs($path, $recursive))) {
                if ([Reef]::IsReef([string]$d.Path)) { $reefs++ }
            }
        }
        return @{ Files = $files.Count; Bytes = $bytes; Reefs = $reefs }
    }

    # valeur cargo (§2.6) : price + part route, sans bonus
    static [int] CargoValue([System.IO.FileInfo] $fi, [string] $from, [string] $to) {
        $p = [Parcel]::new($fi)
        $p.route = [DockMap]::PathDistance($from, $to)
        return [int][Math]::Round($p.price + $p.GetRoutePart())
    }
}

class FisherWorker {
    static [scriptblock] $Disposer = {
        param($p)
        Add-Type -AssemblyName Microsoft.VisualBasic
        [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p, 'OnlyErrorDialogs', 'SendToRecycleBin')
    }

    [int] Remaining($site) { return [ShipyardHelper]::Remaining($site) }

    [hashtable] Work($boat, $site) {
        $sel = [ShipyardHelper]::SelectFiles($site, [int]$boat.capacity, [long]$boat.id)
        $fleet = [Fleet]::GetInstance()
        $value = 0
        $done = 0
        $failed = 0
        foreach ($fi in $sel) {
            try {
                $v = [FishFile]::new($fi).GetBaseSaleValue()
                $size = $fi.Length
                $name = $fi.FullName
                & ([FisherWorker]::Disposer) $name
                $value += $v
                $done++
                $fleet.Log($boat.id, $site.id, 'recycled', $name, $null, $size, $v, $null)
            }
            catch {
                $failed++
                $fleet.Log($boat.id, $site.id, 'failed', $fi.FullName, $null, $fi.Length, $null, $_.Exception.Message)
            }
        }
        return @{
            Value   = $value
            Files   = $done
            Payload = $null
            Message = "$done recycle(s), $failed echec(s)"
        }
    }
}

class CargoWorker {

    [int] Remaining($site) { return [ShipyardHelper]::Remaining($site) }

    # casse les recifs de la portee (Corbeille) si le chantier l'autorise et que le bateau a le Briseroc
    [hashtable] BreakReefs($boat, $site) {
        $count = 0
        $value = 0
        if ([int]$site.break_reefs -ne 1 -or -not [bool]$boat.can_break_reefs) { return @{ Count = 0; Value = 0 } }
        $fleet = [Fleet]::GetInstance()
        Add-Type -AssemblyName Microsoft.VisualBasic
        $failed = [ShipyardHelper]::Failed([int]$site.id)
        $dirs = @([ShipyardHelper]::ScopeDirs([string]$site.path, ([int]$site.recursive -eq 1)) | Sort-Object @{ Expression = { $_.Depth }; Descending = $true })
        foreach ($d in $dirs) {
            $p = [string]$d.Path
            if ($failed.Contains($p)) { continue }
            # reevalue a chaque dossier : un parent vide par la casse d'un enfant est brise aussi
            if (-not [Reef]::IsReef($p)) { continue }
            try {
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p, 'OnlyErrorDialogs', 'SendToRecycleBin')
                if (Test-Path -LiteralPath $p) { throw 'dossier toujours present' }
                $prime = [int]$global:sailor_reef_reward
                $count++
                $value += $prime
                $fleet.Log($boat.id, $site.id, 'reef', $p, $null, $null, $prime, $null)
            }
            catch {
                $fleet.Log($boat.id, $site.id, 'failed', $p, $null, $null, $null, $_.Exception.Message)
            }
        }
        return @{ Count = $count; Value = $value }
    }

    # chargement : aucun deplacement, le payload est la liste des chemins
    [hashtable] Work($boat, $site) {
        $reefs = $this.BreakReefs($boat, $site)
        $sel = [ShipyardHelper]::SelectFiles($site, [int]$boat.capacity, [long]$boat.id)
        $paths = @($sel | ForEach-Object { $_.FullName })
        return @{
            Value   = $reefs.Value
            Files   = 0
            Payload = $paths
            Message = "$($paths.Count) fichier(s) charge(s), $($reefs.Count) recif(s) brise(s)"
        }
    }

    [hashtable] Unload($boat, $site) {
        $fleet = [Fleet]::GetInstance()
        $dest = [string]$boat.site_target
        $value = 0
        $moved = 0
        $renamed = 0
        $skipped = 0
        $failed = 0
        $payload = @()
        if ($boat.cargo_payload -is [string] -and $boat.cargo_payload -ne '') {
            $payload = @(ConvertFrom-Json -InputObject $boat.cargo_payload)
        }
        elseif ($null -ne $boat.payload) { $payload = @($boat.payload) }
        foreach ($src in $payload) {
            if ([string]::IsNullOrEmpty([string]$src)) { continue }
            if (-not (Test-Path -LiteralPath $src -PathType Leaf)) {
                $skipped++
                $fleet.Log($boat.id, $site.id, 'skipped', $src, $null, $null, $null, 'disparu')
                continue
            }
            $name = Split-Path -Leaf $src
            $newPath = Join-Path $dest $name
            $wasRenamed = $false
            if (Test-Path -LiteralPath $newPath) {
                $base = [System.IO.Path]::GetFileNameWithoutExtension($name)
                $ext = [System.IO.Path]::GetExtension($name)
                $n = 2
                do {
                    $newPath = Join-Path $dest ("{0} ({1}){2}" -f $base, $n, $ext)
                    $n++
                } while (Test-Path -LiteralPath $newPath)
                $wasRenamed = $true
            }
            try {
                $fi = Get-Item -LiteralPath $src -ErrorAction Stop
                $v = [ShipyardHelper]::CargoValue($fi, [string]$site.path, $dest)
                $size = $fi.Length
                Move-Item -LiteralPath $src -Destination $newPath -ErrorAction Stop
                $value += $v
                $moved++
                $reason = $null
                if ($wasRenamed) { $renamed++; $reason = 'renommé' }
                $fleet.Log($boat.id, $site.id, 'moved', $src, $newPath, $size, $v, $reason)
            }
            catch {
                $failed++
                $fleet.Log($boat.id, $site.id, 'failed', $src, $null, $null, $null, $_.Exception.Message)
            }
        }
        return @{
            Value   = $value
            Files   = $moved
            Renamed = $renamed
            Message = "$moved deplace(s), $renamed renomme(s), $skipped ignore(s), $failed echec(s)"
        }
    }
}

[Fleet]::RegisterWorker('fisher', [FisherWorker]::new())
[Fleet]::RegisterWorker('cargo', [CargoWorker]::new())

# ---------------------------------------------------------------------------
# Menus (§7, §2.8) : JSON dynamique -> [Menu]::New ; toutes les options font "exit"
# (Show() rend la main apres un choix, la boucle est geree ici).
# ---------------------------------------------------------------------------

class ShipyardMenu {

    static [hashtable] Opt([string] $key, [string] $label, [string] $color) {
        return @{ key = $key; label = $label; command = 'exit'; color = $color }
    }

    # option de retour : Q, aussi choisie par Echap
    static [hashtable] Back([string] $label) { return [SailorScreen]::Back($label) }

    # ligne body "Libelle : valeur" avec le libelle colore
    static [hashtable] FieldLine([string] $label, [string] $value, [string] $valueColor) {
        return @{ segments = @(
                @{ text = " $label"; color = 'Cyan' }
                @{ text = ' : '; color = 'DarkGray' }
                @{ text = $value; color = $valueColor }
            ) }
    }

    static [string] Short([string] $s, [int] $max) {
        if ($s.Length -le $max) { return $s }
        return $s.Substring(0, $max - 1) + '…'
    }

    static [string] Devise() { return [string][Wallet]::GetInstance().devise }

    static [string] Money([object] $v) { return ('{0:N0}{1}' -f [long]$v, [ShipyardMenu]::Devise()) }

    static [void] Pause() { Read-Host 'Entrée pour continuer' | Out-Null }

    static [void] Err([string] $msg) { Write-Host $msg -ForegroundColor Red }

    static [string] Size([long] $bytes) {
        if ($bytes -ge 1GB) { return ('{0:N1} Go' -f ($bytes / 1GB)) }
        if ($bytes -ge 1MB) { return ('{0:N1} Mo' -f ($bytes / 1MB)) }
        return ('{0:N0} Ko' -f ($bytes / 1KB))
    }

    static [bool] Yes([string] $answer) { return ($answer -match '^[oOyY]') }

    # ----- ecran principal : chantiers -----
    static [string] GetMainJson() {
        $opts = [System.Collections.Generic.List[hashtable]]::new()
        $sites = @([Fleet]::GetInstance().GetSites())
        $i = 0
        foreach ($s in $sites) {
            $i++
            $opts.Add([ShipyardMenu]::Opt([string]$i, "Chantier : $(Split-Path -Leaf ([string]$s.path))", 'White'))
        }
        $opts.Add([ShipyardMenu]::Opt('P', 'Poser un chantier', 'Green'))
        $opts.Add([ShipyardMenu]::Opt('F', 'Flotte', 'White'))
        $opts.Add([ShipyardMenu]::Opt('C', 'Tout encaisser', 'Yellow'))
        $opts.Add([ShipyardMenu]::Opt('E', 'Événements', 'Cyan'))
        $opts.Add([ShipyardMenu]::Opt('T', 'Avancer d''une étape', 'White'))
        $opts.Add([ShipyardMenu]::Opt('S', 'Automatisation', 'White'))
        $opts.Add([ShipyardMenu]::Opt('?', 'Aide', 'Cyan'))
        $opts.Add([ShipyardMenu]::Back('Quitter'))
        return [SailorScreen]::Json('~~ CHANTIERS ~~', 'Dossiers en chantier', 'Cyan', $opts.ToArray(), [ShipyardMenu]::MainLines())
    }

    static [string] SiteOptions([hashtable] $s) {
        $o = @()
        if ([int]$s.recursive -eq 1) { $o += 'sous-dossiers' }
        if ([int]$s.break_reefs -eq 1) { $o += 'récifs' }
        if ($o.Count -eq 0) { return '—' }
        return ($o -join ', ')
    }

    static [object[]] MainLines() {
        $fleet = [Fleet]::GetInstance()
        $boats = @($fleet.GetBoats())
        $sites = @($fleet.GetSites())
        $hold = [long]0
        $assigned = 0
        foreach ($b in $boats) {
            $hold += [long]$b.trip_value
            if ($null -ne $b.site_id) { $assigned++ }
        }
        $unread = $fleet.UnreadCount()
        $lines = @(
            @{ text = (" CHANTIERS  ({0} en cours · {1} bateau(x) · en cale {2} · soldes {3} · {4} événement(s) non lus)" -f $sites.Count, $assigned, [ShipyardMenu]::Money($hold), [ShipyardMenu]::Money($fleet.TotalBalance()), $unread); color = 'Cyan' }
            @{ text = (" {0,-3}{1,-22}{2,-24}{3,-10}{4,-16}{5}" -f '#', 'Chantier', 'Options', 'Statut', 'Bateaux', 'Voyages'); color = 'DarkGray' }
        )
        $i = 0
        foreach ($s in $sites) {
            $i++
            $sb = @($fleet.GetSiteBoats([int]$s.id))
            $cnt = "$($sb.Count)"
            if ($sb.Count -gt 0 -and @($sb | Where-Object { [string]$_.state -ne 'idle' }).Count -eq 0) { $cnt += ' (au port)' }
            $stLabel = 'actif'
            $stColor = 'Green'
            if ([string]$s.status -eq 'suspended') { $stLabel = 'suspendu'; $stColor = 'Yellow' }
            $lines += @{ segments = @(
                    @{ text = (" {0,-3}{1,-22}{2,-24}" -f $i, [ShipyardMenu]::Short((Split-Path -Leaf ([string]$s.path)), 21), [ShipyardMenu]::Short([ShipyardMenu]::SiteOptions($s), 23)) }
                    @{ text = ('{0,-10}' -f $stLabel); color = $stColor }
                    @{ text = ("{0,-16}{1}" -f $cnt, $s.trips_done) }
                ) }
        }
        if ($sites.Count -eq 0) { $lines += @{ text = ' (aucun chantier — P pour en poser un)'; color = 'DarkGray' } }
        return $lines
    }

    # ----- detail bateau -----
    static [string] GetBoatJson([int] $id) {
        $fleet = [Fleet]::GetInstance()
        $boat = $fleet.GetBoat($id)
        $opts = [System.Collections.Generic.List[hashtable]]::new()
        if ($null -ne $boat) {
            if ($null -ne $boat.site_id) { $opts.Add([ShipyardMenu]::Opt('R', 'Retirer du chantier', 'White')) }
            elseif ([string]$boat.state -ne 'idle') { $opts.Add([ShipyardMenu]::Opt('R', 'Rappeler au port', 'White')) }
            if ([string]$boat.state -eq 'error') { $opts.Add([ShipyardMenu]::Opt('L', 'Relancer', 'Yellow')) }
            $opts.Add([ShipyardMenu]::Opt('C', 'Cale', 'Yellow'))
            $opts.Add([ShipyardMenu]::Opt('J', 'Journal', 'Cyan'))
            $opts.Add([ShipyardMenu]::Opt('M', 'Marchand', 'Yellow'))
            $opts.Add([ShipyardMenu]::Opt('N', 'Renommer', 'White'))
            $opts.Add([ShipyardMenu]::Opt('V', 'Vendre', 'Red'))
        }
        $opts.Add([ShipyardMenu]::Back('Retour'))
        $title = '~~ BATEAU ~~'
        if ($null -ne $boat) { $title = "~~ $($boat.name) ~~" }
        return [SailorScreen]::Json($title, 'Détail', 'Cyan', $opts.ToArray(), [ShipyardMenu]::BoatLines($id))
    }

    static [object[]] BoatLines([int] $id) {
        $fleet = [Fleet]::GetInstance()
        $b = $fleet.GetBoat($id)
        if ($null -eq $b) { return @(@{ text = ' Bateau introuvable'; color = 'Red' }) }
        $lines = @(@{ text = (" {0} ({1}) · capacité {2} (base {3} +{4}) · vitesse {5} (base {6} +{7}) · bonus valeur +{8} %" -f $b.name, $b.type, $b.capacity, $b.base_capacity, ([int]$b.capacity - [int]$b.base_capacity), $b.speed, $b.base_speed, ([int]$b.speed - [int]$b.base_speed), $b.value_bonus); color = 'Cyan' })
        $lines += [ShipyardMenu]::FieldLine('Port', [string]$b.home_port, 'White')
        $lines += [ShipyardMenu]::FieldLine('Position', [string]$b.location, 'White')
        $state = [string][Fleet]::StateLabels[[string]$b.state]
        if ([string]$b.state -eq 'error') { $lines += [ShipyardMenu]::FieldLine('État', "$state — $($b.last_error)", 'Red') }
        else {
            $stColor = 'Yellow'
            if ([string]$b.state -eq 'working') { $stColor = 'Green' }
            elseif ([string]$b.state -eq 'idle') { $stColor = 'DarkGray' }
            $lines += [ShipyardMenu]::FieldLine('État', $state, $stColor)
        }
        $site = $fleet.GetBoatSite($id)
        if ($null -eq $site) { $lines += [ShipyardMenu]::FieldLine('Chantier', '—', 'DarkGray') }
        else {
            $lbl = [string]$site.path
            if (-not [string]::IsNullOrEmpty([string]$b.site_target)) { $lbl += " → $($b.site_target)" }
            $st = 'actif'
            if ([string]$site.status -eq 'suspended') { $st = 'suspendu' }
            $lines += [ShipyardMenu]::FieldLine('Chantier', "$lbl ($st)", 'White')
        }
        $lines += [ShipyardMenu]::FieldLine('Cale', ("{0} ({1} fichier(s))" -f [ShipyardMenu]::Money($b.trip_value), $b.trip_files), 'Yellow')
        return $lines
    }

    # ----- journal d'un bateau -----
    static [string] GetBoatLogJson([int] $id) {
        $title = '~~ JOURNAL ~~'
        $b = [Fleet]::GetInstance().GetBoat($id)
        if ($null -ne $b) { $title = "~~ JOURNAL : $($b.name) ~~" }
        $rows = @([SailorDb]::GetInstance().Query('SELECT * FROM fleet_log WHERE boat_id = @b ORDER BY id DESC LIMIT 20', @{ b = $id }))
        return [SailorScreen]::Json($title, '20 dernières entrées', 'Cyan', @([ShipyardMenu]::Back('Retour')), [ShipyardMenu]::LogLines($rows))
    }

    # une ligne de journal et son jour (pour le separateur)
    static [hashtable] LogLine([hashtable] $l) {
        $labels = @{ recycled = 'recyclé'; moved = 'déplacé'; skipped = 'ignoré'; failed = 'échec'; reef = 'récif' }
        $colors = @{ recycled = 'Green'; moved = 'Cyan'; skipped = 'Yellow'; failed = 'Red'; reef = 'DarkCyan' }
        $dt = [datetime]::MinValue
        $time = '--:--'
        $day = ''
        if ([datetime]::TryParse([string]$l.at, [ref]$dt)) {
            $dt = $dt.ToLocalTime()
            $time = $dt.ToString('HH:mm')
            $day = $dt.ToString('dd/MM')
        }
        $action = [string]$l.action
        $label = $action
        if ($labels.ContainsKey($action)) { $label = $labels[$action] }
        $color = 'White'
        if ($colors.ContainsKey($action)) { $color = $colors[$action] }
        $segments = @(
            @{ text = "  $time "; color = 'DarkGray' }
            @{ text = ('{0,-8}' -f $label); color = $color }
            @{ text = [ShipyardMenu]::Short((Split-Path -Leaf ([string]$l.source)), 40) }
        )
        if (-not [string]::IsNullOrEmpty([string]$l.destination)) {
            $segments += @{ text = ' → ' + (Split-Path -Leaf ([string]$l.destination)); color = 'DarkGray' }
        }
        if (-not [string]::IsNullOrEmpty([string]$l.reason)) {
            $segments += @{ text = " ($($l.reason))"; color = 'DarkGray' }
        }
        if ($null -ne $l.value -and [long]$l.value -gt 0) {
            $segments += @{ text = '  +' + [ShipyardMenu]::Money($l.value); color = 'Yellow' }
        }
        return @{ line = @{ segments = $segments }; day = $day }
    }

    static [object[]] LogLines([object[]] $rows) {
        if ($rows.Count -eq 0) { return @(@{ text = ' Aucune entrée'; color = 'DarkGray' }) }
        $lines = @()
        $lastDay = ''
        foreach ($r in $rows) {
            $entry = [ShipyardMenu]::LogLine([Fleet]::ToHash($r))
            if ($entry.day -ne $lastDay) {
                $lastDay = $entry.day
                $lines += @{ text = " ── $lastDay ──"; color = 'DarkGray' }
            }
            $lines += $entry.line
        }
        return $lines
    }

    static [void] ShowBoatLog([int] $id) {
        [void][SailorScreen]::Choose([ShipyardMenu]::GetBoatLogJson($id))
    }

    # ----- cale d'un bateau (chargement en cours, lignes partagees avec le manifeste cargo) -----
    static [string] GetBoatHoldJson([int] $id) {
        $title = '~~ CALE ~~'
        $b = [Fleet]::GetInstance().GetBoat($id)
        if ($null -ne $b) { $title = "~~ CALE : $($b.name) ~~" }
        return [SailorScreen]::Json($title, 'Chargement en cours', 'Yellow', @([ShipyardMenu]::Back('Retour')), [ShipyardMenu]::HoldLines($id))
    }

    static [object[]] HoldLines([int] $id) {
        $fleet = [Fleet]::GetInstance()
        $b = $fleet.GetBoat($id)
        if ($null -eq $b) { return @() }
        $paths = @()
        if ($b.cargo_payload -is [string] -and $b.cargo_payload -ne '') {
            $paths = @(ConvertFrom-Json -InputObject $b.cargo_payload)
        }
        $site = $fleet.GetBoatSite($id)
        $parcels = [System.Collections.Generic.List[object]]::new()
        foreach ($p in $paths) {
            if ([string]::IsNullOrEmpty([string]$p)) { continue }
            try {
                $parcel = [Parcel]::new([string]$p)
                if ($null -ne $site -and -not [string]::IsNullOrEmpty([string]$b.site_target)) {
                    $parcel.route = [DockMap]::PathDistance([string]$site.path, [string]$b.site_target)
                }
                $parcels.Add($parcel)
            }
            catch { }
        }
        return [CargoMenu]::ManifestLines($parcels.ToArray(), $true, 'Cale vide')
    }

    static [void] ShowBoatHold([int] $id) {
        [void][SailorScreen]::Choose([ShipyardMenu]::GetBoatHoldJson($id))
    }

    # ----- evenements -----
    static [string] GetEventsJson() {
        return [SailorScreen]::Json('~~ ÉVÉNEMENTS ~~', 'Non lus d''abord (30 max)', 'Cyan', @([ShipyardMenu]::Back('Retour')), [ShipyardMenu]::EventsLines())
    }

    static [object[]] EventsLines() {
        $events = @([Fleet]::GetInstance().GetEvents(30))
        if ($events.Count -eq 0) { return @(@{ text = ' Aucun événement'; color = 'DarkGray' }) }
        $lines = @()
        foreach ($e in $events) {
            $color = 'DarkGray'
            if ([int]$e.read -eq 0) { $color = 'White' }
            if ([string]$e.level -eq 'error') { $color = 'Red' }
            elseif ([string]$e.level -eq 'warn') { $color = 'Yellow' }
            $mark = ' '
            if ([int]$e.read -eq 0) { $mark = '*' }
            $lines += @{ text = " $mark $($e.at) [$($e.level)] $($e.message)"; color = $color }
        }
        return $lines
    }

    static [void] ShowEvents() {
        $json = [ShipyardMenu]::GetEventsJson()
        [Fleet]::GetInstance().MarkEventsRead()
        [void][SailorScreen]::Choose($json)
    }

    # ----- boucles -----
    [void] Run() {
        while ($true) {
            $menu = [Menu]::New([ShipyardMenu]::GetMainJson())
            $choice = ([string]$menu.Show()).Trim().ToUpper()
            if ([SailorScreen]::BadNumber($menu, $choice)) { continue }
            if ($choice -notin @('P', 'F', 'E', 'C', 'T', 'S', '?') -and $choice -notmatch '^\d+$') { return }
            try {
                if ($choice -match '^\d+$') {
                    $sites = @([Fleet]::GetInstance().GetSites())
                    $idx = [int]$choice - 1
                    if ($idx -ge 0 -and $idx -lt $sites.Count) { [SiteMenu]::Show([int]$sites[$idx].id) }
                }
                elseif ($choice -eq 'P') { $this.PlaceSite() }
                elseif ($choice -eq 'F') { [FleetMenu]::Show() }
                elseif ($choice -eq 'E') { [ShipyardMenu]::ShowEvents() }
                elseif ($choice -eq 'C') {
                    $n = [Fleet]::GetInstance().CashInAll()
                    Write-Host "Encaissé : $([ShipyardMenu]::Money($n))" -ForegroundColor Green
                    [ShipyardMenu]::Pause()
                }
                elseif ($choice -eq 'T') { $this.Advance() }
                elseif ($choice -eq 'S') { $this.AutoStatus() }
                elseif ($choice -eq '?') { [ShipyardMenu]::ShowHelp() }
            }
            catch {
                [ShipyardMenu]::Err($_.Exception.Message)
                [ShipyardMenu]::Pause()
            }
        }
    }

    static [object[]] HelpLines() {
        return @(
            @{ text = ' Principe : un chantier est un dossier A (et ses options). On lui affecte des bateaux libres ; ils avancent a chaque tick'; color = 'White' }
            ' et travaillent tant que le chantier n''est pas termine par vous.'
            ' Chantier mixte : fisher recycle les fichiers de A puis rentre au port ; cargo transporte de A vers SON dossier B, puis revient sur A.'
            ' Un dossier = un chantier. Un bateau est sur un seul chantier a la fois.'
            ' Attente : quand A est vide, les bateaux rentrent au port en restant affectes ; si du travail reapparait dans A, ils repartent seuls.'
            ' Homonymes : au dechargement, un fichier deja present dans B est renomme "nom (2).ext", "nom (3).ext"...'
            ' Sous-dossiers : option du chantier, pour tous ses bateaux ; racine d''abord, puis profondeur croissante.'
            '   Ignores : ports, liens, depots git, dossiers d''un autre chantier, fichiers caches.'
            ' Recifs : option proposee si un cargo a le Briseroc (marchand du bateau) ; seuls les cargos equipes et affectes brisent les'
            '   dossiers vides (Corbeille) contre une prime en cale.'
            ''
            @{ text = ' Ecran Chantiers :'; color = 'Cyan' }
            '   <numero> Menu du chantier   P Poser un chantier   F Flotte   C Tout encaisser   E Evenements'
            '   T Avancer d''une etape (tick manuel)   S Automatisation (tache planifiee)   Q / Echap : quitter'
            ''
            @{ text = ' Menu d''un chantier :'; color = 'Cyan' }
            '   E Encaisser le solde   A Affecter un bateau libre (cargo : dossier B)   R Retirer un bateau   U Suspendre / Reprendre'
            '   X Terminer (les bateaux rentrent au port)   J Journal du chantier   Q / Echap : retour'
            ' Suspendre : les bateaux rentrent au port et restent affectes ; Reprendre : ils repartent s''il y a du travail.'
            ''
            @{ text = ' Flotte :'; color = 'Cyan' }
            '   <numero> Detail d''un bateau   A Acheter un bateau   C Tout encaisser'
            @{ text = ' Detail d''un bateau :'; color = 'Cyan' }
            '   R Retirer du chantier / Rappeler   L Relancer (si erreur)   J Journal'
            '   M Marchand (items du bateau)   N Renommer   V Vendre (bateau libre)'
        )
    }

    static [void] ShowHelp() {
        [void][SailorScreen]::Choose([SailorScreen]::Json('~~ AIDE CHANTIERS ~~', 'Aide', 'Cyan', @([ShipyardMenu]::Back('Retour')), [ShipyardMenu]::HelpLines()))
    }

    [void] Show() { $this.Run() }

    [void] ShowBoat([int] $id) {
        $fleet = [Fleet]::GetInstance()
        while ($true) {
            if ($null -eq $fleet.GetBoat($id)) { return }
            $menu = [Menu]::New([ShipyardMenu]::GetBoatJson($id))
            $choice = ([string]$menu.Show()).Trim().ToUpper()
            if ([SailorScreen]::BadNumber($menu, $choice)) { continue }
            if ($choice -notin @('R', 'L', 'C', 'J', 'M', 'N', 'V')) { return }
            try {
                switch ($choice) {
                    'C' { [ShipyardMenu]::ShowBoatHold($id) }
                    'J' { [ShipyardMenu]::ShowBoatLog($id) }
                    'R' { $fleet.Recall($id); Write-Host 'Bateau rappelé' -ForegroundColor Green; [ShipyardMenu]::Pause() }
                    'L' { $fleet.Restart($id); Write-Host 'Bateau relancé' -ForegroundColor Green; [ShipyardMenu]::Pause() }
                    'M' { [BoatShopMenu]::Show($id) }
                    'N' {
                        $name = Read-Host 'Nouveau nom'
                        $fleet.Rename($id, $name)
                        Write-Host 'Renommé' -ForegroundColor Green
                        [ShipyardMenu]::Pause()
                    }
                    'V' {
                        $b = $fleet.GetBoat($id)
                        $amount = $fleet.SellPrice($id)
                        $ok = Read-Host "Vendre $($b.name) pour $([ShipyardMenu]::Money($amount)) ? (o/N)"
                        if ($ok -match '^[oOyY]') {
                            $got = $fleet.Sell($id)
                            Write-Host "Vendu : $([ShipyardMenu]::Money($got))" -ForegroundColor Green
                            [ShipyardMenu]::Pause()
                            return
                        }
                    }
                }
            }
            catch {
                [ShipyardMenu]::Err($_.Exception.Message)
                [ShipyardMenu]::Pause()
            }
        }
    }

    # ----- menus de choix -----
    static [string] TypeMenu() {
        $items = @(@{ label = 'fisher'; color = 'Cyan' }, @{ label = 'cargo'; color = 'DarkYellow' })
        return [SailorScreen]::PickJson('~~ ACHAT : TYPE ~~', 'Choisir le type de bateau', $items)
    }

    static [string] PortMenu([object[]] $docks) {
        $items = @(foreach ($dock in $docks) { @{ label = [string]$dock; color = 'Green' } })
        return [SailorScreen]::PickJson('~~ ACHAT : PORT ~~', 'Choisir le port d''attache', $items)
    }

    # ----- actions -----
    [void] Buy() {
        $fleet = [Fleet]::GetInstance()
        if ($null -eq [DockMap]::dockLocations) { [DockMap]::init() }
        $docks = @([DockMap]::dockLocations)
        if ($docks.Count -eq 0) { [ShipyardMenu]::Err('Définissez d''abord un port (setDock)'); [ShipyardMenu]::Pause(); return }
        $typeIndex = [SailorScreen]::Pick([ShipyardMenu]::TypeMenu())
        if ($typeIndex -lt 0) { return }
        $type = @('fisher', 'cargo')[$typeIndex]
        $name = Read-Host 'Nom du bateau'
        if ([string]::IsNullOrWhiteSpace($name)) { [ShipyardMenu]::Err('Le nom ne peut pas être vide'); [ShipyardMenu]::Pause(); return }
        $portIndex = [SailorScreen]::Pick([ShipyardMenu]::PortMenu($docks))
        if ($portIndex -lt 0) { return }
        $port = [string]$docks[$portIndex]
        $price = $fleet.GetPrice()
        $w = [Wallet]::GetInstance()
        Write-Host "Prix : $([ShipyardMenu]::Money($price)) — solde : $([ShipyardMenu]::Money($w.valeur))"
        $ok = Read-Host 'Confirmer l''achat ? (o/N)'
        if ($ok -notmatch '^[oOyY]') { return }
        $b = $fleet.Buy($type, $name, $port)
        Write-Host "Bateau acheté : $($b.name)" -ForegroundColor Green
        [ShipyardMenu]::Pause()
    }

    [void] PlaceSite() {
        $fleet = [Fleet]::GetInstance()
        $cur = (Get-Location).Path
        $a = Read-Host "Dossier A [$cur]"
        if ([string]::IsNullOrWhiteSpace($a)) { $a = $cur }
        $a = [DockMap]::normalize($a)
        $rec = [ShipyardMenu]::Yes([string](Read-Host 'Inclure les sous-dossiers ? (o/N)'))

        $canBreak = $false
        foreach ($bt in @($fleet.GetBoats())) {
            if ([bool]$bt.can_break_reefs) { $canBreak = $true; break }
        }
        $brk = $false
        if ($canBreak) { $brk = [ShipyardMenu]::Yes([string](Read-Host 'Casser les récifs ? (o/N)')) }

        $msg = [FleetGuard]::CheckSite(@{ path = $a })
        if ($msg -ne '') { [ShipyardMenu]::Err($msg); [ShipyardMenu]::Pause(); return }

        $sim = [ShipyardHelper]::Simulate($a, $rec, $brk)
        Write-Host ("Simulation : {0} fichier(s), {1}, {2} récif(s)" -f $sim.Files, [ShipyardMenu]::Size([long]$sim.Bytes), $sim.Reefs) -ForegroundColor Cyan
        if (-not [ShipyardMenu]::Yes([string](Read-Host 'Poser le chantier ? (o/N)'))) { return }
        $id = $fleet.CreateSite($a, $rec, $brk)
        Write-Host 'Chantier posé' -ForegroundColor Green
        [SiteMenu]::Show($id)
    }

    [void] Advance() {
        $fleet = [Fleet]::GetInstance()
        $job = $fleet.GetJob()
        if ($null -ne $job) { Invoke-SchedulerJob -Id $job.id | Out-Null }
        else { $fleet.Tick() }
        Write-Host 'Étape effectuée' -ForegroundColor Green
        [ShipyardMenu]::Pause()
    }

    [void] AutoStatus() {
        $blocked = ''
        if ([Fleet]::IsRetired()) { $blocked = 'sailor désactivée : redémarrez le terminal' }
        elseif (-not [Fleet]::HasScheduler()) { $blocked = "core scheduler non chargé : $([Fleet]::SchedulerHint())" }
        if ($blocked) {
            Write-Host "Automatisation indisponible ($blocked)" -ForegroundColor Yellow
            [ShipyardMenu]::Pause()
            return
        }
        $st = Get-SchedulerStatus
        Write-Host "Tâche Windows : $($st.TaskName) — actif : $($st.Active) — état : $($st.State)"
        Write-Host "Dernier tick : $($st.LastTick) — prochain : $($st.NextTick)"
        $job = [Fleet]::GetInstance().GetJob()
        if ($null -eq $job) {
            [Fleet]::EnsureJob()
            $job = [Fleet]::GetInstance().GetJob()
            if ($null -eq $job) { Write-Host 'Job sailor-fleet : absent' -ForegroundColor Yellow }
            else { Write-Host 'Job sailor-fleet : créé' -ForegroundColor Green }
        }
        if ($null -ne $job) {
            $en = 'non'
            if ([int]$job.enabled -eq 1) { $en = 'oui' }
            Write-Host "Job sailor-fleet : activé $en — dernier passage : $($job.last_run) — prochain : $($job.next_run)"
        }
        if (-not $st.Active) {
            $ok = Read-Host 'La tâche Windows est inactive. L''activer ? (o/N)'
            if ($ok -match '^[oOyY]') {
                try { Enable-Scheduler | Out-Null; Write-Host 'Tâche activée' -ForegroundColor Green }
                catch { Write-Host $_.Exception.Message -ForegroundColor Red }
            }
        }
        [ShipyardMenu]::Pause()
    }
}

# Menu d'un chantier : affectation des bateaux, suspension, fin, journal.
class SiteMenu {

    static [string] GetJson([int] $siteId) {
        $fleet = [Fleet]::GetInstance()
        $site = $fleet.GetSite($siteId)
        $opts = [System.Collections.Generic.List[hashtable]]::new()
        $title = '~~ CHANTIER ~~'
        if ($null -ne $site) {
            $title = "~~ CHANTIER : $(Split-Path -Leaf ([string]$site.path)) ~~"
            $opts.Add([ShipyardMenu]::Opt('E', 'Encaisser le solde', 'Yellow'))
            $opts.Add([ShipyardMenu]::Opt('A', 'Affecter un bateau', 'Green'))
            if (@($fleet.GetSiteBoats($siteId)).Count -gt 0) { $opts.Add([ShipyardMenu]::Opt('R', 'Retirer un bateau', 'White')) }
            if ([string]$site.status -eq 'active') { $opts.Add([ShipyardMenu]::Opt('U', 'Suspendre', 'Yellow')) }
            else { $opts.Add([ShipyardMenu]::Opt('U', 'Reprendre', 'Yellow')) }
            $opts.Add([ShipyardMenu]::Opt('X', 'Terminer le chantier', 'Red'))
            $opts.Add([ShipyardMenu]::Opt('J', 'Journal du chantier', 'Cyan'))
        }
        $opts.Add([ShipyardMenu]::Back('Retour'))
        return [SailorScreen]::Json($title, 'Menu du chantier', 'Cyan', $opts.ToArray(), [SiteMenu]::SiteLines($siteId))
    }

    static [hashtable] Totals([int] $siteId) {
        $row = @([SailorDb]::GetInstance().Query("SELECT COALESCE(SUM(CASE WHEN action IN ('recycled','moved') THEN 1 ELSE 0 END), 0) AS n, COALESCE(SUM(CASE WHEN action = 'reef' THEN 1 ELSE 0 END), 0) AS r, COALESCE(SUM(CASE WHEN action IN ('recycled','moved','reef') THEN value ELSE 0 END), 0) AS v FROM fleet_log WHERE site_id = @s", @{ s = $siteId }))
        if ($row.Count -eq 0) { return @{ n = 0; r = 0; v = 0 } }
        return @{ n = [long]$row[0].n; r = [long]$row[0].r; v = [long]$row[0].v }
    }

    static [object[]] SiteLines([int] $siteId) {
        $fleet = [Fleet]::GetInstance()
        $s = $fleet.GetSite($siteId)
        if ($null -eq $s) { return @(@{ text = ' Chantier introuvable'; color = 'Red' }) }
        $stLabel = 'actif'
        $stColor = 'Green'
        if ([string]$s.status -eq 'suspended') { $stLabel = 'suspendu'; $stColor = 'Yellow' }
        $t = [SiteMenu]::Totals($siteId)
        $lines = @(
            [ShipyardMenu]::FieldLine('Dossier A', [string]$s.path, 'White')
            [ShipyardMenu]::FieldLine('Options', [ShipyardMenu]::SiteOptions($s), 'White')
            [ShipyardMenu]::FieldLine('Statut', $stLabel, $stColor)
            [ShipyardMenu]::FieldLine('Solde', [ShipyardMenu]::Money($s.balance), 'Yellow')
            [ShipyardMenu]::FieldLine('Voyages', [string]$s.trips_done, 'White')
            [ShipyardMenu]::FieldLine('Déchargé', ("{0} fichier(s), {1}" -f [long]$s.files_total, [ShipyardMenu]::Money([long]$s.value_total)), 'Yellow')
            [ShipyardMenu]::FieldLine('Travail', ("{0} fichier(s), {1} récif(s), {2}" -f $t.n, $t.r, [ShipyardMenu]::Money($t.v)), 'Yellow')
            ''
        )
        $boats = @($fleet.GetSiteBoats($siteId))
        if ($boats.Count -eq 0) { $lines += @{ text = ' aucun bateau'; color = 'DarkGray' } }
        foreach ($b in $boats) {
            $dest = ''
            if ([string]$b.type -eq 'cargo') { $dest = " → $($b.site_target)" }
            $state = [string][Fleet]::StateLabels[[string]$b.state]
            $lines += @{ text = (" {0} ({1}){2} · {3} · cale {4}" -f $b.name, $b.type, $dest, $state, [ShipyardMenu]::Money($b.trip_value)); color = 'White' }
        }
        return $lines
    }

    # menus de choix
    static [string] FreeBoatsMenu([object[]] $boats) {
        $items = @(foreach ($b in $boats) {
                $color = 'White'
                $note = ''
                if ([string]$b.state -eq 'error') { $color = 'DarkGray'; $note = ' (en erreur)' }
                @{ label = "$($b.name) ($($b.type))$note"; color = $color }
            })
        return [SailorScreen]::PickJson('~~ AFFECTER ~~', 'Choisir le bateau à affecter', $items)
    }

    static [string] SiteBoatsMenu([object[]] $boats) {
        $items = @(foreach ($b in $boats) { @{ label = "$($b.name) ($($b.type))"; color = 'White' } })
        return [SailorScreen]::PickJson('~~ RETIRER ~~', 'Choisir le bateau à retirer', $items)
    }

    static [void] AssignFlow([int] $siteId) {
        $fleet = [Fleet]::GetInstance()
        $free = @($fleet.GetFreeBoats())
        if ($free.Count -eq 0) {
            Write-Host ' Aucun bateau libre (Flotte → Acheter)' -ForegroundColor DarkGray
            [ShipyardMenu]::Pause()
            return
        }
        $index = [SailorScreen]::Pick([SiteMenu]::FreeBoatsMenu($free))
        if ($index -lt 0) { return }
        $boat = $free[$index]
        $target = ''
        if ([string]$boat.type -eq 'cargo') { $target = Read-Host 'Dossier B (destination)' }
        $fleet.AssignBoat($siteId, [int]$boat.id, $target)
        Write-Host "$($boat.name) affecté au chantier" -ForegroundColor Green
        [ShipyardMenu]::Pause()
    }

    static [void] RemoveFlow([int] $siteId) {
        $fleet = [Fleet]::GetInstance()
        $boats = @($fleet.GetSiteBoats($siteId))
        if ($boats.Count -eq 0) { return }
        $index = [SailorScreen]::Pick([SiteMenu]::SiteBoatsMenu($boats))
        if ($index -lt 0) { return }
        $fleet.Recall([int]$boats[$index].id)
        Write-Host "$($boats[$index].name) retiré, retour au port" -ForegroundColor Green
        [ShipyardMenu]::Pause()
    }

    static [void] ShowLog([int] $siteId) {
        $rows = @([SailorDb]::GetInstance().Query('SELECT * FROM fleet_log WHERE site_id = @s ORDER BY id DESC LIMIT 20', @{ s = $siteId }))
        $json = [SailorScreen]::Json('~~ JOURNAL DU CHANTIER ~~', '20 dernières entrées', 'Cyan', @([ShipyardMenu]::Back('Retour')), [ShipyardMenu]::LogLines($rows))
        [void][SailorScreen]::Choose($json)
    }

    static [void] Show([int] $siteId) {
        $fleet = [Fleet]::GetInstance()
        while ($true) {
            $site = $fleet.GetSite($siteId)
            if ($null -eq $site -or [string]$site.status -eq 'done') { return }
            $menu = [Menu]::New([SiteMenu]::GetJson($siteId))
            $choice = ([string]$menu.Show()).Trim().ToUpper()
            if ([SailorScreen]::BadNumber($menu, $choice)) { continue }
            if ($choice -notin @('A', 'R', 'U', 'X', 'J', 'E')) { return }
            try {
                switch ($choice) {
                    'E' {
                        $n = $fleet.CashIn($siteId)
                        Write-Host "Encaissé : $([ShipyardMenu]::Money($n))" -ForegroundColor Green
                        [ShipyardMenu]::Pause()
                    }
                    'A' { [SiteMenu]::AssignFlow($siteId) }
                    'R' { [SiteMenu]::RemoveFlow($siteId) }
                    'U' {
                        if ([string]$site.status -eq 'active') { $fleet.SuspendSite($siteId); Write-Host 'Chantier suspendu' -ForegroundColor Green }
                        else { $fleet.ResumeSite($siteId); Write-Host 'Chantier repris' -ForegroundColor Green }
                        [ShipyardMenu]::Pause()
                    }
                    'X' {
                        $leaf = Split-Path -Leaf ([string]$site.path)
                        if ([ShipyardMenu]::Yes([string](Read-Host "Terminer le chantier $leaf ? Les bateaux rentrent au port. (o/N)"))) {
                            $fleet.EndSite($siteId)
                            Write-Host 'Chantier terminé' -ForegroundColor Green
                            [ShipyardMenu]::Pause()
                            return
                        }
                    }
                    'J' { [SiteMenu]::ShowLog($siteId) }
                }
            }
            catch {
                [ShipyardMenu]::Err($_.Exception.Message)
                [ShipyardMenu]::Pause()
            }
        }
    }
}

# Ecran Flotte : tous les bateaux, achat, encaissement.
class FleetMenu {

    static [string] GetJson() {
        $opts = [System.Collections.Generic.List[hashtable]]::new()
        $i = 0
        foreach ($b in @([Fleet]::GetInstance().GetBoats())) {
            $i++
            $opts.Add([ShipyardMenu]::Opt([string]$i, "Détail : $($b.name)", 'White'))
        }
        $opts.Add([ShipyardMenu]::Opt('A', 'Acheter un bateau', 'Green'))
        $opts.Add([ShipyardMenu]::Opt('C', 'Tout encaisser', 'Yellow'))
        $opts.Add([ShipyardMenu]::Back('Retour'))
        return [SailorScreen]::Json('~~ FLOTTE ~~', 'Bateaux', 'Cyan', $opts.ToArray(), [FleetMenu]::FleetLines())
    }

    static [object[]] FleetLines() {
        $fleet = [Fleet]::GetInstance()
        $boats = @($fleet.GetBoats())
        $hold = [long]0
        foreach ($b in $boats) { $hold += [long]$b.trip_value }
        $lines = @(
            @{ text = (" FLOTTE  ({0} bateau(x) · en cale {1} · soldes des chantiers {2})" -f $boats.Count, [ShipyardMenu]::Money($hold), [ShipyardMenu]::Money($fleet.TotalBalance())); color = 'Cyan' }
            @{ text = (" {0,-3}{1,-14}{2,-8}{3,-14}{4,-24}{5}" -f '#', 'Nom', 'Type', 'État', 'Chantier', 'Cale'); color = 'DarkGray' }
        )
        $i = 0
        foreach ($b in $boats) {
            $i++
            $chantier = '—'
            if ($null -ne $b.site_id) {
                $s = $fleet.GetSite([int]$b.site_id)
                if ($null -ne $s) { $chantier = [ShipyardMenu]::Short((Split-Path -Leaf ([string]$s.path)), 23) }
            }
            $state = [string][Fleet]::StateLabels[[string]$b.state]
            $lines += (" {0,-3}{1,-14}{2,-8}{3,-14}{4,-24}{5}" -f $i, $b.name, $b.type, $state, $chantier, [ShipyardMenu]::Money($b.trip_value))
        }
        if ($boats.Count -eq 0) { $lines += @{ text = ' (aucun bateau — A pour en acheter un)'; color = 'DarkGray' } }
        return $lines
    }

    static [void] Show() {
        while ($true) {
            $menu = [Menu]::New([FleetMenu]::GetJson())
            $choice = ([string]$menu.Show()).Trim().ToUpper()
            if ([SailorScreen]::BadNumber($menu, $choice)) { continue }
            if ($choice -notin @('A', 'C') -and $choice -notmatch '^\d+$') { return }
            try {
                if ($choice -match '^\d+$') {
                    $boats = @([Fleet]::GetInstance().GetBoats())
                    $idx = [int]$choice - 1
                    if ($idx -ge 0 -and $idx -lt $boats.Count) { [ShipyardMenu]::new().ShowBoat([int]$boats[$idx].id) }
                }
                elseif ($choice -eq 'A') { [ShipyardMenu]::new().Buy() }
                elseif ($choice -eq 'C') {
                    $n = [Fleet]::GetInstance().CashInAll()
                    Write-Host "Encaissé : $([ShipyardMenu]::Money($n))" -ForegroundColor Green
                    [ShipyardMenu]::Pause()
                }
            }
            catch {
                [ShipyardMenu]::Err($_.Exception.Message)
                [ShipyardMenu]::Pause()
            }
        }
    }
}

# Marchand propre a un bateau : items de flotte (stock par bateau), solde global.
class BoatShopMenu {

    static [hashtable[]] Available([int] $boatId) {
        return @([FleetItems]::GetStock($boatId) | Where-Object { [long]$_.qty_available -gt 0 })
    }

    static [string] GetJson([int] $boatId) {
        $fleet = [Fleet]::GetInstance()
        $boat = $fleet.GetBoat($boatId)
        $name = ''
        if ($null -ne $boat) { $name = [string]$boat.name }
        $w = [Wallet]::GetInstance()
        $opts = [System.Collections.Generic.List[hashtable]]::new()
        $i = 0
        foreach ($row in @([FleetItems]::GetStock($boatId))) {
            if ([long]$row.qty_available -gt 0) {
                $i++
                $color = 'White'
                if ([long]$w.valeur -lt [long]$row.price) { $color = 'DarkGray' }
                $short = [ItemEffects]::Short([BoatShopMenu]::ToItem($row))
                $label = "$($row.name) - $([ShipyardMenu]::Money($row.price)) (x$($row.qty_available)) · $short"
                $opts.Add([ShipyardMenu]::Opt([string]$i, $label, $color))
            }
            else {
                $opts.Add(@{ key = ''; label = "$($row.name) - épuisé"; command = 'exit'; color = 'DarkGray' })
            }
        }
        $opts.Add([ShipyardMenu]::Back('Retour'))
        return [SailorScreen]::Json("~~ MARCHAND : $name ~~", "solde : $([ShipyardMenu]::Money($w.valeur))", 'DarkYellow', $opts.ToArray(), [BoatShopMenu]::ShopLines($boatId))
    }

    static [object[]] ShopLines([int] $boatId) {
        $b = [Fleet]::GetInstance().GetBoat($boatId)
        if ($null -eq $b) { return @() }
        $lines = @(
            [ShipyardMenu]::FieldLine('Capacité', ("{0} (base {1} +{2})" -f $b.capacity, $b.base_capacity, ([int]$b.capacity - [int]$b.base_capacity)), 'White')
            [ShipyardMenu]::FieldLine('Vitesse', ("{0} (base {1} +{2})" -f $b.speed, $b.base_speed, ([int]$b.speed - [int]$b.base_speed)), 'White')
            [ShipyardMenu]::FieldLine('Bonus valeur', "+$($b.value_bonus) %", 'White')
        )
        $owned = @([FleetItems]::GetStock($boatId) | Where-Object { [long]$_.qty_owned -gt 0 })
        if ($owned.Count -eq 0) { $lines += [ShipyardMenu]::FieldLine('Items', 'aucun', 'DarkGray') }
        else { $lines += [ShipyardMenu]::FieldLine('Items', (($owned | ForEach-Object { "$($_.name) x$($_.qty_owned)" }) -join ', '), 'Cyan') }
        return $lines
    }

    static [object] ToItem([hashtable] $row) {
        return [Item]::new([string]$row.name, [string]$row.description, 'fleet', [int]$row.price, [int]$row.qty_available, [hashtable]$row.Metadata)
    }

    static [void] Inspect([int] $boatId, [hashtable] $row) {
        Write-Host ''
        Write-Host " $($row.name)" -ForegroundColor Yellow
        Write-Host " Prix : $([ShipyardMenu]::Money($row.price))   Stock : $($row.qty_available)"
        Write-Host " $($row.description)" -ForegroundColor Gray
        $owned = [long]$row.qty_owned
        foreach ($k in $row.Metadata.Keys) {
            Write-Host " $([ItemEffects]::Describe([string]$k, $row.Metadata[$k], 1))" -ForegroundColor White
            $v = [long]$row.Metadata[$k]
            Write-Host (" Possédé x{0} — effet actuel {1} → après achat {2}" -f $owned, ($owned * $v), (($owned + 1) * $v)) -ForegroundColor Cyan
        }
        $ok = Read-Host "Acheter '$($row.name)' pour $([ShipyardMenu]::Money($row.price)) ? (o/N)"
        if ($ok -match '^[oOyY]') {
            $r = [FleetItems]::Buy($boatId, [string]$row.code)
            Write-Host "Acheté : $($r.name)" -ForegroundColor Green
        }
        else {
            Write-Host 'Achat annulé.' -ForegroundColor DarkGray
        }
        [ShipyardMenu]::Pause()
    }

    static [void] Show([int] $boatId) {
        $fleet = [Fleet]::GetInstance()
        $boat = $fleet.GetBoat($boatId)
        if ($null -eq $boat) { throw "Bateau introuvable : $boatId" }
        [FleetItems]::EnsureStock($boatId, [string]$boat.type)
        while ($true) {
            $menu = [Menu]::New([BoatShopMenu]::GetJson($boatId))
            $choice = ([string]$menu.Show()).Trim()
            if ([SailorScreen]::BadNumber($menu, $choice)) { continue }
            if ($choice -notmatch '^\d+$') { return }
            try {
                $avail = @([BoatShopMenu]::Available($boatId))
                $idx = [int]$choice - 1
                if ($idx -lt 0 -or $idx -ge $avail.Count) { continue }
                [BoatShopMenu]::Inspect($boatId, $avail[$idx])
            }
            catch {
                [ShipyardMenu]::Err($_.Exception.Message)
                [ShipyardMenu]::Pause()
            }
        }
    }
}

class SettingsMenu {

    static [string] GetJson() {
        $opts = [System.Collections.Generic.List[hashtable]]::new()
        $i = 0
        foreach ($d in @([SailorSettings]::Definitions())) {
            $i++
            $opts.Add([ShipyardMenu]::Opt([string]$i, "$($d.Label) : $([SailorSettings]::Get($d.Name))", 'White'))
        }
        $opts.Add([ShipyardMenu]::Opt('?', 'Aide', 'Cyan'))
        $opts.Add([ShipyardMenu]::Back('Retour'))
        return [SailorScreen]::Json('~~ PARAMÈTRES ~~', 'Choisir un paramètre à modifier', 'Cyan', $opts.ToArray(), @())
    }

    static [void] Show() {
        while ($true) {
            $menu = [Menu]::New([SettingsMenu]::GetJson())
            $choice = ([string]$menu.Show()).Trim().ToUpper()
            if ([SailorScreen]::BadNumber($menu, $choice)) { continue }
            if ($choice -ne '?' -and $choice -notmatch '^\d+$') { return }
            if ($choice -match '^\d+$') {
                $defs = @([SailorSettings]::Definitions())
                $idx = [int]$choice - 1
                if ($idx -ge 0 -and $idx -lt $defs.Count) {
                    $d = $defs[$idx]
                    try {
                        $v = Read-Host "$($d.Label) [$($d.Min)-$($d.Max)]"
                        [SailorSettings]::Set($d.Name, $v)
                        if ($d.Name -eq 'fleet.tick_minutes') { [Fleet]::GetInstance().SyncJobInterval() }
                    }
                    catch {
                        [ShipyardMenu]::Err($_.Exception.Message)
                        [ShipyardMenu]::Pause()
                    }
                }
            }
            elseif ($choice -eq '?') { [SettingsMenu]::ShowHelp() }
        }
    }

    static [object[]] HelpLines() {
        return @(
            ' Intervalle de tick : 1 a 1440 minutes (defaut 5), repercute sur la tache planifiee.'
            ' Go max par voyage  : 1 a 100 (defaut 5) ; le premier fichier est toujours pris.'
            ' Choisir un parametre pour le modifier. Q ou Echap pour revenir.'
        )
    }

    static [void] ShowHelp() {
        [void][SailorScreen]::Choose([SailorScreen]::Json('~~ AIDE PARAMÈTRES ~~', 'Aide', 'Cyan', @([ShipyardMenu]::Back('Retour')), [SettingsMenu]::HelpLines()))
    }
}

class SailorMenu {

    static [string] GetJson() {
        $opts = @(
            [ShipyardMenu]::Opt('1', 'Bigfish', 'Cyan'),
            [ShipyardMenu]::Opt('2', 'Cargo', 'Gray'),
            [ShipyardMenu]::Opt('3', 'Raccourcis', 'Blue'),
            [ShipyardMenu]::Opt('4', 'Chantiers', 'DarkYellow'),
            [ShipyardMenu]::Opt('5', 'Marchand', 'Yellow'),
            [ShipyardMenu]::Opt('6', 'Paramètres', 'Gray'),
            [ShipyardMenu]::Opt('?', 'Aide', 'Cyan'),
            @{ key = 'Q'; label = 'Quitter'; command = 'exit'; color = 'Red'; catchAll = $true }
        )
        return [SailorScreen]::Json('~~ SAILOR ~~', 'Menu principal', 'Cyan', $opts, [SailorMenu]::HeaderLines())
    }

    static [object[]] HeaderLines() {
        $w = [Wallet]::GetInstance()
        $lines = @(@{ text = " Solde : $([ShipyardMenu]::Money($w.valeur))"; color = 'Yellow' })
        $n = [Fleet]::GetInstance().UnreadCount()
        if ($n -gt 0) { $lines += @{ text = " ⚓ $n événement(s) de la flotte (chantier → E)"; color = 'Cyan' } }
        return $lines
    }

    static [void] Run() {
        while ($true) {
            $menu = [Menu]::New([SailorMenu]::GetJson())
            $choice = ([string]$menu.Show()).Trim().ToUpper()
            if ([SailorScreen]::BadNumber($menu, $choice)) { continue }
            if ($choice -notin @('1', '2', '3', '4', '5', '6', '?')) { return }
            try {
                switch ($choice) {
                    '1' { bigfish }
                    '2' { cargo }
                    '3' { shortcut }
                    '4' { [ShipyardMenu]::new().Run() }
                    '5' { Merchant }
                    '6' { [SettingsMenu]::Show() }
                    '?' { [SailorMenu]::ShowHelp() }
                }
            }
            catch {
                [ShipyardMenu]::Err($_.Exception.Message)
                [ShipyardMenu]::Pause()
            }
        }
    }

    static [object[]] HelpLines() {
        return @(
            ' 1 Bigfish    : pecher les fichiers du dossier courant dans le filet, puis les vendre au port.'
            ' 2 Cargo      : charger des colis, naviguer vers un autre dossier, decharger pour etre paye selon la distance.'
            ' 3 Raccourcis : dossiers favoris, ouverture par numero, gain plafonne par jour.'
            ' 4 Chantiers  : dossiers en chantier, bateaux fisher et cargo affectes, avancent a chaque tick.'
            ' 5 Marchand   : equipements et ameliorations, equipables via le marchand du bateau.'
            ' 6 Parametres : tick et Go max par voyage.'
            ''
            @{ text = ' Commandes : sailor, bigfish (bf), cargo, shortcut (scut), chantier (chan), Merchant, Wallet, Bag, Dock, setDock'; color = 'DarkGray' }
        )
    }

    static [void] ShowHelp() {
        [void][SailorScreen]::Choose([SailorScreen]::Json('~~ AIDE SAILOR ~~', 'Aide', 'Cyan', @([ShipyardMenu]::Back('Retour')), [SailorMenu]::HelpLines()))
    }

    static [void] Show() { [SailorMenu]::Run() }
}