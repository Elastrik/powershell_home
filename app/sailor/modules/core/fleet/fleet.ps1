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

        # depot git : le dossier ou un ancetre contient .git (respecte AllowedOverride)
        if (-not $overridden) {
            $cur = $p
            while (-not [string]::IsNullOrEmpty($cur)) {
                if (Test-Path -LiteralPath (Join-Path $cur '.git')) { return "Dossier interdit ($label) : depot git ($cur)" }
                $parent = [IO.Path]::GetDirectoryName($cur)
                if ([string]::IsNullOrEmpty($parent) -or $parent -eq $cur) { break }
                $cur = $parent
            }
        }
        return ''
    }

    # Controle de A d'un chantier ; '' si valide. Un dossier = un chantier non termine.
    static [string] CheckSite([hashtable] $site) {
        $a = [DockMap]::normalize([string]$site.path)
        if ($a -eq '') { return 'Dossier (A) requis' }
        $m = [FleetGuard]::CheckPath($a, 'A')
        if ($m -ne '') { return $m }

        $ex = [long]-1
        if ($site.ContainsKey('id') -and $null -ne $site.id) { $ex = [long]$site.id }
        $r = @([SailorDb]::GetInstance().Query("SELECT id FROM fleet_site WHERE status IN ('active','suspended') AND path = @p COLLATE NOCASE AND id <> @i", @{ p = $a; i = $ex }))
        if ($r.Count -gt 0) { return 'Dossier deja en chantier : affectez vos bateaux a ce chantier' }
        return ''
    }

    # Controle de la destination B d'un cargo affecte a $site ; '' si valide
    static [string] CheckTarget([hashtable] $site, [string] $target, [long] $boatId) {
        $b = [DockMap]::normalize($target)
        if ($b -eq '') { return 'Destination (B) requise pour un cargo' }
        $m = [FleetGuard]::CheckPath($b, 'B')
        if ($m -ne '') { return $m }
        $a = [DockMap]::normalize([string]$site.path)
        if ($a.Equals($b, [StringComparison]::OrdinalIgnoreCase)) { return 'A et B sont identiques' }
        if ([FleetGuard]::IsUnder($b, $a)) { return 'B est sous A' }
        if ([FleetGuard]::IsUnder($a, $b)) { return 'B est un ancetre de A' }

        $r = @([SailorDb]::GetInstance().Query("SELECT bt.name AS name FROM fleet_site s JOIN fleet_boat bt ON bt.site_id = s.id WHERE s.status IN ('active','suspended') AND s.path = @pb COLLATE NOCASE AND bt.site_target = @pa COLLATE NOCASE AND bt.id <> @b", @{ pa = $a; pb = $b; b = $boatId }))
        if ($r.Count -gt 0) { return "Route inverse deja active (bateau $($r[0].name))" }
        return ''
    }
}
# Items de flotte : catalogue par type de bateau, stock et possession par bateau.
class FleetItems {

    static [void] EnsureStock([int] $boatId, [string] $type) {
        [SailorDb]::GetInstance().Query('INSERT OR IGNORE INTO fleet_boat_item (boat_id, item_code, qty_available, qty_owned, spent) SELECT @b, code, seed_quantity, 0, 0 FROM fleet_item WHERE boat_type = @t', @{ b = $boatId; t = $type }) | Out-Null
    }

    static [hashtable[]] GetStock([int] $boatId) {
        $list = [System.Collections.Generic.List[hashtable]]::new()
        $sql = 'SELECT i.code, i.name, i.description, i.price, i.metadata, i.sort_order, s.qty_available, s.qty_owned, s.spent FROM fleet_boat_item s JOIN fleet_item i ON i.code = s.item_code WHERE s.boat_id = @b ORDER BY i.sort_order, i.name'
        foreach ($r in @([SailorDb]::GetInstance().Query($sql, @{ b = $boatId }))) {
            $h = [Fleet]::ToHash($r)
            $md = @{}
            if (-not [string]::IsNullOrEmpty([string]$h.metadata)) { $md = [hashtable]([SailorDb]::FromJson([string]$h.metadata)) }
            $h.Metadata = $md
            $list.Add($h)
        }
        return $list.ToArray()
    }

