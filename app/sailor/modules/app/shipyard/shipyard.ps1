# shipyard : workers de la flotte (fisher, cargo)
# Contrat : Validate($site), DryRun($site,$boat), Work($boat,$site), Unload($boat,$site) (cargo)
# Valeurs de vente : sans Bag/Wallet (pas de bonus), sans Get-Location.

class ShipyardHelper {

    # fichiers de A (non recursif), plus gros d'abord, limites capacity et Go cumules par voyage
    # $siteId > 0 : exclut les fichiers deja 'skipped'/'failed' sur ce chantier (collision, verrou),
    # sinon ils seraient re-selectionnes a chaque voyage et bloqueraient la capacite.
    static [object[]] SelectFiles([string] $path, [int] $capacity, [int] $maxFiles, [int] $siteId) {
        if (-not (Test-Path -LiteralPath $path -PathType Container)) { return @() }
        $excluded = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if ($siteId -gt 0) {
            foreach ($r in @([SailorDb]::GetInstance().Query("SELECT DISTINCT source FROM fleet_log WHERE site_id = @s AND action IN ('skipped','failed')", @{ s = $siteId }))) {
                [void]$excluded.Add([string]$r.source)
            }
        }
        $files = @(Get-ChildItem -LiteralPath $path -File -ErrorAction SilentlyContinue | Where-Object { -not $excluded.Contains($_.FullName) } | Sort-Object Length -Descending)
        $limit = $capacity
        if ($maxFiles -gt 0 -and $maxFiles -lt $limit) { $limit = $maxFiles }
        $maxBytes = [double][SailorSettings]::Get('fleet.max_gb_per_trip') * 1GB
        $sel = [System.Collections.Generic.List[object]]::new()
        $total = [double]0
        foreach ($f in $files) {
            if ($sel.Count -ge $limit) { break }
            if ($sel.Count -gt 0 -and ($total + $f.Length) -gt $maxBytes) { continue }
            $sel.Add($f)
            $total += $f.Length
        }
        return $sel.ToArray()
    }

    # validation commune du mode d'arret
    static [string] ValidateMode($site) {
        $mode = [string]$site.stop_mode
        if ($mode -eq 'empty') { return '' }
        if ($mode -eq 'trips') {
            $n = 0
            if ([int]::TryParse([string]$site.trips_planned, [ref]$n) -and $n -ge 1) { return '' }
            return 'trips_planned doit etre un entier >= 1'
        }
        return "stop_mode invalide : $mode"
    }

    # fichiers pris en compte par un DryRun (mode trips : limites aux plus gros)
    static [object[]] DryRunFiles($site, $boat) {
        $cap = [int]$boat.capacity
        $all = @(Get-ChildItem -LiteralPath $site.path -File -ErrorAction SilentlyContinue | Sort-Object Length -Descending)
        if ([string]$site.stop_mode -eq 'trips') {
            $n = [int]$site.trips_planned * $cap
            return @($all | Select-Object -First $n)
        }
        return $all
    }

