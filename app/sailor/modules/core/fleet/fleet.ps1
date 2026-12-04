# Fleet : bateaux autonomes (donnees, achat/vente, chantiers, garde-fous, job scheduler).
# Core : ne reference jamais FishFile, FishType, Parcel, CargoShip, Fisher ni Bag.

class FleetGuard {
    static [string[]] $ExtraForbidden = @()
    static [string[]] $AllowedOverride = @()

    # $p est sous $base (ou egal), insensible a la casse
    static [bool] IsUnder([string] $p, [string] $base) {
        if ([string]::IsNullOrWhiteSpace($base) -or [string]::IsNullOrWhiteSpace($p)) { return $false }
        $bb = $base.TrimEnd('\')
        if ($p.Equals($base, [StringComparison]::OrdinalIgnoreCase) -or $p.Equals($bb, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        return $p.StartsWith($bb + '\', [StringComparison]::OrdinalIgnoreCase)
    }

    # Controle d'un dossier (A ou B) ; '' si valide
    static [string] CheckPath([string] $p, [string] $label) {
        if (-not (Test-Path -LiteralPath $p -PathType Container)) {
            return "Dossier introuvable ($label) : $p"
        }

        $overridden = $false
        foreach ($ov in @([FleetGuard]::AllowedOverride)) {
            $n = [DockMap]::normalize([string]$ov)
            if ([FleetGuard]::IsUnder($p, $n)) { $overridden = $true; break }
        }

        if (-not $overridden) {
            if ([IO.Path]::GetPathRoot($p) -eq $p) { return "Dossier interdit ($label) : racine de disque" }

            $bases = [System.Collections.Generic.List[string]]::new()
            foreach ($name in @('WINDIR', 'ProgramFiles', 'ProgramFiles(x86)', 'APPDATA', 'LOCALAPPDATA')) {
                $v = [Environment]::GetEnvironmentVariable($name)
                if (-not [string]::IsNullOrWhiteSpace($v)) { $bases.Add([DockMap]::normalize($v)) }
            }
            if (-not [string]::IsNullOrWhiteSpace([string]$global:PSConfigRoot)) { $bases.Add([DockMap]::normalize([string]$global:PSConfigRoot)) }
            foreach ($x in @([FleetGuard]::ExtraForbidden)) {
                if (-not [string]::IsNullOrWhiteSpace([string]$x)) { $bases.Add([DockMap]::normalize([string]$x)) }
            }
            foreach ($base in $bases) {
                if ([FleetGuard]::IsUnder($p, $base)) { return "Dossier interdit ($label) : $p" }
            }

            $homeDir = [Environment]::GetFolderPath('UserProfile')
            if (-not [string]::IsNullOrWhiteSpace($homeDir)) {
                if ($p.Equals([DockMap]::normalize($homeDir), [StringComparison]::OrdinalIgnoreCase)) {
                    return "Dossier interdit ($label) : dossier personnel"
                }
            }
        }

        # depot git : le dossier ou un ancetre contient .git
        $cur = $p
        while (-not [string]::IsNullOrEmpty($cur)) {
            if (Test-Path -LiteralPath (Join-Path $cur '.git')) { return "Dossier interdit ($label) : depot git ($cur)" }
            $parent = [IO.Path]::GetDirectoryName($cur)
            if ([string]::IsNullOrEmpty($parent) -or $parent -eq $cur) { break }
            $cur = $parent
        }
        return ''
    }

    static [string] CheckSite([hashtable] $site, [string] $type) {
        $a = [DockMap]::normalize([string]$site.path)
        if ($a -eq '') { return 'Dossier (A) requis' }
        $b = ''
        $isCargo = ($type -eq 'cargo')
        if ($isCargo) {
            $b = [DockMap]::normalize([string]$site.target_path)
            if ($b -eq '') { return 'Destination (B) requise pour un cargo' }
        }

        $m = [FleetGuard]::CheckPath($a, 'A')
        if ($m -ne '') { return $m }

        if ($isCargo) {
            $m = [FleetGuard]::CheckPath($b, 'B')
            if ($m -ne '') { return $m }
            if ($a.Equals($b, [StringComparison]::OrdinalIgnoreCase)) { return 'A et B sont identiques' }
            if ([FleetGuard]::IsUnder($b, $a)) { return 'A est un ancetre de B' }
            if ([FleetGuard]::IsUnder($a, $b)) { return 'B est un ancetre de A' }
        }

        $ex = [long]-1
        if ($site.ContainsKey('boat_id') -and $null -ne $site.boat_id) { $ex = [long]$site.boat_id }
        $db = [SailorDb]::GetInstance()

        $r = @($db.Query("SELECT b.name AS name FROM fleet_site s JOIN fleet_boat b ON b.id = s.boat_id WHERE s.status = 'active' AND s.path = @p COLLATE NOCASE AND s.boat_id <> @b", @{ p = $a; b = $ex }))
        if ($r.Count -gt 0) { return "Dossier deja en chantier (bateau $($r[0].name))" }

        if ($isCargo) {
            $r = @($db.Query("SELECT b.name AS name FROM fleet_site s JOIN fleet_boat b ON b.id = s.boat_id WHERE s.status = 'active' AND b.type = 'cargo' AND s.path = @pb COLLATE NOCASE AND s.target_path = @pa COLLATE NOCASE AND s.boat_id <> @b", @{ pa = $a; pb = $b; b = $ex }))
            if ($r.Count -gt 0) { return "Route inverse deja active (bateau $($r[0].name))" }
        }
        return ''
    }
}

class Fleet {
    static [hashtable] $StateLabels = @{
        idle      = 'En attente'
        outbound  = 'En route'
        working   = 'Travaille'
        inbound   = 'Retour'
        unloading = 'Déchargement'
        error     = 'Erreur'
    }
    static [hashtable] $Workers = @{}

    static [Fleet] GetInstance() {
        if ($null -eq $global:sailor_fleet) {
            $global:sailor_fleet = [Fleet]::new()
        }
        return $global:sailor_fleet
    }

    # --- registre de workers ---
    static [void] RegisterWorker([string] $type, [object] $worker) {
        [Fleet]::Workers[$type] = $worker
    }

    static [object] GetWorker([string] $type) {
        if ([Fleet]::Workers.ContainsKey($type)) { return [Fleet]::Workers[$type] }
        return $null
    }

    # --- utilitaires ---
    static [hashtable] ToHash([object] $row) {
        $h = @{}
        if ($null -eq $row) { return $h }
        if ($row -is [System.Data.DataRow]) {
            foreach ($c in $row.Table.Columns) {
                $v = $row[$c]
                if ($v -is [DBNull]) { $v = $null }
                $h[$c.ColumnName] = $v
            }
        }
        else {
            foreach ($p in $row.PSObject.Properties) {
                $v = $p.Value
                if ($v -is [DBNull]) { $v = $null }
                $h[$p.Name] = $v
            }
        }
        return $h
    }

    static [object] Nz([object] $v) {
        if ($null -eq $v) { return [DBNull]::Value }
        if ($v -is [string] -and $v -eq '') { return [DBNull]::Value }
        return $v
    }

    # --- chantier : requete publique ---
    static [string] IsSite([string] $path) {
        $n = [DockMap]::normalize($path)
        if ($n -eq '') { return '' }
        $r = @([SailorDb]::GetInstance().Query("SELECT b.name AS name FROM fleet_site s JOIN fleet_boat b ON b.id = s.boat_id WHERE s.status = 'active' AND s.path = @p COLLATE NOCASE", @{ p = $n }))
        if ($r.Count -gt 0) { return [string]$r[0].name }
        return ''
    }

    static [void] NotifyOnce() {
        if ($global:sailor_fleet_notified) { return }
        $n = [Fleet]::GetInstance().UnreadCount()
        if ($n -gt 0) {
            Write-Host "⚓ $n événement(s) de la flotte (chantier → E)" -ForegroundColor Cyan
            $global:sailor_fleet_notified = $true
        }
    }

    # --- scheduler ---
    static [bool] HasScheduler() {
        return [bool](Get-Command Add-SchedulerJob -ErrorAction SilentlyContinue)
    }

    static [void] EnsureJob() {
        if (-not [Fleet]::HasScheduler()) { return }
        if ($null -ne [Fleet]::GetInstance().GetJob()) { return }
        $script = Join-Path $global:sailor_shipyard_path 'fleet_tick.ps1'
        $n = [int][SailorSettings]::Get('fleet.tick_minutes')
        Add-SchedulerJob -Name 'sailor-fleet' -ScriptPath $script -Arguments "-ProfileName $global:profile_name" -Interval $n | Out-Null
    }

    [object] GetJob() {
        if (-not [Fleet]::HasScheduler()) { return $null }
        $j = @(Get-SchedulerJob -Name 'sailor-fleet')
        if ($j.Count -eq 0) { return $null }
        return $j[0]
    }

    [void] SyncJobInterval() {
        if (-not [Fleet]::HasScheduler()) { return }
        $job = $this.GetJob()
        if ($null -eq $job) { return }
        $n = [int][SailorSettings]::Get('fleet.tick_minutes')
        Set-SchedulerJob -Id $job.id -Interval $n | Out-Null
    }

    # --- lecture ---
    [hashtable[]] GetBoats() {
        $list = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($r in @([SailorDb]::GetInstance().Query('SELECT * FROM fleet_boat ORDER BY id'))) {
            $list.Add([Fleet]::ToHash($r))
        }
        return $list.ToArray()
    }

    [hashtable] GetBoat([int] $id) {
        $r = @([SailorDb]::GetInstance().Query('SELECT * FROM fleet_boat WHERE id = @i', @{ i = $id }))
        if ($r.Count -eq 0) { return $null }
        return [Fleet]::ToHash($r[0])
    }

    [hashtable] GetActiveSite([int] $boatId) {
        $r = @([SailorDb]::GetInstance().Query("SELECT * FROM fleet_site WHERE boat_id = @b AND status = 'active'", @{ b = $boatId }))
        if ($r.Count -eq 0) { return $null }
        return [Fleet]::ToHash($r[0])
    }

    [int] GetPrice() {
        $n = [int][SailorDb]::GetInstance().Scalar('SELECT COUNT(*) FROM fleet_boat')
        return [int]([double]$global:sailor_fleet_base_price * [Math]::Pow([double]$global:sailor_fleet_price_coef, $n))
    }

    # --- evenements / journal ---
    [void] AddEvent($boatId, [string] $level, [string] $msg) {
        $b = [DBNull]::Value
        if ($null -ne $boatId) { $b = [long]$boatId }
        [SailorDb]::GetInstance().Query('INSERT INTO fleet_event (boat_id, at, level, message, read) VALUES (@b, @a, @l, @m, 0)', @{
            b = $b; a = [SailorDb]::Now(); l = $level; m = $msg
        }) | Out-Null
    }

    [hashtable[]] GetEvents([int] $max) {
        $list = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($r in @([SailorDb]::GetInstance().Query('SELECT * FROM fleet_event ORDER BY read ASC, id DESC LIMIT @n', @{ n = $max }))) {
            $list.Add([Fleet]::ToHash($r))
        }
        return $list.ToArray()
    }

    [void] MarkEventsRead() {
        [SailorDb]::GetInstance().Query('UPDATE fleet_event SET read = 1 WHERE read = 0') | Out-Null
    }

    [int] UnreadCount() {
        return [int][SailorDb]::GetInstance().Scalar('SELECT COUNT(*) FROM fleet_event WHERE read = 0')
    }

    [void] Log($boatId, $siteId, [string] $action, [string] $source, [string] $destination, $size, $value, [string] $reason) {
        [SailorDb]::GetInstance().Query('INSERT INTO fleet_log (boat_id, site_id, at, action, source, destination, size, value, reason) VALUES (@b, @s, @a, @ac, @src, @dst, @sz, @v, @r)', @{
            b   = [Fleet]::Nz($boatId)
            s   = [Fleet]::Nz($siteId)
            a   = [SailorDb]::Now()
            ac  = $action
            src = $source
            dst = [Fleet]::Nz($destination)
            sz  = [Fleet]::Nz($size)
            v   = [Fleet]::Nz($value)
            r   = [Fleet]::Nz($reason)
        }) | Out-Null
    }

    # --- achat / vente / amelioration ---
    [hashtable] Buy([string] $type, [string] $name, [string] $homePort) {
        if ($type -ne 'fisher' -and $type -ne 'cargo') { throw "Type de bateau inconnu : '$type'" }
        if ([string]::IsNullOrWhiteSpace($name)) { throw 'Le nom ne peut pas etre vide' }
        $name = $name.Trim()
        $db = [SailorDb]::GetInstance()
        if ($null -ne $db.Scalar('SELECT 1 FROM fleet_boat WHERE name = @n COLLATE NOCASE', @{ n = $name })) { throw "Nom deja pris : '$name'" }

        if ($null -eq [DockMap]::dockLocations) { [DockMap]::init() }
        if ([DockMap]::dockLocations.Count -eq 0) { throw 'Définissez d''abord un port (setDock)' }
        $port = [DockMap]::normalize($homePort)
        if ($port -eq '' -or -not [DockMap]::isDock($port)) { throw "Ce chemin n'est pas un port : '$homePort'" }

        $price = $this.GetPrice()
        $w = [Wallet]::GetInstance()
        if ([long]$w.valeur -lt $price) { throw "Solde insuffisant : $price $($w.devise) requis (solde $($w.valeur) $($w.devise))" }

        $cap = [int]$global:sailor_fleet_fisher_capacity
        $spd = [int]$global:sailor_fleet_fisher_speed
        if ($type -eq 'cargo') {
            $cap = [int]$global:sailor_fleet_cargo_capacity
            $spd = [int]$global:sailor_fleet_cargo_speed
        }

        $w.AddValue(-[long]$price)
        $now = [SailorDb]::Now()
        $db.Query("INSERT INTO fleet_boat (name, type, level, capacity, speed, home_port, location, state, purchase_price, created_at, updated_at) VALUES (@n, @t, 1, @c, @s, @h, @h, 'idle', @p, @now, @now)", @{
            n = $name; t = $type; c = $cap; s = $spd; h = $port; p = $price; now = $now
        }) | Out-Null

        $row = @($db.Query('SELECT * FROM fleet_boat WHERE name = @n', @{ n = $name }))
        if ($row.Count -eq 0) {
            $w.AddValue([long]$price)
            throw "Achat echoue : bateau non enregistre"
        }
        $boat = [Fleet]::ToHash($row[0])
        $this.AddEvent($boat.id, 'info', "Bateau acheté : $name ($type) pour $price")
        [Fleet]::EnsureJob()
        return $boat
    }

    [int] Sell([int] $id) {
        $boat = $this.GetBoat($id)
        if ($null -eq $boat) { throw "Bateau introuvable : $id" }
        if ([string]$boat.state -ne 'idle') { throw "Vente impossible : le bateau n'est pas en attente ($($boat.name))" }
        if ($null -ne $this.GetActiveSite($id)) { throw "Vente impossible : un chantier est actif ($($boat.name))" }
        if ([long]$boat.hold_value -ne 0) { throw "Vente impossible : encaissez d'abord la cale ($($boat.name))" }

        $amount = [int][Math]::Floor([long]$boat.purchase_price / 2)
        $db = [SailorDb]::GetInstance()
        $db.InTx({
            $db.Query('DELETE FROM fleet_site WHERE boat_id = @b', @{ b = $id }) | Out-Null
            $db.Query('DELETE FROM fleet_boat WHERE id = @b', @{ b = $id }) | Out-Null
        }.GetNewClosure())
        [Wallet]::GetInstance().AddValue([long]$amount)
        $this.AddEvent($id, 'info', "Bateau vendu : $($boat.name) pour $amount")
        return $amount
    }

    [void] Rename([int] $id, [string] $name) {
        if ([string]::IsNullOrWhiteSpace($name)) { throw 'Le nom ne peut pas etre vide' }
        $name = $name.Trim()
        if ($null -eq $this.GetBoat($id)) { throw "Bateau introuvable : $id" }
        $db = [SailorDb]::GetInstance()
        if ($null -ne $db.Scalar('SELECT 1 FROM fleet_boat WHERE name = @n COLLATE NOCASE AND id <> @i', @{ n = $name; i = $id })) { throw "Nom deja pris : '$name'" }
        $db.Query('UPDATE fleet_boat SET name = @n, updated_at = @u WHERE id = @i', @{ n = $name; u = [SailorDb]::Now(); i = $id }) | Out-Null
    }

    # Renvoie le cout paye
    [int] Upgrade([int] $id, [string] $stat) {
        if ($stat -ne 'capacity' -and $stat -ne 'speed') { throw "Amelioration inconnue : '$stat'" }
        $boat = $this.GetBoat($id)
        if ($null -eq $boat) { throw "Bateau introuvable : $id" }
        $level = [int]$boat.level
        if ($level -ge [int]$global:sailor_fleet_max_level) { throw "Niveau maximal atteint ($level)" }
        $cost = [int]$global:sailor_fleet_upgrade_cost * $level
        $w = [Wallet]::GetInstance()
        if ([long]$w.valeur -lt $cost) { throw "Solde insuffisant : $cost $($w.devise) requis (solde $($w.valeur) $($w.devise))" }

        $w.AddValue(-[long]$cost)
        $db = [SailorDb]::GetInstance()
        $sql = 'UPDATE fleet_boat SET capacity = capacity + 2, level = level + 1, updated_at = @u WHERE id = @i'
        if ($stat -eq 'speed') { $sql = 'UPDATE fleet_boat SET speed = speed + 1, level = level + 1, updated_at = @u WHERE id = @i' }
        $db.Query($sql, @{ u = [SailorDb]::Now(); i = $id }) | Out-Null
        return $cost
    }

    # --- chantiers ---
    [int] CreateSite([int] $boatId, [string] $path, [string] $targetPath, [string] $stopMode, [object] $tripsPlanned) {
        $boat = $this.GetBoat($boatId)
        if ($null -eq $boat) { throw "Bateau introuvable : $boatId" }
        if ($stopMode -ne 'trips' -and $stopMode -ne 'empty') { throw "Mode d'arret inconnu : '$stopMode'" }
        if ($null -ne $this.GetActiveSite($boatId)) { throw "Le bateau $($boat.name) a deja un chantier actif" }

        $a = [DockMap]::normalize($path)
        $b = ''
        if ([string]$boat.type -eq 'cargo') { $b = [DockMap]::normalize($targetPath) }
        $trips = $null
        if ($stopMode -eq 'trips') {
            $t = 0
            if ($null -eq $tripsPlanned -or -not [int]::TryParse([string]$tripsPlanned, [ref]$t) -or $t -lt 1) { throw 'Nombre de voyages invalide (entier >= 1 attendu)' }
            $trips = $t
        }

        $site = @{ boat_id = [long]$boatId; path = $a; target_path = $b; stop_mode = $stopMode; trips_planned = $trips }
        $msg = [FleetGuard]::CheckSite($site, [string]$boat.type)
        if ($msg -ne '') { throw $msg }

        $worker = [Fleet]::GetWorker([string]$boat.type)
        if ($null -ne $worker) {
            $msg = [string]$worker.Validate($site)
            if ($msg -ne '') { throw $msg }
        }

        $db = [SailorDb]::GetInstance()
        $db.Query("INSERT INTO fleet_site (boat_id, path, target_path, stop_mode, trips_planned, status, created_at) VALUES (@b, @p, @t, @m, @n, 'active', @c)", @{
            b = $boatId; p = $a; t = [Fleet]::Nz($b); m = $stopMode; n = [Fleet]::Nz($trips); c = [SailorDb]::Now()
        }) | Out-Null
        $sid = $db.Scalar("SELECT id FROM fleet_site WHERE boat_id = @b AND status = 'active'", @{ b = $boatId })
        if ($null -eq $sid) { throw 'Pose du chantier echouee (enregistrement impossible)' }

        $label = $a
        if ($b -ne '') { $label = "$a -> $b" }
        $this.AddEvent($boatId, 'info', "$($boat.name) : chantier pose sur $label")
        return [int]$sid
    }

    # --- encaissement ---
    [int] CashIn([int] $id) {
        $boat = $this.GetBoat($id)
        if ($null -eq $boat) { throw "Bateau introuvable : $id" }
        $h = [long]$boat.hold_value
        $f = [long]$boat.hold_files
        if ($h -le 0 -and $f -le 0) { return 0 }

        $db = [SailorDb]::GetInstance()
        # relatif : sans conflit avec un tick concurrent
        $db.Query('UPDATE fleet_boat SET hold_value = hold_value - @h, hold_files = hold_files - @f, updated_at = @u WHERE id = @i', @{
            h = $h; f = $f; u = [SailorDb]::Now(); i = $id
        }) | Out-Null

        $w = [Wallet]::GetInstance()
        $w.AddValue($h)
        $key = 'FishCount'
        if ([string]$boat.type -eq 'cargo') { $key = 'ParcelCount' }
        $cur = $w.GetMetadata($key)
        $n = [long]0
        if ($null -ne $cur) { $n = [long]$cur }
        $w.SetMetadata($key, $n + $f)
        return [int]$h
    }

    [int] CashInAll() {
        $total = 0
        foreach ($b in $this.GetBoats()) {
            if ([long]$b.hold_value -gt 0) { $total += $this.CashIn([int]$b.id) }
        }
        return $total
    }

    # --- machine a etats : ecriture bateau ---
    # $f : colonnes -> valeurs (cles internes, jamais saisies par l'utilisateur)
    [void] SetBoat([long] $id, [hashtable] $f) {
        if ($f.Count -eq 0) { return }
        $sets = [System.Collections.Generic.List[string]]::new()
        $p = @{ i = $id; u = [SailorDb]::Now() }
        foreach ($k in $f.Keys) {
            $sets.Add("$k = @p_$k")
            $v = $f[$k]
            if ($null -eq $v) { $v = [DBNull]::Value }
            $p["p_$k"] = $v
        }
        $sets.Add('updated_at = @u')
        [SailorDb]::GetInstance().Query("UPDATE fleet_boat SET $($sets -join ', ') WHERE id = @i", $p) | Out-Null
    }

    # trip -> cale (relatif), trip remis a 0
    [void] TripToHold([long] $id) {
        [SailorDb]::GetInstance().Query('UPDATE fleet_boat SET hold_value = hold_value + trip_value, hold_files = hold_files + trip_files, total_earned = total_earned + trip_value, trip_value = 0, trip_files = 0, updated_at = @u WHERE id = @i', @{
            u = [SailorDb]::Now(); i = $id
        }) | Out-Null
    }

    # depart : renseigne $f (destination, distance, etat)
    [void] Depart([hashtable] $f, [string] $from, [string] $dest, [string] $state, [string] $homePort) {
        $f.destination = $dest
        $f.distance_left = [DockMap]::PathDistance($from, $dest)
        $f.state = $state
    }

    [void] FinishSite([hashtable] $boat, [hashtable] $site) {
        $db = [SailorDb]::GetInstance()
        $db.Query("UPDATE fleet_site SET status = 'done', ended_at = @e WHERE id = @s", @{ e = [SailorDb]::Now(); s = [long]$site.id }) | Out-Null
        $row = @($db.Query("SELECT COUNT(*) AS n, COALESCE(SUM(value), 0) AS v FROM fleet_log WHERE site_id = @s AND action IN ('recycled', 'moved')", @{ s = [long]$site.id }))
        $n = 0
        $v = 0
        if ($row.Count -gt 0) { $n = [long]$row[0].n; $v = [long]$row[0].v }
        $leaf = Split-Path -Leaf ([string]$site.path)
        $this.AddEvent($boat.id, 'done', "$($boat.name) : chantier $leaf terminé — $n fichier(s), $v")
    }

    # Apres trips_done++ : renvoie $true si le chantier est termine (event emis)
    [bool] EndCheck([hashtable] $boat, [hashtable] $site, [long] $files) {
        $db = [SailorDb]::GetInstance()
        $db.Query('UPDATE fleet_site SET trips_done = trips_done + 1 WHERE id = @s', @{ s = [long]$site.id }) | Out-Null
        $done = [long]$site.trips_done + 1
        $end = $false
        if ([string]$site.stop_mode -eq 'trips') {
            if ($done -ge [long]$site.trips_planned) { $end = $true }
        }
        else {
            if (@(Get-ChildItem -LiteralPath ([string]$site.path) -File -ErrorAction SilentlyContinue).Count -eq 0) { $end = $true }
        }
        if ($end) {
            $this.FinishSite($boat, $site)
            return $true
        }
        if ($files -le 0) {
            $db.Query("UPDATE fleet_site SET status = 'done', ended_at = @e WHERE id = @s", @{ e = [SailorDb]::Now(); s = [long]$site.id }) | Out-Null
            $this.AddEvent($boat.id, 'warn', "$($boat.name) : Chantier arrêté : plus aucun fichier traitable")
            return $true
        }
        return $false
    }

    # Une transition pour un bateau (appelee dans InTx)
    [void] Step([hashtable] $b) {
        $id = [long]$b.id
        $type = [string]$b.type
        $state = [string]$b.state
        $site = $this.GetActiveSite([int]$id)
        $portP = [string]$b.home_port
        $f = @{}

        $worker = [Fleet]::GetWorker($type)
        if ($null -eq $worker -and ($null -ne $site -or $state -eq 'working' -or $state -eq 'unloading')) {
            throw "Aucun worker pour le type $type"
        }

        $a = ''
        $bb = ''
        if ($null -ne $site) {
            $a = [DockMap]::normalize([string]$site.path)
            $bb = [DockMap]::normalize([string]$site.target_path)
        }
        $isCargo = ($bb -ne '')

        foreach ($p in @($b.destination, $a, $bb)) {
            if (-not [string]::IsNullOrEmpty([string]$p)) {
                if (-not (Test-Path -LiteralPath ([string]$p) -PathType Container)) { throw "Dossier introuvable : $p" }
            }
        }

        switch ($state) {
            'idle' {
                if ($null -ne $site) { $this.Depart($f, [string]$b.location, $a, 'outbound', $portP) }
            }
            { $_ -eq 'outbound' -or $_ -eq 'inbound' } {
                $dl = [Math]::Max(0, [int]$b.distance_left - [int]$b.speed)
                if ($dl -gt 0) { $f.distance_left = $dl; break }
                $dest = [string]$b.destination
                $f.distance_left = 0
                $f.location = $dest
                $f.destination = $null
                if ($state -eq 'outbound') {
                    if ($null -eq $site) {
                        $this.Depart($f, $dest, $portP, 'inbound', $portP)
                    }
                    elseif ($isCargo -and $dest.Equals($bb, [StringComparison]::OrdinalIgnoreCase)) { $f.state = 'unloading' }
                    else { $f.state = 'working' }
                    break
                }
                # inbound arrive au port
                $files = [long]$b.trip_files
                $this.SetBoat($id, $f)
                $f = @{}
                $this.TripToHold($id)
                if ($null -ne $site -and -not $isCargo) {
                    if ($this.EndCheck($b, $site, $files)) { $f.state = 'idle' }
                    else { $this.Depart($f, $dest, $a, 'outbound', $portP) }
                }
                else { $f.state = 'idle' }
            }
            'working' {
                $m = [FleetGuard]::CheckSite($site, $type)
                if ($m -ne '') { throw $m }
                $r = $worker.Work($b, $site)
                $f.trip_value = [long]$b.trip_value + [long]$r.Value
                $f.trip_files = [long]$b.trip_files + [long]$r.Files
                if ($isCargo) {
                    $items = @($r.Payload | Where-Object { $_ })
                    $f.cargo_payload = (ConvertTo-Json -Compress -InputObject $items)
                    $this.Depart($f, [string]$b.location, $bb, 'outbound', $portP)
                }
                else {
                    $this.Depart($f, [string]$b.location, $portP, 'inbound', $portP)
                }
            }
            'unloading' {
                $m = [FleetGuard]::CheckSite($site, $type)
                if ($m -ne '') { throw $m }
                $r = $worker.Unload($b, $site)
                $f.cargo_payload = $null
                $f.trip_value = [long]$b.trip_value + [long]$r.Value
                $f.trip_files = [long]$b.trip_files + [long]$r.Files
                $this.SetBoat($id, $f)
                $f = @{}
                if ([long]$r.Collisions -gt 0) {
                    $this.AddEvent($id, 'warn', "$($b.name) : $($r.Collisions) collision(s) au déchargement")
                }
                $this.TripToHold($id)
                if ($this.EndCheck($b, $site, [long]$r.Files)) {
                    $this.Depart($f, [string]$b.location, $portP, 'inbound', $portP)
                }
                else {
                    $this.Depart($f, [string]$b.location, $a, 'outbound', $portP)
                }
            }
        }
        $this.SetBoat($id, $f)
    }

    [void] Tick() {
        $db = [SailorDb]::GetInstance()
        $key = 'fleet.tick_running'
        $cur = $db.GetMeta($key)
        if ($null -ne $cur) {
            $t = [datetime]::MinValue
            if ([datetime]::TryParse([string]$cur, [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$t)) {
                if (([datetime]::UtcNow - $t.ToUniversalTime()).TotalMinutes -lt 10) { return }
            }
        }
        $db.SetMeta($key, [SailorDb]::Now())
        try {
            $rows = @($db.Query("SELECT * FROM fleet_boat WHERE state <> 'idle' OR id IN (SELECT boat_id FROM fleet_site WHERE status = 'active') ORDER BY id"))
            foreach ($r in $rows) {
                $b = [Fleet]::ToHash($r)
                if ([string]$b.state -eq 'error') { continue }
                $self = $this
                $bc = $b
                try {
                    $db.InTx({ $self.Step($bc) }.GetNewClosure())
                }
                catch {
                    $msg = $_.Exception.Message
                    try {
                        $this.SetBoat([long]$b.id, @{ state = 'error'; last_error = $msg })
                        $this.AddEvent($b.id, 'error', "$($b.name) : $msg")
                    }
                    catch { Write-Warning "Fleet : erreur non enregistree ($($b.name)) : $($_.Exception.Message)" }
                }
            }

            # purge
            $db.Query('DELETE FROM fleet_event WHERE read = 1 AND id NOT IN (SELECT id FROM fleet_event ORDER BY id DESC LIMIT 500)') | Out-Null
            $db.Query('DELETE FROM fleet_log WHERE at < @c', @{ c = (Get-Date -AsUTC).AddDays(-90).ToString('o') }) | Out-Null
        }
        finally {
            $db.Query('DELETE FROM sailor_meta WHERE key = @k', @{ k = $key }) | Out-Null
        }
    }

    [void] Recall([int] $id) {
        $boat = $this.GetBoat($id)
        if ($null -eq $boat) { throw "Bateau introuvable : $id" }
        $site = $this.GetActiveSite($id)
        $db = [SailorDb]::GetInstance()
        if ($null -ne $site) {
            $db.Query("UPDATE fleet_site SET status = 'cancelled', ended_at = @e WHERE id = @s", @{ e = [SailorDb]::Now(); s = [long]$site.id }) | Out-Null
        }
        $f = @{ cargo_payload = $null }
        $portP = [string]$boat.home_port
        $loc = [string]$boat.location
        if ($loc.Equals($portP, [StringComparison]::OrdinalIgnoreCase) -and [string]::IsNullOrEmpty([string]$boat.destination)) {
            $f.state = 'idle'
            $f.distance_left = 0
            if ([long]$boat.trip_value -ne 0 -or [long]$boat.trip_files -ne 0) {
                $this.SetBoat([long]$id, $f)
                $this.TripToHold([long]$id)
                $this.AddEvent($id, 'info', "$($boat.name) : rappelé")
                return
            }
        }
        else {
            $this.Depart($f, $loc, $portP, 'inbound', $portP)
        }
        $this.SetBoat([long]$id, $f)
        $this.AddEvent($id, 'info', "$($boat.name) : rappelé")
    }

    [void] Restart([int] $id) {
        $boat = $this.GetBoat($id)
        if ($null -eq $boat) { throw "Bateau introuvable : $id" }
        if ([string]$boat.state -ne 'error') { throw "Le bateau n'est pas en erreur ($($boat.name))" }
        $site = $this.GetActiveSite($id)
        $f = @{ last_error = $null; cargo_payload = $null }
        $loc = [string]$boat.location
        if ($null -ne $site) {
            $this.Depart($f, $loc, [DockMap]::normalize([string]$site.path), 'outbound', [string]$boat.home_port)
        }
        else {
            $this.Depart($f, $loc, [string]$boat.home_port, 'inbound', [string]$boat.home_port)
        }
        $this.SetBoat([long]$id, $f)
        $this.AddEvent($id, 'info', "$($boat.name) : relancé")
    }
}