    static [hashtable] Effects([int] $boatId) {
        $eff = @{ FleetCapacity = 0; FleetSpeed = 0; FleetValueBonus = 0; FleetBreakReefs = 0 }
        $sql = 'SELECT i.metadata AS metadata, s.qty_owned AS qty FROM fleet_boat_item s JOIN fleet_item i ON i.code = s.item_code WHERE s.boat_id = @b AND s.qty_owned > 0'
        foreach ($r in @([SailorDb]::GetInstance().Query($sql, @{ b = $boatId }))) {
            $md = [hashtable]([SailorDb]::FromJson([string]$r.metadata))
            foreach ($k in $md.Keys) {
                $cur = 0
                if ($eff.ContainsKey($k)) { $cur = [long]$eff[$k] }
                $eff[$k] = $cur + [long]$md[$k] * [long]$r.qty
            }
        }
        return $eff
    }

    static [long] Spent([int] $boatId) {
        return [long][SailorDb]::GetInstance().Scalar('SELECT COALESCE(SUM(spent),0) FROM fleet_boat_item WHERE boat_id = @b', @{ b = $boatId })
    }

    static [hashtable] Buy([int] $boatId, [string] $code) {
        $db = [SailorDb]::GetInstance()
        $br = @($db.Query('SELECT type, name FROM fleet_boat WHERE id = @b', @{ b = $boatId }))
        if ($br.Count -eq 0) { throw "Bateau introuvable : $boatId" }
        $type = [string]$br[0].type
        $boatName = [string]$br[0].name

        $ir = @($db.Query('SELECT i.code, i.name, i.price, i.boat_type, s.qty_available FROM fleet_item i JOIN fleet_boat_item s ON s.item_code = i.code AND s.boat_id = @b WHERE i.code = @c', @{ b = $boatId; c = $code }))
        if ($ir.Count -eq 0) { throw "Item introuvable : $code" }
        $item = [Fleet]::ToHash($ir[0])
        if ([string]$item.boat_type -ne $type) { throw "Item réservé aux bateaux $($item.boat_type)" }
        if ([long]$item.qty_available -lt 1) { throw "Stock épuisé : $($item.name)" }

        $price = [long]$item.price
        $w = [Wallet]::GetInstance()
        if ([long]$w.valeur -lt $price) { throw "Solde insuffisant : $price $($w.devise) requis (solde $($w.valeur) $($w.devise))" }

        Invoke-EconomyLinked -Store $db -Amount (-$price) -Label 'Achat' -Body {
            $db.Query('UPDATE fleet_boat_item SET qty_available = qty_available - 1, qty_owned = qty_owned + 1, spent = spent + @p WHERE boat_id = @b AND item_code = @c AND qty_available > 0', @{ p = $price; b = $boatId; c = $code }) | Out-Null
            if ([int]$db.Scalar('SELECT changes()') -lt 1) { throw "Stock épuisé : $($item.name)" }
        }.GetNewClosure()
        [Fleet]::GetInstance().AddEvent($boatId, 'info', "${boatName} : $($item.name) acheté pour $price")
        return @{ code = [string]$item.code; name = [string]$item.name; price = $price }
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
    [hashtable] $remCache = @{}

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
    # '' si le dossier n'est pas en chantier (actif ou suspendu), sinon noms des bateaux affectes ('chantier' si aucun)
    static [string] IsSite([string] $path) {
        $n = [DockMap]::normalize($path)
        if ($n -eq '') { return '' }
        $db = [SailorDb]::GetInstance()
        $s = @($db.Query("SELECT id FROM fleet_site WHERE status IN ('active','suspended') AND path = @p COLLATE NOCASE", @{ p = $n }))
        if ($s.Count -eq 0) { return '' }
        $names = @($db.Query('SELECT name FROM fleet_boat WHERE site_id = @s ORDER BY id', @{ s = [long]$s[0].id }) | ForEach-Object { [string]$_.name })
        if ($names.Count -eq 0) { return 'chantier' }
        return ($names -join ', ')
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
    # core requis (app.json) mais non bloquant : sans lui la flotte n'avance qu'à la main
    static [bool] HasScheduler() {
        return [bool](Get-Command Add-SchedulerJob -ErrorAction SilentlyContinue)
    }

    # comment obtenir le core scheduler quand il manque
    static [string] SchedulerHint() {
        if (Get-Command Enable-AppsApp -ErrorAction SilentlyContinue) {
            return 'lancer « Enable-AppsApp -Name sailor » puis redémarrer le terminal'
        }
        return 'ajouter « scheduler » à core.txt (après menu et database) puis redémarrer le terminal'
    }

    # $true si sailor a été désactivée pendant la session : son job ne doit pas être recréé
    static [bool] IsRetired() {
        if (-not (Get-Command Get-AppsCatalog -ErrorAction SilentlyContinue)) { return $false }
        return [bool](Get-AppsCatalog | Where-Object { $_.Name -eq 'sailor' -and -not $_.Enabled })
    }

    static [void] EnsureJob() {
        if (-not [Fleet]::HasScheduler() -or [Fleet]::IsRetired()) { return }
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
    # Stats effectives en memoire (jamais persistees) : base + items
    [void] ApplyItems([hashtable] $boat) {
        $e = [FleetItems]::Effects([int]$boat.id)
        $boat.base_capacity = [int]$boat.capacity
        $boat.base_speed = [int]$boat.speed
        $boat.capacity = [int]$boat.base_capacity + [int]$e.FleetCapacity
        $boat.speed = [int]$boat.base_speed + [int]$e.FleetSpeed
        $boat.value_bonus = [int]$e.FleetValueBonus
        $boat.can_break_reefs = ([long]$e.FleetBreakReefs -gt 0)
    }

    static [long] WithBonus([long] $value, [int] $bonus) {
        return [long][Math]::Round($value * (100 + $bonus) / 100)
    }

    [int] SellPrice([int] $id) {
        $boat = $this.GetBoat($id)
        if ($null -eq $boat) { throw "Bateau introuvable : $id" }
        return [int][Math]::Floor(([long]$boat.purchase_price + [FleetItems]::Spent($id)) / 2)
    }

    [hashtable[]] GetBoats() {
        $list = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($r in @([SailorDb]::GetInstance().Query('SELECT * FROM fleet_boat ORDER BY id'))) {
            $h = [Fleet]::ToHash($r)
            $this.ApplyItems($h)
            $list.Add($h)
        }
        return $list.ToArray()
    }

    [hashtable] GetBoat([int] $id) {
        $r = @([SailorDb]::GetInstance().Query('SELECT * FROM fleet_boat WHERE id = @i', @{ i = $id }))
        if ($r.Count -eq 0) { return $null }
        $h = [Fleet]::ToHash($r[0])
        $this.ApplyItems($h)
        return $h
    }

    # --- chantiers : lecture ---
    [hashtable] GetSite([int] $siteId) {
        $r = @([SailorDb]::GetInstance().Query('SELECT * FROM fleet_site WHERE id = @s', @{ s = $siteId }))
        if ($r.Count -eq 0) { return $null }
        return [Fleet]::ToHash($r[0])
    }

    # chantiers actifs puis suspendus
    [hashtable[]] GetSites() {
        $list = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($r in @([SailorDb]::GetInstance().Query("SELECT * FROM fleet_site WHERE status IN ('active','suspended') ORDER BY CASE status WHEN 'active' THEN 0 ELSE 1 END, id"))) {
            $list.Add([Fleet]::ToHash($r))
        }
        return $list.ToArray()
    }

    [hashtable[]] GetSiteBoats([int] $siteId) {
        $list = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($r in @([SailorDb]::GetInstance().Query('SELECT * FROM fleet_boat WHERE site_id = @s ORDER BY id', @{ s = $siteId }))) {
            $h = [Fleet]::ToHash($r)
            $this.ApplyItems($h)
            $list.Add($h)
        }
        return $list.ToArray()
    }

    [hashtable[]] GetFreeBoats() {
        $list = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($r in @([SailorDb]::GetInstance().Query('SELECT * FROM fleet_boat WHERE site_id IS NULL ORDER BY id'))) {
            $h = [Fleet]::ToHash($r)
            $this.ApplyItems($h)
            $list.Add($h)
        }
        return $list.ToArray()
    }

    # chantier du bateau, quel que soit son statut
    [hashtable] GetBoatSite([int] $boatId) {
        $r = @([SailorDb]::GetInstance().Query('SELECT s.* FROM fleet_site s JOIN fleet_boat b ON b.site_id = s.id WHERE b.id = @b', @{ b = $boatId }))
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

    # --- achat / vente ---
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

        $now = [SailorDb]::Now()
        $new = @{}
        Invoke-EconomyLinked -Store $db -Amount (-[long]$price) -Label 'Achat' -Body {
            $db.Query("INSERT INTO fleet_boat (name, type, level, capacity, speed, home_port, location, state, purchase_price, created_at, updated_at) VALUES (@n, @t, 1, @c, @s, @h, @h, 'idle', @p, @now, @now)", @{
                n = $name; t = $type; c = $cap; s = $spd; h = $port; p = $price; now = $now
            }) | Out-Null
            $id = $db.Scalar('SELECT id FROM fleet_boat WHERE name = @n', @{ n = $name })
            if ($null -eq $id) { throw "Achat echoue : bateau non enregistre" }
            $new.id = [int]$id
            [FleetItems]::EnsureStock($new.id, $type)
        }.GetNewClosure()

        $boat = [Fleet]::ToHash(@($db.Query('SELECT * FROM fleet_boat WHERE id = @i', @{ i = $new.id }))[0])
        $this.AddEvent($boat.id, 'info', "Bateau acheté : $name ($type) pour $price")
        [Fleet]::EnsureJob()
        return $boat
    }

    [int] Sell([int] $id) {
        $boat = $this.GetBoat($id)
        if ($null -eq $boat) { throw "Bateau introuvable : $id" }
        if ([string]$boat.state -ne 'idle') { throw "Vente impossible : le bateau n'est pas en attente ($($boat.name))" }
        if ($null -ne $boat.site_id) { throw "Vente impossible : retirez d'abord $($boat.name) de son chantier" }

        $amount = $this.SellPrice($id)
        $db = [SailorDb]::GetInstance()
        Invoke-EconomyLinked -Store $db -Amount ([long]$amount) -Label 'Vente' -Body {
            $db.Query('DELETE FROM fleet_boat_item WHERE boat_id = @b', @{ b = $id }) | Out-Null
            $db.Query('DELETE FROM fleet_boat WHERE id = @b', @{ b = $id }) | Out-Null
        }.GetNewClosure()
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

    # --- chantiers ---
    [int] CreateSite([string] $path, [bool] $recursive, [bool] $breakReefs) {
        $a = [DockMap]::normalize($path)
        $msg = [FleetGuard]::CheckSite(@{ path = $a })
        if ($msg -ne '') { throw $msg }

        if ($breakReefs) {
            $can = $false
            foreach ($bt in $this.GetBoats()) {
                if ([bool]$bt.can_break_reefs) { $can = $true; break }
            }
            if (-not $can) { throw 'Il vous faut un Briseroc (marchand du bateau).' }
        }

        $rec = 0
        if ($recursive) { $rec = 1 }
        $brk = 0
        if ($breakReefs) { $brk = 1 }
        $db = [SailorDb]::GetInstance()
        $db.Query("INSERT INTO fleet_site (path, recursive, break_reefs, status, created_at) VALUES (@p, @r, @k, 'active', @c)", @{
            p = $a; r = $rec; k = $brk; c = [SailorDb]::Now()
        }) | Out-Null
        $sid = $db.Scalar("SELECT id FROM fleet_site WHERE path = @p COLLATE NOCASE AND status IN ('active','suspended')", @{ p = $a })
        if ($null -eq $sid) { throw 'Pose du chantier echouee (enregistrement impossible)' }

        $label = $a
        if ($recursive) { $label += ' (sous-dossiers)' }
        if ($breakReefs) { $label += ' (recifs)' }
        $this.AddEvent($null, 'info', "Chantier pose sur $label")
        return [int]$sid
    }

    # Affecte un bateau libre a un chantier ; $target = B (cargo uniquement)
    [void] AssignBoat([int] $siteId, [int] $boatId, [string] $target) {
        $site = $this.GetSite($siteId)
        if ($null -eq $site -or [string]$site.status -eq 'done') { throw "Chantier introuvable : $siteId" }
        $boat = $this.GetBoat($boatId)
        if ($null -eq $boat) { throw "Bateau introuvable : $boatId" }
        if ($null -ne $boat.site_id) { throw "$($boat.name) est deja affecte a un chantier" }
        if ([string]$boat.state -eq 'error') { throw "$($boat.name) est en erreur : relancez-le d'abord" }

        $b = $null
        if ([string]$boat.type -eq 'cargo') {
            $b = [DockMap]::normalize($target)
            $msg = [FleetGuard]::CheckTarget($site, $b, [long]$boatId)
            if ($msg -ne '') { throw $msg }
        }

        $this.SetBoat([long]$boatId, @{ site_id = [long]$siteId; site_target = $b })
        $label = Split-Path -Leaf ([string]$site.path)
        if ($null -ne $b) { $label += " -> $b" }
        $this.AddEvent($boatId, 'info', "$($boat.name) : affecte au chantier $label")
        [Fleet]::EnsureJob()
    }

    [void] UnassignBoat([int] $id) { $this.Recall($id) }

    # Renvoie un bateau au port sans toucher a son affectation (suspension)
    [void] SendHome([hashtable] $boat) {
        if ([string]$boat.state -eq 'error') { return }
        $portP = [string]$boat.home_port
        $loc = [string]$boat.location
        if ([string]$boat.state -eq 'idle' -and $loc.Equals($portP, [StringComparison]::OrdinalIgnoreCase) -and [string]::IsNullOrEmpty([string]$boat.destination)) { return }
        $f = @{ cargo_payload = $null }
        $this.Depart($f, $loc, $portP, 'inbound', $portP)
        $this.SetBoat([long]$boat.id, $f)
    }

    [void] SuspendSite([int] $siteId) {
        $site = $this.GetSite($siteId)
        if ($null -eq $site -or [string]$site.status -ne 'active') { throw "Chantier non actif : $siteId" }
        [SailorDb]::GetInstance().Query("UPDATE fleet_site SET status = 'suspended' WHERE id = @s", @{ s = $siteId }) | Out-Null
        foreach ($b in $this.GetSiteBoats($siteId)) { $this.SendHome($b) }
        $this.AddEvent($null, 'info', "Chantier $(Split-Path -Leaf ([string]$site.path)) suspendu")
    }

    [void] ResumeSite([int] $siteId) {
        $site = $this.GetSite($siteId)
        if ($null -eq $site -or [string]$site.status -ne 'suspended') { throw "Chantier non suspendu : $siteId" }
        [SailorDb]::GetInstance().Query("UPDATE fleet_site SET status = 'active' WHERE id = @s", @{ s = $siteId }) | Out-Null
        [Fleet]::EnsureJob()
        $this.AddEvent($null, 'info', "Chantier $(Split-Path -Leaf ([string]$site.path)) repris")
    }

    # Fin manuelle : bateaux retires et rappeles au port
    [void] EndSite([int] $siteId) {
        $site = $this.GetSite($siteId)
        if ($null -eq $site -or [string]$site.status -eq 'done') { throw "Chantier introuvable : $siteId" }
        $db = [SailorDb]::GetInstance()
        $db.Query("UPDATE fleet_site SET status = 'done', ended_at = @e WHERE id = @s", @{ e = [SailorDb]::Now(); s = $siteId }) | Out-Null
        foreach ($b in $this.GetSiteBoats($siteId)) { $this.Recall([int]$b.id) }

        $row = @($db.Query("SELECT COALESCE(SUM(CASE WHEN action IN ('recycled','moved') THEN 1 ELSE 0 END), 0) AS n, COALESCE(SUM(CASE WHEN action = 'reef' THEN 1 ELSE 0 END), 0) AS r, COALESCE(SUM(CASE WHEN action IN ('recycled','moved','reef') THEN value ELSE 0 END), 0) AS v FROM fleet_log WHERE site_id = @s", @{ s = $siteId }))
        $n = 0
        $r = 0
        $v = 0
        if ($row.Count -gt 0) { $n = [long]$row[0].n; $r = [long]$row[0].r; $v = [long]$row[0].v }
        $txt = "$n fichier(s)"
        if ($r -gt 0) { $txt += ", $r recif(s)" }
        $this.AddEvent($null, 'done', "Chantier $(Split-Path -Leaf ([string]$site.path)) termine — $txt, $v$([Wallet]::GetInstance().devise)")
    }

    # --- encaissement ---
    # encaisse le solde d'un chantier (fleet_site.balance) dans le Wallet
    [int] CashIn([int] $siteId) {
        $site = $this.GetSite($siteId)
        if ($null -eq $site) { throw "Chantier introuvable : $siteId" }
        $h = [long]$site.balance
        if ($h -le 0) { return 0 }

        # relatif : sans conflit avec un tick concurrent
        $db = [SailorDb]::GetInstance()
        Invoke-EconomyLinked -Store $db -Amount $h -Label 'Encaissement' -Body {
            $db.Query('UPDATE fleet_site SET balance = balance - @h WHERE id = @s', @{ h = $h; s = $siteId }) | Out-Null
        }.GetNewClosure()
        return [int]$h
    }

    # tous les chantiers, quel que soit leur statut
    [int] CashInAll() {
        $total = 0
        foreach ($r in @([SailorDb]::GetInstance().Query('SELECT id FROM fleet_site WHERE balance > 0'))) {
            $total += $this.CashIn([int]$r.id)
        }
        return $total
    }

    # solde cumule des chantiers (tous statuts)
    [long] TotalBalance() {
        $v = [SailorDb]::GetInstance().Scalar('SELECT COALESCE(SUM(balance),0) FROM fleet_site')
        if ($null -eq $v) { return 0 }
        return [long]$v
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

    # trip -> solde du chantier du bateau (relatif), trip remis a 0
    # sans chantier : le voyage reste en cours (rien n'est perdu)
    [void] TripToSite([long] $id) {
        $db = [SailorDb]::GetInstance()
        $r = @($db.Query('SELECT site_id FROM fleet_boat WHERE id = @i', @{ i = $id }))
        if ($r.Count -eq 0 -or $null -eq $r[0].site_id -or $r[0].site_id -is [DBNull]) { return }
        $db.Query('UPDATE fleet_site SET balance = balance + (SELECT trip_value FROM fleet_boat WHERE id = @i), files_total = files_total + (SELECT trip_files FROM fleet_boat WHERE id = @i), value_total = value_total + (SELECT trip_value FROM fleet_boat WHERE id = @i) WHERE id = @s', @{ i = $id; s = [long]$r[0].site_id }) | Out-Null
        $db.Query('UPDATE fleet_boat SET total_earned = total_earned + trip_value, trip_value = 0, trip_files = 0, updated_at = @u WHERE id = @i', @{
            u = [SailorDb]::Now(); i = $id
        }) | Out-Null
    }

    # depart : renseigne $f (destination, distance, etat)
    [void] Depart([hashtable] $f, [string] $from, [string] $dest, [string] $state, [string] $homePort) {
        $f.destination = $dest
        $f.distance_left = [DockMap]::PathDistance($from, $dest)
        $f.state = $state
    }

    # Reste a faire du chantier (cache par chantier, invalide apres Work/Unload)
    [int] SiteRemaining([hashtable] $boat, [hashtable] $site) {
        $k = [string]$site.id
        if ($this.remCache.ContainsKey($k)) { return [int]$this.remCache[$k] }
        $n = [int][Fleet]::GetWorker([string]$boat.type).Remaining($site)
        $this.remCache[$k] = $n
        return $n
    }

    # Une transition pour un bateau (appelee dans InTx)
    [void] Step([hashtable] $b) {
        $this.ApplyItems($b)
        $id = [long]$b.id
        $type = [string]$b.type
        $state = [string]$b.state
        $portP = [string]$b.home_port
        $f = @{}

        $site = $this.GetBoatSite([int]$id)
        if ($null -ne $site -and [string]$site.status -ne 'active') { $site = $null }
        $isCargo = ($type -eq 'cargo')

        $worker = [Fleet]::GetWorker($type)
        if ($null -eq $worker -and ($null -ne $site -or $state -eq 'working' -or $state -eq 'unloading')) {
            throw "Aucun worker pour le type $type"
        }

        $a = ''
        $bb = ''
        if ($null -ne $site) {
            $a = [DockMap]::normalize([string]$site.path)
            if ($isCargo) { $bb = [DockMap]::normalize([string]$b.site_target) }
        }
        $leaf = ''
        if ($a -ne '') { $leaf = Split-Path -Leaf $a }

        foreach ($p in @($b.destination, $a, $bb)) {
            if (-not [string]::IsNullOrEmpty([string]$p)) {
                if (-not (Test-Path -LiteralPath ([string]$p) -PathType Container)) { throw "Dossier introuvable : $p" }
            }
        }

        # chantier suspendu, termine ou bateau retire : plus de travail, retour au port
        if ($null -eq $site -and ($state -eq 'working' -or $state -eq 'unloading')) {
            $f.cargo_payload = $null
            $this.Depart($f, [string]$b.location, $portP, 'inbound', $portP)
            $this.SetBoat($id, $f)
            return
        }

        switch ($state) {
            'idle' {
                if ($null -ne $site -and $this.SiteRemaining($b, $site) -gt 0) { $this.Depart($f, [string]$b.location, $a, 'outbound', $portP) }
            }
            { $_ -eq 'outbound' -or $_ -eq 'inbound' } {
                $dl = [Math]::Max(0, [int]$b.distance_left - [int]$b.speed)
                if ($dl -gt 0) { $f.distance_left = $dl; break }
                $dest = [string]$b.destination
                $f.distance_left = 0
                $f.location = $dest
                $f.destination = $null
                if ($state -eq 'outbound') {
                    if ($null -eq $site) { $this.Depart($f, $dest, $portP, 'inbound', $portP) }
                    elseif ($isCargo -and $dest.Equals($bb, [StringComparison]::OrdinalIgnoreCase)) { $f.state = 'unloading' }
                    elseif ($dest.Equals($a, [StringComparison]::OrdinalIgnoreCase)) { $f.state = 'working' }
                    else { $this.Depart($f, $dest, $portP, 'inbound', $portP) }
                    break
                }
                # inbound arrive au port
                $files = [long]$b.trip_files
                $this.SetBoat($id, $f)
                $f = @{}
                $this.TripToSite($id)
                if ($null -ne $site) {
                    if (-not $isCargo -and $files -gt 0) {
                        [SailorDb]::GetInstance().Query('UPDATE fleet_site SET trips_done = trips_done + 1 WHERE id = @s', @{ s = [long]$site.id }) | Out-Null
                    }
                    if ($this.SiteRemaining($b, $site) -gt 0) { $this.Depart($f, $dest, $a, 'outbound', $portP) }
                    else {
                        $f.state = 'idle'
                        if (-not $isCargo) { $this.AddEvent($id, 'info', "$($b.name) : chantier $leaf vide, retour au port") }
                    }
                }
                else { $f.state = 'idle' }
            }
            'working' {
                $m = [FleetGuard]::CheckSite($site)
                if ($m -ne '') { throw $m }
                if ($isCargo) {
                    $m = [FleetGuard]::CheckTarget($site, $bb, $id)
                    if ($m -ne '') { throw $m }
                }
                $r = $worker.Work($b, $site)
                $this.remCache.Remove([string]$site.id)
                $f.trip_value = [long]$b.trip_value + [Fleet]::WithBonus([long]$r.Value, [int]$b.value_bonus)
                $f.trip_files = [long]$b.trip_files + [long]$r.Files
                if ($isCargo) {
                    $items = @($r.Payload | Where-Object { $_ })
                    if ($items.Count -gt 0) {
                        $f.cargo_payload = (ConvertTo-Json -Compress -InputObject $items)
                        $this.Depart($f, [string]$b.location, $bb, 'outbound', $portP)
                    }
                    else {
                        $f.cargo_payload = $null
                        $this.Depart($f, [string]$b.location, $portP, 'inbound', $portP)
                        if ($this.SiteRemaining($b, $site) -le 0) { $this.AddEvent($id, 'info', "$($b.name) : chantier $leaf vide, retour au port") }
                    }
                }
                else {
                    $this.Depart($f, [string]$b.location, $portP, 'inbound', $portP)
                }
            }
            'unloading' {
                $m = [FleetGuard]::CheckSite($site)
                if ($m -ne '') { throw $m }
                $m = [FleetGuard]::CheckTarget($site, $bb, $id)
                if ($m -ne '') { throw $m }
                $r = $worker.Unload($b, $site)
                $this.remCache.Remove([string]$site.id)
                $f.cargo_payload = $null
                $f.trip_value = [long]$b.trip_value + [Fleet]::WithBonus([long]$r.Value, [int]$b.value_bonus)
                $f.trip_files = [long]$b.trip_files + [long]$r.Files
                $this.SetBoat($id, $f)
                $f = @{}
                if ([long]$r.Renamed -gt 0) {
                    $this.AddEvent($id, 'info', "$($b.name) : $($r.Renamed) fichier(s) renomme(s) au dechargement")
                }
                $this.TripToSite($id)
                [SailorDb]::GetInstance().Query('UPDATE fleet_site SET trips_done = trips_done + 1 WHERE id = @s', @{ s = [long]$site.id }) | Out-Null
                if ($this.SiteRemaining($b, $site) -gt 0) {
                    $this.Depart($f, [string]$b.location, $a, 'outbound', $portP)
                }
                else {
                    $this.Depart($f, [string]$b.location, $portP, 'inbound', $portP)
                    $this.AddEvent($id, 'info', "$($b.name) : chantier $leaf vide, retour au port")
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
        $this.remCache = @{}
        try {
            $rows = @($db.Query("SELECT * FROM fleet_boat WHERE state <> 'idle' OR site_id IN (SELECT id FROM fleet_site WHERE status = 'active') ORDER BY id"))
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

    # Retire le bateau de son chantier (le chantier continue) et le rappelle au port
    [void] Recall([int] $id) {
        $boat = $this.GetBoat($id)
        if ($null -eq $boat) { throw "Bateau introuvable : $id" }
        # le voyage en cours est credite au chantier avant le retrait
        $this.TripToSite([long]$id)
        $f = @{ cargo_payload = $null; site_id = $null; site_target = $null }
        $portP = [string]$boat.home_port
        $loc = [string]$boat.location
        if ($loc.Equals($portP, [StringComparison]::OrdinalIgnoreCase) -and [string]::IsNullOrEmpty([string]$boat.destination)) {
            $f.state = 'idle'
            $f.distance_left = 0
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
        $site = $this.GetBoatSite($id)
        $f = @{ last_error = $null; cargo_payload = $null }
        $loc = [string]$boat.location
        if ($null -ne $site -and [string]$site.status -eq 'active') {
            $this.Depart($f, $loc, [DockMap]::normalize([string]$site.path), 'outbound', [string]$boat.home_port)
        }
        else {
            $this.Depart($f, $loc, [string]$boat.home_port, 'inbound', [string]$boat.home_port)
        }
        $this.SetBoat([long]$id, $f)
        $this.AddEvent($id, 'info', "$($boat.name) : relancé")
    }
}