    static [int] DryRunTrips($site, [int] $files, [int] $cap) {
        if ([string]$site.stop_mode -eq 'trips') { return [int]$site.trips_planned }
        if ($cap -lt 1) { return 0 }
        return [int][Math]::Ceiling($files / $cap)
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

    # retourne '' si OK, sinon le message d'erreur
    [string] Validate($site) {
        if (-not [string]::IsNullOrWhiteSpace([string]$site.target_path)) { return 'un pecheur n a pas de destination (target_path doit etre vide)' }
        return [ShipyardHelper]::ValidateMode($site)
    }

    [hashtable] DryRun($site, $boat) {
        $files = [ShipyardHelper]::DryRunFiles($site, $boat)
        $bytes = [long]0
        $value = 0
        foreach ($f in $files) {
            $bytes += $f.Length
            $value += [FishFile]::new($f).GetBaseSaleValue()
        }
        return @{
            Files = $files.Count
            Bytes = $bytes
            Value = $value
            Trips = [ShipyardHelper]::DryRunTrips($site, $files.Count, [int]$boat.capacity)
        }
    }

    [hashtable] Work($boat, $site) {
        $sel = [ShipyardHelper]::SelectFiles([string]$site.path, [int]$boat.capacity, 0, [int]$site.id)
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

    [string] Validate($site) {
        if ([string]::IsNullOrWhiteSpace([string]$site.target_path)) { return 'target_path requis pour un cargo' }
        return [ShipyardHelper]::ValidateMode($site)
    }

    [hashtable] DryRun($site, $boat) {
        $files = [ShipyardHelper]::DryRunFiles($site, $boat)
        $bytes = [long]0
        $value = 0
        foreach ($f in $files) {
            $bytes += $f.Length
            $value += [ShipyardHelper]::CargoValue($f, [string]$site.path, [string]$site.target_path)
        }
        return @{
            Files = $files.Count
            Bytes = $bytes
            Value = $value
            Trips = [ShipyardHelper]::DryRunTrips($site, $files.Count, [int]$boat.capacity)
        }
    }

    # chargement : aucun deplacement, le payload est la liste des chemins
    [hashtable] Work($boat, $site) {
        $sel = [ShipyardHelper]::SelectFiles([string]$site.path, [int]$boat.capacity, 0, [int]$site.id)
        $paths = @($sel | ForEach-Object { $_.FullName })
        return @{
            Value   = 0
            Files   = 0
            Payload = $paths
            Message = "$($paths.Count) fichier(s) charge(s)"
        }
    }

    [hashtable] Unload($boat, $site) {
        $fleet = [Fleet]::GetInstance()
        $dest = [string]$site.target_path
        $value = 0
        $moved = 0
        $collisions = 0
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
            if (Test-Path -LiteralPath $newPath) {
                $collisions++
                $skipped++
                $fleet.Log($boat.id, $site.id, 'skipped', $src, $newPath, $null, $null, 'collision')
                continue
            }
            try {
                $fi = Get-Item -LiteralPath $src -ErrorAction Stop
                $v = [ShipyardHelper]::CargoValue($fi, [string]$site.path, $dest)
                $size = $fi.Length
                Move-Item -LiteralPath $src -Destination $dest -ErrorAction Stop
                $value += $v
                $moved++
                $fleet.Log($boat.id, $site.id, 'moved', $src, $newPath, $size, $v, $null)
            }
            catch {
                $failed++
                $fleet.Log($boat.id, $site.id, 'failed', $src, $null, $null, $null, $_.Exception.Message)
            }
        }
        return @{
            Value      = $value
            Files      = $moved
            Collisions = $collisions
            Message    = "$moved deplace(s), $collisions collision(s), $skipped ignore(s), $failed echec(s)"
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

    # Option "toute autre touche" (catchAll) : remplace Q pour quitter / revenir.
    static [hashtable] Back([string] $label) {
        return @{ key = '*'; label = $label; command = 'exit'; color = 'Gray'; catchAll = $true }
    }

    # Ligne "Libelle : valeur" avec le libelle colore.
    static [void] Field([string] $label, [string] $value, [string] $valueColor) {
        Write-Host " $label" -NoNewline -ForegroundColor Cyan
        Write-Host ' : ' -NoNewline -ForegroundColor DarkGray
        Write-Host $value -ForegroundColor $valueColor
    }

    static [string] Short([string] $s, [int] $max) {
        if ($s.Length -le $max) { return $s }
        return $s.Substring(0, $max - 1) + '…'
    }

    static [string] Devise() { return [string][Wallet]::GetInstance().devise }

    static [string] Money([object] $v) { return ('{0:N0}{1}' -f [long]$v, [ShipyardMenu]::Devise()) }

    static [void] Pause() { Read-Host 'Entrée pour continuer' | Out-Null }

    static [void] Err([string] $msg) { Write-Host $msg -ForegroundColor Red }

    # ----- ecran principal -----
    static [string] GetMainJson() {
        $opts = [System.Collections.Generic.List[hashtable]]::new()
        $boats = @([Fleet]::GetInstance().GetBoats())
        $i = 0
        foreach ($b in $boats) {
            $i++
            $opts.Add([ShipyardMenu]::Opt([string]$i, "Détail : $($b.name)", 'White'))
        }
        $opts.Add([ShipyardMenu]::Opt('A', 'Acheter un bateau', 'Green'))
        $opts.Add([ShipyardMenu]::Opt('E', 'Événements', 'Cyan'))
        $opts.Add([ShipyardMenu]::Opt('C', 'Tout encaisser', 'Yellow'))
        $opts.Add([ShipyardMenu]::Opt('T', 'Avancer d''une étape', 'White'))
        $opts.Add([ShipyardMenu]::Opt('S', 'Automatisation', 'White'))
        $opts.Add([ShipyardMenu]::Opt('?', 'Aide', 'Cyan'))
        $opts.Add([ShipyardMenu]::Back('Quitter (autre touche)'))
        $menu = @{ title = '~~ CHANTIER ~~'; subtitle = 'Flotte'; color = 'Cyan'; options = $opts.ToArray() }
        return ($menu | ConvertTo-Json -Depth 5)
    }

    static [void] RenderMainHeader() {
        $fleet = [Fleet]::GetInstance()
        $boats = @($fleet.GetBoats())
        $hold = [long]0
        foreach ($b in $boats) { $hold += [long]$b.hold_value }
        $unread = $fleet.UnreadCount()
        Write-Host (" FLOTTE  ({0} bateau(x) · cale totale {1} · {2} événement(s) non lus)" -f $boats.Count, [ShipyardMenu]::Money($hold), $unread) -ForegroundColor Cyan
        Write-Host (" {0,-3}{1,-14}{2,-8}{3,-14}{4,-34}{5,-9}{6}" -f '#', 'Nom', 'Type', 'État', 'Chantier', 'Voyages', 'Cale') -ForegroundColor DarkGray
        $i = 0
        foreach ($b in $boats) {
            $i++
            $site = $fleet.GetActiveSite([int]$b.id)
            $chantier = '—'
            $voy = '—'
            if ($null -ne $site) {
                $chantier = 'EN_CHANTIER_' + (Split-Path -Leaf ([string]$site.path))
                if (-not [string]::IsNullOrEmpty([string]$site.target_path)) {
                    $chantier += ' → ' + (Split-Path -Leaf ([string]$site.target_path))
                }
                if ([string]$site.stop_mode -eq 'trips') { $voy = "$($site.trips_done)/$($site.trips_planned)" }
                else { $voy = "$($site.trips_done)/∞" }
            }
            $state = [string][Fleet]::StateLabels[[string]$b.state]
            Write-Host (" {0,-3}{1,-14}{2,-8}{3,-14}{4,-34}{5,-9}{6}" -f $i, $b.name, $b.type, $state, $chantier, $voy, [ShipyardMenu]::Money($b.hold_value))
        }
        if ($boats.Count -eq 0) { Write-Host ' (aucun bateau — A pour en acheter un)' -ForegroundColor DarkGray }
        Write-Host ''
    }

    # ----- detail bateau -----
    static [string] GetBoatJson([int] $id) {
        $fleet = [Fleet]::GetInstance()
        $boat = $fleet.GetBoat($id)
        $opts = [System.Collections.Generic.List[hashtable]]::new()
        if ($null -ne $boat) {
            if ($null -eq $fleet.GetActiveSite($id)) { $opts.Add([ShipyardMenu]::Opt('P', 'Poser un chantier', 'Green')) }
            $opts.Add([ShipyardMenu]::Opt('R', 'Rappeler', 'White'))
            if ([string]$boat.state -eq 'error') { $opts.Add([ShipyardMenu]::Opt('L', 'Relancer', 'Yellow')) }
            $opts.Add([ShipyardMenu]::Opt('E', 'Encaisser', 'Yellow'))
            $opts.Add([ShipyardMenu]::Opt('J', 'Journal', 'Cyan'))
            $opts.Add([ShipyardMenu]::Opt('U', 'Améliorer', 'White'))
            $opts.Add([ShipyardMenu]::Opt('N', 'Renommer', 'White'))
            $opts.Add([ShipyardMenu]::Opt('V', 'Vendre', 'Red'))
        }
        $opts.Add([ShipyardMenu]::Back('Retour (autre touche)'))
        $title = '~~ BATEAU ~~'
        if ($null -ne $boat) { $title = "~~ $($boat.name) ~~" }
        $menu = @{ title = $title; subtitle = 'Détail'; color = 'Cyan'; options = $opts.ToArray() }
        return ($menu | ConvertTo-Json -Depth 5)
    }

    static [void] RenderBoatHeader([int] $id) {
        $fleet = [Fleet]::GetInstance()
        $b = $fleet.GetBoat($id)
        if ($null -eq $b) { Write-Host ' Bateau introuvable' -ForegroundColor Red; return }
        Write-Host (" {0} ({1}) niveau {2} · capacité {3} · vitesse {4}" -f $b.name, $b.type, $b.level, $b.capacity, $b.speed) -ForegroundColor Cyan
        [ShipyardMenu]::Field('Port', [string]$b.home_port, 'White')
        [ShipyardMenu]::Field('Position', [string]$b.location, 'White')
        $state = [string][Fleet]::StateLabels[[string]$b.state]
        if ([string]$b.state -eq 'error') { [ShipyardMenu]::Field('État', "$state — $($b.last_error)", 'Red') }
        else {
            $stColor = 'Yellow'
            if ([string]$b.state -eq 'working') { $stColor = 'Green' }
            elseif ([string]$b.state -eq 'idle') { $stColor = 'DarkGray' }
            [ShipyardMenu]::Field('État', $state, $stColor)
        }
        $site = $fleet.GetActiveSite($id)
        if ($null -eq $site) { [ShipyardMenu]::Field('Chantier', '—', 'DarkGray') }
        else {
            $lbl = [string]$site.path
            if (-not [string]::IsNullOrEmpty([string]$site.target_path)) { $lbl += " → $($site.target_path)" }
            $voy = "$($site.trips_done)/∞"
            if ([string]$site.stop_mode -eq 'trips') { $voy = "$($site.trips_done)/$($site.trips_planned)" }
            [ShipyardMenu]::Field('Chantier', "$lbl (voyages $voy)", 'White')
        }
        [ShipyardMenu]::Field('Cale', ("{0} ({1} fichier(s))" -f [ShipyardMenu]::Money($b.hold_value), $b.hold_files), 'Yellow')
        Write-Host ''
    }

    # ----- journal d'un bateau -----
    static [string] GetBoatLogJson([int] $id) {
        $title = '~~ JOURNAL ~~'
        $b = [Fleet]::GetInstance().GetBoat($id)
        if ($null -ne $b) { $title = "~~ JOURNAL : $($b.name) ~~" }
        $menu = @{ title = $title; subtitle = '20 dernières entrées'; color = 'Cyan'; options = @([ShipyardMenu]::Back('Retour (autre touche)')) }
        return ($menu | ConvertTo-Json -Depth 5)
    }

    static [void] RenderBoatLog([int] $id) {
        $rows = @([SailorDb]::GetInstance().Query('SELECT * FROM fleet_log WHERE boat_id = @b ORDER BY id DESC LIMIT 20', @{ b = $id }))
        if ($rows.Count -eq 0) { Write-Host ' Aucune entrée' -ForegroundColor DarkGray }
        $labels = @{ recycled = 'recyclé'; moved = 'déplacé'; skipped = 'ignoré'; failed = 'échec' }
        $colors = @{ recycled = 'Green'; moved = 'Cyan'; skipped = 'Yellow'; failed = 'Red' }
        $lastDay = ''
        foreach ($r in $rows) {
            $l = [Fleet]::ToHash($r)
            $dt = [datetime]::MinValue
            $time = '--:--'
            $day = ''
            if ([datetime]::TryParse([string]$l.at, [ref]$dt)) {
                $dt = $dt.ToLocalTime()
                $time = $dt.ToString('HH:mm')
                $day = $dt.ToString('dd/MM')
            }
            if ($day -ne $lastDay) {
                Write-Host " ── $day ──" -ForegroundColor DarkGray
                $lastDay = $day
            }
            $action = [string]$l.action
            $label = $action
            if ($labels.ContainsKey($action)) { $label = $labels[$action] }
            $color = 'White'
            if ($colors.ContainsKey($action)) { $color = $colors[$action] }
            $name = [ShipyardMenu]::Short((Split-Path -Leaf ([string]$l.source)), 40)
            Write-Host "  $time " -NoNewline -ForegroundColor DarkGray
            Write-Host ('{0,-8}' -f $label) -NoNewline -ForegroundColor $color
            Write-Host $name -NoNewline
            if (-not [string]::IsNullOrEmpty([string]$l.destination)) {
                Write-Host (' → ' + (Split-Path -Leaf ([string]$l.destination))) -NoNewline -ForegroundColor DarkGray
            }
            if (-not [string]::IsNullOrEmpty([string]$l.reason)) {
                Write-Host " ($($l.reason))" -NoNewline -ForegroundColor DarkGray
            }
            if ($null -ne $l.value -and [long]$l.value -gt 0) {
                Write-Host ('  +' + [ShipyardMenu]::Money($l.value)) -NoNewline -ForegroundColor Yellow
            }
            Write-Host ''
        }
        Write-Host ''
    }

    static [void] ShowBoatLog([int] $id) {
        $menu = [Menu]::New([ShipyardMenu]::GetBoatLogJson($id))
        $menu.SetHeader({ [ShipyardMenu]::RenderBoatLog($id) }.GetNewClosure())
        $menu.Show() | Out-Null
    }

    # ----- evenements -----
    static [string] GetEventsJson() {
        $menu = @{ title = '~~ ÉVÉNEMENTS ~~'; subtitle = 'Non lus d''abord (30 max)'; color = 'Cyan'; options = @([ShipyardMenu]::Back('Retour (autre touche)')) }
        return ($menu | ConvertTo-Json -Depth 5)
    }

    static [void] RenderEventsHeader() {
        $events = @([Fleet]::GetInstance().GetEvents(30))
        if ($events.Count -eq 0) { Write-Host ' Aucun événement' -ForegroundColor DarkGray }
        foreach ($e in $events) {
            $color = 'DarkGray'
            if ([int]$e.read -eq 0) { $color = 'White' }
            if ([string]$e.level -eq 'error') { $color = 'Red' }
            elseif ([string]$e.level -eq 'warn') { $color = 'Yellow' }
            $mark = ' '
            if ([int]$e.read -eq 0) { $mark = '*' }
            Write-Host " $mark $($e.at) [$($e.level)] $($e.message)" -ForegroundColor $color
        }
        Write-Host ''
        [Fleet]::GetInstance().MarkEventsRead()
    }

    static [void] ShowEvents() {
        $menu = [Menu]::New([ShipyardMenu]::GetEventsJson())
        $menu.SetHeader({ [ShipyardMenu]::RenderEventsHeader() })
        $menu.Show() | Out-Null
    }

    # ----- boucles -----
    [void] Run() {
        $running = $true
        while ($running) {
            $menu = [Menu]::New([ShipyardMenu]::GetMainJson())
            $menu.SetHeader({ [ShipyardMenu]::RenderMainHeader() })
            $choice = ([string]$menu.Show()).Trim().ToUpper()
            # Touche non prévue (catchAll) : on quitte.
            if ($choice -notin @('A', 'E', 'C', 'T', 'S', '?') -and $choice -notmatch '^\d+$') { $running = $false; continue }
            try {
                if ($choice -match '^\d+$') {
                    $boats = @([Fleet]::GetInstance().GetBoats())
                    $idx = [int]$choice - 1
                    if ($idx -ge 0 -and $idx -lt $boats.Count) { $this.ShowBoat([int]$boats[$idx].id) }
                    else { $running = $false }
                }
                elseif ($choice -eq 'A') { $this.Buy() }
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

    static [void] ShowHelp() {
        Write-Host ''
        Write-Host ' AIDE CHANTIER' -ForegroundColor Cyan
        Write-Host ' Principe : des bateaux autonomes travaillent sur des dossiers (chantiers) et avancent a chaque tick.'
        Write-Host ' Types : fisher supprime les fichiers du dossier A ; cargo deplace de A vers B sans ecraser.'
        Write-Host ' Achat : setDock prealable, prix 1000 x 2^(nombre de bateaux).'
        Write-Host ''
        Write-Host ' Menu principal :' -ForegroundColor Cyan
        Write-Host '   <numero> Detail d''un bateau   A Acheter un bateau   E Evenements'
        Write-Host '   C Tout encaisser   T Avancer d''une etape (tick manuel)   S Automatisation (tache planifiee)'
        Write-Host '   Toute autre touche (ou Entree) : quitter'
        Write-Host ''
        Write-Host ' Detail d''un bateau :' -ForegroundColor Cyan
        Write-Host '   P Poser un chantier : modes empty ou trips, simulation, dossiers refuses, etiquette EN_CHANTIER_<nom>'
        Write-Host '   R Rappeler   L Relancer (si erreur)   E Encaisser   J Journal (20 dernieres entrees)'
        Write-Host '   U Ameliorer (500 x niveau, max 10)   N Renommer   V Vendre (moitie du prix)'
        Write-Host '   Toute autre touche (ou Entree) : retour'
        Write-Host ''
        [ShipyardMenu]::Pause()
    }

    [void] Show() { $this.Run() }

    [void] ShowBoat([int] $id) {
        $fleet = [Fleet]::GetInstance()
        $running = $true
        while ($running) {
            if ($null -eq $fleet.GetBoat($id)) { return }
            $menu = [Menu]::New([ShipyardMenu]::GetBoatJson($id))
            $menu.SetHeader({ [ShipyardMenu]::RenderBoatHeader($id) }.GetNewClosure())
            $choice = ([string]$menu.Show()).Trim().ToUpper()
            # Touche non prévue (catchAll) : retour.
            if ($choice -notin @('P', 'R', 'L', 'E', 'J', 'U', 'N', 'V')) { $running = $false; continue }
            try {
                switch ($choice) {
                    'J' { [ShipyardMenu]::ShowBoatLog($id) }
                    'P' { $this.PlaceSite($id) }
                    'R' { $fleet.Recall($id); Write-Host 'Bateau rappelé' -ForegroundColor Green; [ShipyardMenu]::Pause() }
                    'L' { $fleet.Restart($id); Write-Host 'Bateau relancé' -ForegroundColor Green; [ShipyardMenu]::Pause() }
                    'E' {
                        $n = $fleet.CashIn($id)
                        Write-Host "Encaissé : $([ShipyardMenu]::Money($n))" -ForegroundColor Green
                        [ShipyardMenu]::Pause()
                    }
                    'U' { $this.Upgrade($id) }
                    'N' {
                        $name = Read-Host 'Nouveau nom'
                        $fleet.Rename($id, $name)
                        Write-Host 'Renommé' -ForegroundColor Green
                        [ShipyardMenu]::Pause()
                    }
                    'V' {
                        $b = $fleet.GetBoat($id)
                        $amount = [int][Math]::Floor([long]$b.purchase_price / 2)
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

    # ----- actions -----
    [void] Buy() {
        $fleet = [Fleet]::GetInstance()
        if ($null -eq [DockMap]::dockLocations) { [DockMap]::init() }
        $docks = @([DockMap]::dockLocations)
        if ($docks.Count -eq 0) { [ShipyardMenu]::Err('Définissez d''abord un port (setDock)'); [ShipyardMenu]::Pause(); return }
        $type = (Read-Host 'Type (fisher/cargo)').Trim().ToLower()
        if ($type -ne 'fisher' -and $type -ne 'cargo') { [ShipyardMenu]::Err("Type inconnu : '$type'"); [ShipyardMenu]::Pause(); return }
        $name = Read-Host 'Nom du bateau'
        if ([string]::IsNullOrWhiteSpace($name)) { [ShipyardMenu]::Err('Le nom ne peut pas être vide'); [ShipyardMenu]::Pause(); return }
        for ($i = 0; $i -lt $docks.Count; $i++) { Write-Host ("  {0}. {1}" -f ($i + 1), $docks[$i]) }
        $n = 0
        $sel = Read-Host 'Port (numéro)'
        if (-not [int]::TryParse($sel, [ref]$n) -or $n -lt 1 -or $n -gt $docks.Count) { [ShipyardMenu]::Err('Port invalide'); [ShipyardMenu]::Pause(); return }
        $port = [string]$docks[$n - 1]
        $price = $fleet.GetPrice()
        $w = [Wallet]::GetInstance()
        Write-Host "Prix : $([ShipyardMenu]::Money($price)) — solde : $([ShipyardMenu]::Money($w.valeur))"
        $ok = Read-Host 'Confirmer l''achat ? (o/N)'
        if ($ok -notmatch '^[oOyY]') { return }
        $b = $fleet.Buy($type, $name, $port)
        Write-Host "Bateau acheté : $($b.name)" -ForegroundColor Green
        [ShipyardMenu]::Pause()
    }

    [void] Upgrade([int] $id) {
        $fleet = [Fleet]::GetInstance()
        $b = $fleet.GetBoat($id)
        $cost = [int]$global:sailor_fleet_upgrade_cost * [int]$b.level
        $s = (Read-Host "Améliorer : (c)apacité ou (v)itesse ? (coût $([ShipyardMenu]::Money($cost)))").Trim().ToLower()
        $stat = ''
        if ($s -like 'c*') { $stat = 'capacity' } elseif ($s -like 'v*') { $stat = 'speed' }
        if ($stat -eq '') { return }
        $paid = $fleet.Upgrade($id, $stat)
        Write-Host "Amélioré ($stat) pour $([ShipyardMenu]::Money($paid))" -ForegroundColor Green
        [ShipyardMenu]::Pause()
    }

    [void] PlaceSite([int] $id) {
        $fleet = [Fleet]::GetInstance()
        $boat = $fleet.GetBoat($id)
        $cur = (Get-Location).Path
        $a = Read-Host "Dossier A [$cur]"
        if ([string]::IsNullOrWhiteSpace($a)) { $a = $cur }
        $b = ''
        $isCargo = ([string]$boat.type -eq 'cargo')
        if ($isCargo) { $b = Read-Host 'Dossier B (destination)' }
        $mode = (Read-Host 'Mode d''arrêt (empty/trips)').Trim().ToLower()
        $trips = $null
        if ($mode -eq 'trips') {
            $t = 0
            if (-not [int]::TryParse((Read-Host 'Nombre de voyages'), [ref]$t) -or $t -lt 1) { throw 'Nombre de voyages invalide (entier >= 1 attendu)' }
            $trips = $t
        }
        elseif ($mode -ne 'empty') { throw "Mode d'arrêt inconnu : '$mode'" }

        $site = @{ boat_id = [long]$id; path = [DockMap]::normalize($a); target_path = ''; stop_mode = $mode; trips_planned = $trips }
        if ($isCargo) { $site.target_path = [DockMap]::normalize($b) }
        $msg = [FleetGuard]::CheckSite($site, [string]$boat.type)
        if ($msg -ne '') { throw $msg }
        $worker = [Fleet]::GetWorker([string]$boat.type)
        if ($null -eq $worker) { throw "Aucun worker pour le type '$($boat.type)'" }
        $msg = [string]$worker.Validate($site)
        if ($msg -ne '') { throw $msg }
        $dry = $worker.DryRun($site, $boat)
        Write-Host ("Simulation : {0} fichier(s), {1} octets, valeur {2}, {3} voyage(s)" -f $dry.Files, $dry.Bytes, [ShipyardMenu]::Money($dry.Value), $dry.Trips) -ForegroundColor Cyan
        $ok = Read-Host 'Poser le chantier ? (o/N)'
        if ($ok -notmatch '^[oOyY]') { return }
        $fleet.CreateSite($id, [string]$site.path, [string]$site.target_path, $mode, $trips) | Out-Null
        Write-Host 'Chantier posé' -ForegroundColor Green
        [ShipyardMenu]::Pause()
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
        if (-not [Fleet]::HasScheduler()) {
            Write-Host 'Automatisation indisponible (core scheduler non chargé)' -ForegroundColor Yellow
            [ShipyardMenu]::Pause()
            return
        }
        $st = Get-SchedulerStatus
        Write-Host "Tâche Windows : $($st.TaskName) — actif : $($st.Active) — état : $($st.State)"
        Write-Host "Dernier tick : $($st.LastTick) — prochain : $($st.NextTick)"
        $job = [Fleet]::GetInstance().GetJob()
        if ($null -eq $job) { Write-Host 'Job sailor-fleet : absent' -ForegroundColor Yellow }
        else {
            $en = 'non'
            if ([int]$job.enabled -eq 1) { $en = 'oui' }
            Write-Host "Job sailor-fleet : activé $en — dernier passage : $($job.last_run) — prochain : $($job.next_run)"
        }
        if (-not $st.Active) {
            $ok = Read-Host 'La tâche Windows est inactive. L''activer ? (o/N)'
            if ($ok -match '^[oOyY]') { Enable-Scheduler | Out-Null; Write-Host 'Tâche activée' -ForegroundColor Green }
        }
        [ShipyardMenu]::Pause()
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
        $opts.Add([ShipyardMenu]::Back('Retour (autre touche)'))
        $menu = @{ title = '~~ PARAMÈTRES ~~'; subtitle = 'Choisir un paramètre à modifier'; color = 'Cyan'; options = $opts.ToArray() }
        return ($menu | ConvertTo-Json -Depth 5)
    }

    static [void] Show() {
        $running = $true
        while ($running) {
            $menu = [Menu]::New([SettingsMenu]::GetJson())
            $choice = ([string]$menu.Show()).Trim().ToUpper()
            if ($choice -ne '?' -and $choice -notmatch '^\d+$') { $running = $false; continue }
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

    static [void] ShowHelp() {
        Write-Host ''
        Write-Host ' AIDE PARAMETRES' -ForegroundColor Cyan
        Write-Host ' Intervalle de tick : 1 a 1440 minutes (defaut 5), repercute sur la tache planifiee.'
        Write-Host ' Go max par voyage  : 1 a 100 (defaut 5) ; le premier fichier est toujours pris.'
        Write-Host ' Taper le numero du parametre pour le modifier. Toute autre touche (ou Entree) pour revenir.'
        Write-Host ''
        [ShipyardMenu]::Pause()
    }
}

class SailorMenu {

    static [string] GetJson() {
        $opts = @(
            [ShipyardMenu]::Opt('1', 'Bigfish', 'White'),
            [ShipyardMenu]::Opt('2', 'Cargo', 'White'),
            [ShipyardMenu]::Opt('3', 'Raccourcis', 'White'),
            [ShipyardMenu]::Opt('4', 'Chantiers', 'White'),
            [ShipyardMenu]::Opt('5', 'Marchand', 'White'),
            [ShipyardMenu]::Opt('6', 'Paramètres', 'White'),
            [ShipyardMenu]::Opt('?', 'Aide', 'Cyan'),
            [ShipyardMenu]::Opt('Q', 'Quitter', 'Gray')
        )
        $menu = @{ title = '~~ SAILOR ~~'; subtitle = 'Menu principal'; color = 'Cyan'; options = $opts }
        return ($menu | ConvertTo-Json -Depth 5)
    }

    static [void] RenderHeader() {
        $w = [Wallet]::GetInstance()
        Write-Host " Solde : $([ShipyardMenu]::Money($w.valeur))" -ForegroundColor Yellow
        $n = [Fleet]::GetInstance().UnreadCount()
        if ($n -gt 0) { Write-Host " ⚓ $n événement(s) de la flotte (chantier → E)" -ForegroundColor Cyan }
        Write-Host ''
    }

    static [void] Run() {
        $choice = ''
        while ($choice -ne 'Q') {
            $menu = [Menu]::New([SailorMenu]::GetJson())
            $menu.SetHeader({ [SailorMenu]::RenderHeader() })
            $choice = ([string]$menu.Show()).Trim().ToUpper()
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

    static [void] ShowHelp() {
        Write-Host ''
        Write-Host ' AIDE SAILOR' -ForegroundColor Cyan
        Write-Host ' 1 Bigfish    : pecher les fichiers du dossier courant dans le filet, puis les vendre au port.'
        Write-Host ' 2 Cargo      : charger des colis, naviguer vers un autre dossier, decharger pour etre paye selon la distance.'
        Write-Host ' 3 Raccourcis : dossiers favoris, ouverture par numero, gain plafonne par jour.'
        Write-Host ' 4 Chantiers  : bateaux autonomes fisher ou cargo, qui avancent a chaque tick.'
        Write-Host ' 5 Marchand   : equipements et ameliorations.'
        Write-Host ' 6 Parametres : tick et Go max par voyage.'
        Write-Host ''
        Write-Host ' Commandes : sailor, bigfish (bf), cargo, shortcut (scut), chantier (chan), Merchant, Wallet, Bag, Dock, setDock' -ForegroundColor DarkGray
        Write-Host ''
        [ShipyardMenu]::Pause()
    }

    static [void] Show() { [SailorMenu]::Run() }
}