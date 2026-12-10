# Acces aux donnees d'un run (run, run_player, run_floor, run_monster, run_door, run_log)
class RunStore {

    static [object] First([string] $sql, [hashtable] $p) {
        return ([DungeDb]::GetInstance().Query($sql, $p) | Select-Object -First 1)
    }

    static [object] ActiveRun() {
        return [RunStore]::First("SELECT * FROM run WHERE status='active'", @{})
    }

    static [object] Run([long] $id) {
        return [RunStore]::First('SELECT * FROM run WHERE id=@id', @{ id = $id })
    }

    # $column vient toujours du code, jamais d'une saisie
    static [void] SetRun([long] $id, [string] $column, [object] $value) {
        if ($null -eq $value) { $value = [DBNull]::Value }
        [DungeDb]::GetInstance().Query("UPDATE run SET $column=@v WHERE id=@id", @{ id = $id; v = $value }) | Out-Null
    }

    static [Player] LoadPlayer([long] $runId) {
        $row = [RunStore]::First('SELECT * FROM run_player WHERE run_id=@r', @{ r = $runId })
        $player = [Player]::new()
        $player.Name = 'Vous'
        $player.LoadRow($row)
        $player.Octets = [int]$row.octets
        if ($row.class_key -isnot [DBNull]) { $player.ClassKey = [string]$row.class_key }
        $player.Equipment = @([RunInventory]::new($runId).Equipped().Values)
        return $player
    }

    static [void] SavePlayer([long] $runId, [Player] $player) {
        [DungeDb]::GetInstance().Query('UPDATE run_player SET hp=@hp, hp_max=@max, octets=@o, statuses=@s WHERE run_id=@r',
            @{ r = $runId; hp = $player.Hp; max = $player.HpMax; o = $player.Octets; s = [DungeDb]::ToJson($player.Statuses) }) | Out-Null
    }

    static [object] Floor([long] $id) {
        return [RunStore]::First('SELECT * FROM run_floor WHERE id=@id', @{ id = $id })
    }

    static [object] FloorByPath([long] $runId, [string] $path) {
        return [RunStore]::First('SELECT * FROM run_floor WHERE run_id=@r AND path=@p', @{ r = $runId; p = $path })
    }

    static [long] AddFloor([long] $runId, [string] $path, [object] $parentId, [int] $depth, [bool] $boss) {
        if ($null -eq $parentId) { $parentId = [DBNull]::Value }
        return [DungeDb]::GetInstance().Insert('INSERT INTO run_floor (run_id,path,parent_floor_id,depth,is_boss,entered_at) VALUES (@r,@p,@parent,@d,@b,@at)',
            @{ r = $runId; p = $path; parent = $parentId; d = $depth; b = [int]$boss; at = [DungeDb]::Now() })
    }

    static [object] Monster([long] $id) {
        return [RunStore]::First('SELECT * FROM run_monster WHERE id=@id', @{ id = $id })
    }

    static [long] AddMonster([long] $floorId, [int] $page, [hashtable] $m) {
        return [DungeDb]::GetInstance().Insert('INSERT INTO run_monster (floor_id,kind,source_name,type_key,page,level,hp,hp_max,atk,def,crit,dodge,spd,reward_octets) VALUES (@f,@kind,@name,@type,@page,@level,@hp,@max,@atk,@def,@crit,@dodge,@spd,@reward)',
            @{ f = $floorId; kind = $m.kind; name = $m.source_name; type = $m.type_key; page = $page; level = $m.level; hp = $m.hp; max = $m.hp_max
                atk = $m.atk; def = $m.def; crit = $m.crit; dodge = $m.dodge; spd = $m.spd; reward = $m.reward_octets
            })
    }

    # monstres de la page courante (les gardiens ne bloquent pas les sorties)
    static [object[]] PageMonsters([long] $floorId, [int] $page) {
        return @([DungeDb]::GetInstance().Query("SELECT * FROM run_monster WHERE floor_id=@f AND page=@p AND kind <> 'guardian' ORDER BY id", @{ f = $floorId; p = $page }))
    }

    static [int] AliveCount([long] $floorId, [int] $page) {
        return [int][DungeDb]::GetInstance().Scalar("SELECT COUNT(*) FROM run_monster WHERE floor_id=@f AND page=@p AND kind <> 'guardian' AND status='alive'", @{ f = $floorId; p = $page })
    }

    static [string[]] GeneratedFiles([long] $floorId) {
        return @([DungeDb]::GetInstance().Query("SELECT source_name FROM run_monster WHERE floor_id=@f AND kind IN ('file','elite')", @{ f = $floorId }) | ForEach-Object { [string]$_.source_name })
    }

    static [object] Door([long] $floorId, [string] $name) {
        return [RunStore]::First('SELECT * FROM run_door WHERE floor_id=@f AND name=@n', @{ f = $floorId; n = $name })
    }

    static [void] SetDoor([long] $doorId, [string] $state) {
        [DungeDb]::GetInstance().Query('UPDATE run_door SET state=@s WHERE id=@id', @{ id = $doorId; s = $state }) | Out-Null
    }

    static [void] Log([long] $runId, [object] $floorId, [string] $kind, [string] $message, [object] $payload) {
        $json = if ($null -eq $payload) { [DBNull]::Value } else { [DungeDb]::ToJson($payload) }
        if ($null -eq $floorId) { $floorId = [DBNull]::Value }
        [DungeDb]::GetInstance().Query('INSERT INTO run_log (run_id,floor_id,kind,message,payload,created_at) VALUES (@r,@f,@k,@m,@p,@at)',
            @{ r = $runId; f = $floorId; k = $kind; m = $message; p = $json; at = [DungeDb]::Now() }) | Out-Null
    }

    # dernieres lignes du combat contre ce monstre, dans l'ordre
    static [string[]] CombatLog([long] $runId, [long] $monsterId, [int] $count) {
        $rows = @([DungeDb]::GetInstance().Query('SELECT message FROM run_log WHERE run_id=@r AND kind=''combat'' AND payload=@p ORDER BY id DESC LIMIT @n',
                @{ r = $runId; p = [DungeDb]::ToJson(@{ monster = $monsterId }); n = $count }))
        [array]::Reverse($rows)
        return @($rows | ForEach-Object { [string]$_.message })
    }
}

# Orchestration d'un run. Chaque action est persistee dans une transaction ;
# les gains en ¥ sont credites au wallet en fin de transaction (compenses si le COMMIT echoue).
class DungeRun {
    [long] $Id
    [System.Collections.Generic.List[hashtable]] $Messages = [System.Collections.Generic.List[hashtable]]::new()
    hidden [DungeRng] $rng
    hidden [long] $pendingYen = 0

    DungeRun([long] $id) {
        $this.Id = $id
    }

    static [DungeRun] Active() {
        $row = [RunStore]::ActiveRun()
        if ($null -eq $row) { return $null }
        $global:dunge_run = [DungeRun]::new([long]$row.id)
        return $global:dunge_run
    }

    # $null si le dossier de depart est illisible
    static [DungeRun] Create([string] $startDir) {
        if (-not [FloorScanner]::IsReadable($startDir)) { return $null }
        $base = ConvertFrom-Json -InputObject ([DungeSettings]::Get('player_base')) -AsHashtable
        $bag = [Bag]::GetInstance()
        $seedText = [DungeSettings]::Get('seed')
        $start = @{
            dir     = $startDir
            seed    = $(if ($seedText) { [int]$seedText } else { Get-Random -Minimum 1 -Maximum ([int]::MaxValue) })
            hp      = [int]$base['hp'] + $bag.GetModifier('DungeHpBonus')
            atk     = [int]$base['atk'] + $bag.GetModifier('DungeAtkBonus')
            def     = [int]$base['def']
            crit    = [int]$base['crit']
            dodge   = [int]$base['dodge']
            spd     = [int]$base['spd']
            octets  = $bag.GetModifier('DungeStartOctets')
            potions = $bag.GetModifier('DungeStartPotion')
            key     = $bag.HasFlag('DungeSkeletonKey')
            rerolls = $bag.GetModifier('DungeClassReroll')
        }

        $holder = @{}
        [DungeDb]::GetInstance().InTx({
                $d = [DungeDb]::GetInstance()
                $d.Query("UPDATE run SET status='abandoned', ended_at=@at WHERE status='active'", @{ at = [DungeDb]::Now() }) | Out-Null
                $runId = $d.Insert("INSERT INTO run (seed,start_dir,floors_target,status,started_at) VALUES (@s,@dir,@n,'active',@at)",
                    @{ s = $start.seed; dir = $start.dir; n = [DungeSettings]::Int('floors_target'); at = [DungeDb]::Now() })
                $d.Query('INSERT INTO run_player (run_id,hp,hp_max,atk,def,crit,dodge,spd,octets) VALUES (@r,@hp,@hp,@atk,@def,@crit,@dodge,@spd,@o)',
                    @{ r = $runId; hp = $start.hp; atk = $start.atk; def = $start.def; crit = $start.crit; dodge = $start.dodge; spd = $start.spd; o = $start.octets }) | Out-Null
                $inventory = [RunInventory]::new($runId)
                if ($start.potions -gt 0) { $inventory.Add('potion', $start.potions) }
                if ($start.key) { $inventory.Add('skeleton_key', 1) }
                $run = [DungeRun]::new($runId)
                # GetNewClosure ne capture que les variables locales du bloc courant
                $dir = [string]$start.dir
                $rerolls = [int]$start.rerolls
                $run.Transaction({
                        param($self)
                        $self.EnterFloor($dir, $null)
                        $self.OfferClass($rerolls)
                    }.GetNewClosure())
                $holder.run = $run
            }.GetNewClosure())

        $global:dunge_run = $holder.run
        return $holder.run
    }

    [object] Row() { return [RunStore]::Run($this.Id) }
    [Player] Player() { return [RunStore]::LoadPlayer($this.Id) }
    [object] CurrentFloor() { return [RunStore]::Floor([long]$this.Row().current_floor_id) }

    [void] Say([string] $text, [string] $color) {
        $this.Messages.Add(@{ Text = $text; Color = $color })
    }

    # Execute une action dans une transaction avec le RNG du run ; les ¥ sont credites en dernier dans celle-ci
    hidden [void] Transaction([scriptblock] $action) {
        $self = $this
        $row = $this.Row()
        $this.rng = [DungeRng]::new([long]$row.seed, [long]$row.rng_counter)
        $this.pendingYen = 0
        $count = $this.Messages.Count
        # montant credite : le COMMIT dunge peut encore echouer apres le mouvement
        $state = @{ posted = [long]0 }
        try {
            [DungeDb]::GetInstance().InTx({
                    & $action $self
                    [RunStore]::SetRun($self.Id, 'rng_counter', $self.rng.Counter)
                    if ($self.pendingYen -gt 0) {
                        [Wallet]::GetInstance().AddValue($self.pendingYen)
                        $state.posted = $self.pendingYen
                    }
                }.GetNewClosure())
        } catch {
            $err = $_
            # action annulee : ses messages et ses gains ne comptent pas
            $this.Messages.RemoveRange($count, $this.Messages.Count - $count)
            $this.pendingYen = 0
            if ($state.posted -gt 0) {
                $wallet = [Wallet]::GetInstance()
                try { $wallet.AddValue(-$state.posted) }
                catch {
                    $comp = $_.Exception.Message
                    try { $wallet.Reload() } catch {}
                    throw "Action annulée ($($err.Exception.Message)) mais compensation impossible : $($state.posted) $($wallet.devise) à débiter ($comp)"
                }
            }
            throw $err
        }
        $this.pendingYen = 0
    }

    hidden [void] AddYen([int] $amount, [string] $reason) {
        if ($amount -le 0) { return }
        $this.pendingYen += $amount
        [DungeDb]::GetInstance().Query('UPDATE run SET yen_earned = yen_earned + @a WHERE id=@id', @{ id = $this.Id; a = $amount }) | Out-Null
        $text = "$reason : +$amount $($global:economy_devise)"
        $this.Say($text, 'Yellow')
        [RunStore]::Log($this.Id, $null, 'yen', $text, $null)
    }

    hidden [void] End([string] $status) {
        [DungeDb]::GetInstance().Query('UPDATE run SET status=@s, ended_at=@at, combat_monster_id=NULL, pending_event=NULL WHERE id=@id',
            @{ id = $this.Id; s = $status; at = [DungeDb]::Now() }) | Out-Null
    }

    [void] Abandon() {
        $this.End('abandoned')
        $global:dunge_run = $null
    }

    # --- Navigation ---

    # Entre dans un etage (premiere visite ou retour)
    hidden [void] EnterFloor([string] $path, [object] $parentId) {
        $run = $this.Row()
        [RunShop]::new($this.Id).Close()
        $floor = [RunStore]::FloorByPath($this.Id, $path)
        $isNew = $null -eq $floor
        if ($isNew) {
            $depth = 1
            if ($null -ne $parentId) { $depth = [int][RunStore]::Floor([long]$parentId).depth + 1 }
            $hasBoss = [int][DungeDb]::GetInstance().Scalar('SELECT COUNT(*) FROM run_floor WHERE run_id=@r AND is_boss=1', @{ r = $this.Id }) -gt 0
            $boss = (-not $hasBoss) -and ([int]$run.floors_cleared -ge [int]$run.floors_target - 1)
            $floorId = [RunStore]::AddFloor($this.Id, $path, $parentId, $depth, $boss)
        }
        else {
            $floorId = [long]$floor.id
        }
        [RunStore]::SetRun($this.Id, 'current_floor_id', $floorId)
        [DungeDb]::GetInstance().Query('UPDATE run_floor SET visits = visits + 1 WHERE id=@id', @{ id = $floorId }) | Out-Null
        [RunStore]::Log($this.Id, $floorId, 'move', "Entrée : $path", $null)

        $listing = [FloorScanner]::Scan($path, [DungeSettings]::Flag('show_hidden'))
        $this.SyncDoors($floorId, $listing)

        $floor = [RunStore]::Floor($floorId)
        if ($isNew) {
            $this.GeneratePage($floor, $listing)
            if ([int]$floor.is_boss -eq 1) { $this.Say('Une présence écrasante... le seigneur des lieux est ici.', 'Red') }
            $this.RollEncounter($floorId)
        }
        elseif ([int]$floor.exhausted -eq 0 -and [RunStore]::AliveCount($floorId, [int]$floor.page) -eq 0) {
            $this.GeneratePage($floor, $listing)
        }
        $this.CheckCleared($floorId)
    }

    hidden [void] GeneratePage([object] $floor, [FloorListing] $listing) {
        $floorId = [long]$floor.id
        $files = [FloorScanner]::NextPage($listing.Files, [RunStore]::GeneratedFiles($floorId), [DungeSettings]::Int('page_size'))
        $first = [int]$floor.page -eq 0
        $boss = $first -and [int]$floor.is_boss -eq 1
        if ($files.Count -eq 0 -and -not $boss) {
            [DungeDb]::GetInstance().Query('UPDATE run_floor SET exhausted=1, page=MAX(page,1) WHERE id=@id', @{ id = $floorId }) | Out-Null
            return
        }
        $page = [int]$floor.page + 1
        $run = $this.Row()
        $factory = [MonsterFactory]::new([long]$run.seed)
        $depth = [int]$run.floors_cleared
        $biggest = [FloorScanner]::Biggest($listing.Files)
        foreach ($f in $files) {
            [RunStore]::AddMonster($floorId, $page, $factory.FromFile($f, $depth, ($f.Name -ceq $biggest))) | Out-Null
        }
        if ($boss) {
            $name = [System.IO.DirectoryInfo]::new([string]$floor.path).Name
            [RunStore]::AddMonster($floorId, $page, $factory.Boss([string]$floor.path, $name, $depth)) | Out-Null
        }
        [DungeDb]::GetInstance().Query('UPDATE run_floor SET page=@p WHERE id=@id', @{ id = $floorId; p = $page }) | Out-Null
        if (-not $first) { $this.Say("De nouveaux monstres sortent de l'ombre (page $page).", 'DarkGray') }
    }

    # Premiere page videe (ou vide) : l'etage compte, une seule fois
    hidden [void] CheckCleared([long] $floorId) {
        $floor = [RunStore]::Floor($floorId)
        if ([int]$floor.first_cleared -eq 1) { return }
        if ([RunStore]::AliveCount($floorId, [int]$floor.page) -gt 0) { return }
        $db = [DungeDb]::GetInstance()
        $db.Query('UPDATE run_floor SET first_cleared=1 WHERE id=@id', @{ id = $floorId }) | Out-Null
        $db.Query('UPDATE run SET floors_cleared = floors_cleared + 1 WHERE id=@id', @{ id = $this.Id }) | Out-Null
        $this.Say('Étage franchi.', 'Green')
    }

    hidden [void] SyncDoors([long] $floorId, [FloorListing] $listing) {
        $db = [DungeDb]::GetInstance()
        $known = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($r in $db.Query('SELECT name FROM run_door WHERE floor_id=@f', @{ f = $floorId })) { $known.Add([string]$r.name) | Out-Null }
        foreach ($d in $listing.Dirs) {
            if ($known.Contains($d.Name)) { continue }
            $state = if ([FloorScanner]::IsReadable($d.FullName)) { 'guarded' } else { 'locked' }
            $db.Query('INSERT OR IGNORE INTO run_door (floor_id,name,state) VALUES (@f,@n,@s)', @{ f = $floorId; n = $d.Name; s = $state }) | Out-Null
        }
    }

    # marchand, sinon evenement, a la premiere entree d'un etage
    hidden [void] RollEncounter([long] $floorId) {
        $depth = [int]$this.Row().floors_cleared
        $merchantChance = [DungeSettings]::Number('merchant_chance') + [Bag]::GetInstance().GetModifier('DungeMerchantLuck') / 100
        if ($this.rng.Chance($merchantChance)) {
            [RunShop]::new($this.Id).Generate($floorId, $depth, $this.rng)
            $this.Say('Un marchand ambulant a posé son étal ici (M).', 'Cyan')
            return
        }
        if (-not $this.rng.Chance([DungeSettings]::Number('event_chance'))) { return }
        $definition = [EventResolver]::Draw($depth, $this.rng)
        if ($null -eq $definition) { return }
        $player = $this.Player()
        $this.ApplyEvent([EventResolver]::Resolve($definition, $player, $depth, $this.rng), $player, $floorId)
    }

    hidden [void] ApplyEvent([EventResult] $result, [Player] $player, [long] $floorId) {
        [RunStore]::SavePlayer($this.Id, $player)
        $inventory = [RunInventory]::new($this.Id)
        foreach ($key in $result.Items) { $inventory.Add($key, 1) }
        foreach ($line in $result.Lines) {
            $this.Say($line, 'Cyan')
            [RunStore]::Log($this.Id, $floorId, 'event', $line, $null)
        }
        $this.AddYen($result.Yen, 'Pièce perdue')
        if ($result.Choice) { [RunStore]::SetRun($this.Id, 'pending_event', [DungeDb]::ToJson($result.Choice)) }
        if ($result.Mimic) {
            $floor = [RunStore]::Floor($floorId)
            $run = $this.Row()
            $mimic = [MonsterFactory]::new([long]$run.seed).Chest([string]$floor.path, [int]$run.floors_cleared)
            $monsterId = [RunStore]::AddMonster($floorId, [math]::Max(1, [int]$floor.page), $mimic)
            [RunStore]::SetRun($this.Id, 'combat_monster_id', $monsterId)
        }
    }

    # --- Classe ---

    # trois aptitudes distinctes ; $exclude ne sert que s'il n'en reste pas assez
    hidden [string[]] DrawClasses([string[]] $exclude) {
        $pool = [System.Collections.Generic.List[string]]::new()
        $reserve = [System.Collections.Generic.List[string]]::new()
        foreach ($key in [DungeCatalog]::GetInstance().Classes()) {
            if ($key -in $exclude) { $reserve.Add($key) } else { $pool.Add($key) }
        }
        $drawn = [System.Collections.Generic.List[string]]::new()
        while ($drawn.Count -lt 3) {
            if ($pool.Count -eq 0) { $pool = $reserve }
            $i = $this.rng.NextInt(0, $pool.Count - 1)
            $drawn.Add($pool[$i])
            $pool.RemoveAt($i)
        }
        return $drawn.ToArray()
    }

    # une rencontre a choix tiree sur le premier etage est mise de cote (then)
    hidden [void] OfferClass([int] $rerolls) {
        $choice = @{ kind = 'class'; options = @($this.DrawClasses(@())); rerolls = $rerolls }
        $encounter = $this.PendingChoice()
        if ($null -ne $encounter) { $choice.then = $encounter }
        [RunStore]::SetRun($this.Id, 'pending_event', [DungeDb]::ToJson($choice))
    }

    [void] AnswerClass([string] $key) {
        $choice = $this.PendingChoice()
        if ($null -eq $choice -or $choice['kind'] -ne 'class' -or $key -notin @($choice['options'])) { return }
        $this.Transaction({
                param($self)
                [DungeDb]::GetInstance().Query('UPDATE run_player SET class_key=@c WHERE run_id=@r', @{ r = $self.Id; c = $key }) | Out-Null
                $next = if ($choice['then']) { [DungeDb]::ToJson($choice['then']) } else { $null }
                [RunStore]::SetRun($self.Id, 'pending_event', $next)
            }.GetNewClosure())
    }

    [void] RerollClass() {
        $choice = $this.PendingChoice()
        if ($null -eq $choice -or $choice['kind'] -ne 'class' -or [int]$choice['rerolls'] -le 0) { return }
        $this.Transaction({
                param($self)
                $choice['options'] = @($self.DrawClasses(@($choice['options'])))
                $choice['rerolls'] = [int]$choice['rerolls'] - 1
                [RunStore]::SetRun($self.Id, 'pending_event', [DungeDb]::ToJson($choice))
            }.GetNewClosure())
    }

    # choix en attente (classe, autel, voyageur) ou $null
    [hashtable] PendingChoice() {
        $v = $this.Row().pending_event
        if ($null -eq $v -or $v -is [DBNull]) { return $null }
        return [DungeDb]::FromJson($v)
    }

    [void] AnswerChoice([string] $answer) {
        $choice = $this.PendingChoice()
        if ($null -eq $choice) { return }
        $this.Transaction({
                param($self)
                $player = $self.Player()
                $floorId = [long]$self.Row().current_floor_id
                [RunStore]::SetRun($self.Id, 'pending_event', $null)
                $self.ApplyEvent([EventResolver]::Answer($choice, $answer.ToUpper(), $player), $player, $floorId)
            }.GetNewClosure())
    }

    # $false : sortie refusee
    hidden [bool] CanLeave() {
        $floor = $this.CurrentFloor()
        if ([RunStore]::AliveCount([long]$floor.id, [int]$floor.page) -gt 0) {
            $this.Say('Il reste des monstres dans ce dossier.', 'Red')
            return $false
        }
        return $true
    }

    [void] GoUp() {
        $floor = $this.CurrentFloor()
        if ($null -eq $floor.parent_floor_id -or $floor.parent_floor_id -is [DBNull]) { return }
        if (-not $this.CanLeave()) { return }
        $parent = [RunStore]::Floor([long]$floor.parent_floor_id)
        $path = [string]$parent.path
        if (-not [FloorScanner]::IsReadable($path)) {
            $this.Say("Le passage s'est effondré (dossier illisible).", 'Red')
            return
        }
        $grandParent = if ($null -eq $parent.parent_floor_id -or $parent.parent_floor_id -is [DBNull]) { $null } else { [long]$parent.parent_floor_id }
        $this.Transaction({ param($self) $self.EnterFloor($path, $grandParent) }.GetNewClosure())
    }

    [void] ChooseDoor([string] $name) {
        if (-not $this.CanLeave()) { return }
        $floor = $this.CurrentFloor()
        $floorId = [long]$floor.id
        $door = [RunStore]::Door($floorId, $name)
        if ($null -eq $door) { return }
        $path = [System.IO.Path]::Combine([string]$floor.path, $name)

        if ($door.state -eq 'looted') {
            $this.Say('La salle au trésor est vide.', 'DarkGray')
            return
        }
        if ($door.state -eq 'locked') {
            $this.OpenTreasure($door)
            return
        }
        $count = [FloorScanner]::CountEntries($path, [DungeSettings]::Int('door_count_cap'))
        if ($count -lt 0) {
            [RunStore]::SetDoor([long]$door.id, 'locked')
            $this.Say('La porte est verrouillée.', 'Red')
            return
        }
        if ($door.state -eq 'open') {
            $this.Transaction({ param($self) $self.EnterFloor($path, $floorId) }.GetNewClosure())
            return
        }
        # porte gardee : combat contre le gardien (le meme apres une fuite)
        $page = [int]$floor.page
        $this.Transaction({
                param($self)
                $monsterId = $door.guardian_id
                if ($null -eq $monsterId -or $monsterId -is [DBNull]) {
                    $run = $self.Row()
                    $guardian = [MonsterFactory]::new([long]$run.seed).FromDoor($path, $name, $count, [int]$run.floors_cleared)
                    $monsterId = [RunStore]::AddMonster($floorId, $page, $guardian)
                    [DungeDb]::GetInstance().Query('UPDATE run_door SET guardian_id=@g WHERE id=@id', @{ id = [long]$door.id; g = $monsterId }) | Out-Null
                }
                [RunStore]::SetRun($self.Id, 'combat_monster_id', [long]$monsterId)
            }.GetNewClosure())
    }

    # porte verrouillee + cle squelette = salle au tresor
    hidden [void] OpenTreasure([object] $door) {
        if ([RunInventory]::new($this.Id).Quantity('skeleton_key') -lt 1) {
            $this.Say('Porte verrouillée : il vous faut une Clé squelette.', 'Red')
            return
        }
        $this.Transaction({
                param($self)
                $inventory = [RunInventory]::new($self.Id)
                $inventory.Remove('skeleton_key') | Out-Null
                $cfg = [DungeCatalog]::GetInstance().Loot['treasure']
                $item = [RunInventory]::RandomItem([int]$self.Row().floors_cleared, $self.rng, [int]$cfg['minRarity'], $false)
                $inventory.Add($item['key'], 1)
                $octets = $self.rng.NextInt([int]$cfg['octetsMin'], [int]$cfg['octetsMax'])
                $self.GainOctets($octets)
                [RunStore]::SetDoor([long]$door.id, 'looted')
                $text = "Salle au trésor : $($item['label']) et $octets octets."
                $self.Say($text, 'Yellow')
                [RunStore]::Log($self.Id, [long]$door.floor_id, 'loot', $text, $null)
            }.GetNewClosure())
    }

    hidden [void] GainOctets([int] $amount) {
        $db = [DungeDb]::GetInstance()
        $db.Query('UPDATE run_player SET octets = octets + @a WHERE run_id=@r', @{ r = $this.Id; a = $amount }) | Out-Null
        $db.Query('UPDATE run SET octets_earned = octets_earned + @a WHERE id=@r', @{ r = $this.Id; a = $amount }) | Out-Null
    }

    # --- Inventaire et marchand ---

    # equipe un item ou utilise un consommable hors combat
    [void] UseItem([string] $key) {
        $item = [DungeCatalog]::GetInstance().Item($key)
        $inventory = [RunInventory]::new($this.Id)
        if ($null -eq $item -or $inventory.Quantity($key) -lt 1) { return }
        if ($item['slot'] -ne 'consumable') {
            $inventory.Equip($key) | Out-Null
            $this.Say("$($item['label']) équipé.", 'Green')
            return
        }
        if ($item['effect']['type'] -eq 'key') {
            $this.Say("Choisissez une porte verrouillée sur l'écran de l'étage.", 'DarkGray')
            return
        }
        if ($item['usableIn'] -notin 'floor', 'both') {
            $this.Say("$($item['label']) ne s'utilise qu'en combat.", 'Red')
            return
        }
        $this.Transaction({
                param($self)
                $player = $self.Player()
                $before = $player.Hp
                $player.Heal([int][math]::Ceiling($player.HpMax * $item['effect']['pct'] / 100))
                [RunStore]::SavePlayer($self.Id, $player)
                [RunInventory]::new($self.Id).Remove($key) | Out-Null
                $self.Say("$($item['label']) : +$($player.Hp - $before) PV.", 'Green')
            }.GetNewClosure())
    }

    [void] Buy([string] $itemKey) {
        $floorId = [long]$this.Row().current_floor_id
        $refusal = [RunShop]::new($this.Id).Buy($floorId, $itemKey)
        if ($refusal) {
            $this.Say($refusal, 'Red')
            return
        }
        $text = "Acheté : $([DungeCatalog]::GetInstance().Item($itemKey)['label'])."
        $this.Say($text, 'Green')
        [RunStore]::Log($this.Id, $floorId, 'shop', $text, $null)
    }

    # --- Combat ---

    [void] StartCombat([long] $monsterId) {
        $monster = [RunStore]::Monster($monsterId)
        if ($null -eq $monster -or $monster.status -ne 'alive') { return }
        [RunStore]::SetRun($this.Id, 'combat_monster_id', $monsterId)
    }

    [object] CombatMonsterId() {
        $v = $this.Row().combat_monster_id
        if ($null -eq $v -or $v -is [DBNull]) { return $null }
        return [long]$v
    }

    static [string] MonsterName([object] $row) {
        $catalog = [DungeCatalog]::GetInstance()
        if ($row.kind -eq 'guardian' -or $row.kind -eq 'boss') {
            return "$($catalog.Type([string]$row.kind)['label']) de $($row.source_name)"
        }
        if ($row.source_name -eq '<coffre>') { return 'Coffre' }
        return [string]$row.source_name
    }

    # moteur du reglage combat_engine, charge avec l'etat courant
    [CombatEngine] Engine() {
        $key = [DungeSettings]::Get('combat_engine')
        if (-not $global:dunge_combat_engines.ContainsKey($key)) { $key = $global:dunge_default_combat_engine }
        $engine = [CombatEngine](New-Object -TypeName $global:dunge_combat_engines[$key])
        $row = [RunStore]::Monster($this.CombatMonsterId())
        $monster = [Foe]::new()
        $monster.Name = [DungeRun]::MonsterName($row)
        $monster.LoadRow($row)
        $run = $this.Row()
        $engine.Init($this.Player(), $monster, [DungeRng]::new([long]$run.seed, [long]$run.rng_counter))
        foreach ($line in [RunStore]::CombatLog($this.Id, [long]$row.id, [DungeSettings]::Int('log_lines'))) { $engine.Log.Add($line) }
        return $engine
    }

    # intention initiale du monstre combattu (engagement, mimic, reprise, run anterieur)
    [void] EnsureIntent() {
        $monsterId = $this.CombatMonsterId()
        if ($null -eq $monsterId) { return }
        $v = [RunStore]::Monster($monsterId).intent
        if ($null -ne $v -and $v -isnot [DBNull]) { return }
        $this.Transaction({
                param($self)
                $foe = $self.Engine().Monster
                [IntentPicker]::Next($foe, $self.rng)
                [DungeDb]::GetInstance().Query('UPDATE run_monster SET intent=@i WHERE id=@id',
                    @{ id = $monsterId; i = [DungeDb]::ToJson($foe.Intent) }) | Out-Null
            }.GetNewClosure())
    }

    [void] CombatAct([string] $action, [string] $itemKey) {
        $monsterId = $this.CombatMonsterId()
        if ($null -eq $monsterId) { return }
        if ($itemKey -and [RunInventory]::new($this.Id).Quantity($itemKey) -lt 1) { return }
        $this.Transaction({
                param($self)
                $self.ResolveTurn($monsterId, $action, $itemKey)
            }.GetNewClosure())
    }

    hidden [void] ResolveTurn([long] $monsterId, [string] $action, [string] $itemKey) {
        $engine = $this.Engine()
        $engine.Rng = $this.rng
        $result = $engine.Act($action, $itemKey)
        if ($result.Outcome -eq 'refused') {
            foreach ($line in $result.Lines) { $this.Say($line, 'Red') }
            return
        }
        $row = [RunStore]::Monster($monsterId)
        $player = $engine.Player
        foreach ($line in $result.Lines) { [RunStore]::Log($this.Id, [long]$row.floor_id, 'combat', $line, @{ monster = $monsterId }) }
        if ($result.ConsumedItem) { [RunInventory]::new($this.Id).Remove($result.ConsumedItem) | Out-Null }
        if ($result.Outcome -ne 'continue') {
            foreach ($status in 'rage', 'block', 'defend', 'weak', 'vulnerable', 'poison', 'charged') { $player.Statuses.Remove($status) }
        }
        [RunStore]::SavePlayer($this.Id, $player)
        $intent = if ($engine.Monster.Intent.Count -gt 0) { [DungeDb]::ToJson($engine.Monster.Intent) } else { [DBNull]::Value }
        [DungeDb]::GetInstance().Query('UPDATE run_monster SET hp=@hp, statuses=@s, intent=@i WHERE id=@id',
            @{ id = $monsterId; hp = $engine.Monster.Hp; s = [DungeDb]::ToJson($engine.Monster.Statuses); i = $intent }) | Out-Null

        if ($result.Outcome -eq 'fled') {
            [RunStore]::SetRun($this.Id, 'combat_monster_id', $null)
            $this.Say("Vous avez fui $($engine.Monster.Name).", 'DarkGray')
        }
        elseif ($result.Outcome -eq 'defeat') {
            foreach ($line in $result.Lines) { $this.Say($line, 'DarkGray') }
            $this.Say("$($engine.Monster.Name) vous a terrassé.", 'Red')
            $this.End('dead')
        }
        elseif ($result.Outcome -eq 'victory') {
            foreach ($line in $result.Lines) { $this.Say($line, 'DarkGray') }
            $this.Victory($row, $player, $engine.Monster.Name)
        }
    }

    hidden [void] Victory([object] $row, [Player] $player, [string] $name) {
        $db = [DungeDb]::GetInstance()
        $db.Query("UPDATE run_monster SET status='dead', hp=0 WHERE id=@id", @{ id = [long]$row.id }) | Out-Null
        $db.Query('UPDATE run SET kills = kills + 1, combat_monster_id = NULL WHERE id=@id', @{ id = $this.Id }) | Out-Null

        $type = [DungeCatalog]::GetInstance().Type([string]$row.type_key)
        $depth = [int]$this.Row().floors_cleared
        $octets = [int][math]::Round([int]$row.reward_octets * (1 + $player.Perk('octetBonus') / 100))
        $this.GainOctets($octets)
        $this.Say("$name est vaincu : +$octets octets.", 'Green')

        $heal = $player.Perk('healOnWin')
        if ($heal -gt 0) {
            $db.Query('UPDATE run_player SET hp = MIN(hp_max, hp + @h) WHERE run_id=@r', @{ r = $this.Id; h = $heal }) | Out-Null
        }
        if ($row.kind -eq 'elite' -or $this.rng.Chance([double]$type['lootChance'])) {
            $item = [RunInventory]::RandomItem($depth, $this.rng, 1, $false)
            [RunInventory]::new($this.Id).Add($item['key'], 1)
            $text = "Butin : $($item['label'])."
            $this.Say($text, 'Yellow')
            [RunStore]::Log($this.Id, [long]$row.floor_id, 'loot', $text, $null)
        }
        if ($this.rng.Chance([double]$type['yenChance'])) {
            $this.AddYen([int]$type['yenAmount'], "Trouvaille sur $name")
        }

        if ($row.kind -eq 'boss') {
            # le boss tombe : le run est gagne, meme s'il reste des monstres sur la page
            $db.Query('UPDATE run_floor SET first_cleared=1 WHERE id=@id AND first_cleared=0', @{ id = [long]$row.floor_id }) | Out-Null
            if ([int]$db.Scalar('SELECT changes()') -gt 0) {
                $db.Query('UPDATE run SET floors_cleared = floors_cleared + 1 WHERE id=@id', @{ id = $this.Id }) | Out-Null
            }
            $this.Say('Le seigneur des lieux est tombé. Victoire !', 'Green')
            $this.AddYen([DungeSettings]::Int('victory_reward'), 'Récompense de victoire')
            $this.End('won')
            return
        }
        if ($row.kind -eq 'guardian') {
            $door = [RunStore]::First('SELECT * FROM run_door WHERE guardian_id=@g', @{ g = [long]$row.id })
            if ($null -eq $door) { return }
            [RunStore]::SetDoor([long]$door.id, 'open')
            $floor = [RunStore]::Floor([long]$door.floor_id)
            $path = [System.IO.Path]::Combine([string]$floor.path, [string]$door.name)
            if ([FloorScanner]::IsReadable($path)) { $this.EnterFloor($path, [long]$floor.id) }
            return
        }
        $this.CheckCleared([long]$row.floor_id)
    }

    # --- Vue de l'etage courant (lecture seule) ---

    [hashtable] View() {
        $run = $this.Row()
        $floor = [RunStore]::Floor([long]$run.current_floor_id)
        $floorId = [long]$floor.id
        $listing = [FloorScanner]::Scan([string]$floor.path, [DungeSettings]::Flag('show_hidden'))
        $states = @{}
        foreach ($r in [DungeDb]::GetInstance().Query('SELECT name, state FROM run_door WHERE floor_id=@f', @{ f = $floorId })) {
            $states[[string]$r.name] = [string]$r.state
        }
        $doors = @(foreach ($d in $listing.Dirs) {
                $state = if ($states.ContainsKey($d.Name)) { $states[$d.Name] } else { 'guarded' }
                @{ Name = $d.Name; State = $state }
            })
        # un sous-dossier apparu depuis l'entree doit avoir sa porte en base
        if (@($listing.Dirs | Where-Object { -not $states.ContainsKey($_.Name) }).Count -gt 0) { $this.SyncDoors($floorId, $listing) }
        $monsters = [RunStore]::PageMonsters($floorId, [int]$floor.page)
        $alive = @($monsters | Where-Object { $_.status -eq 'alive' }).Count
        $left = [FloorScanner]::NextPage($listing.Files, [RunStore]::GeneratedFiles($floorId), [int]::MaxValue).Count
        return @{
            Run       = $run
            Player    = $this.Player()
            Floor     = $floor
            Monsters  = $monsters
            Doors     = $doors
            HasParent = -not ($null -eq $floor.parent_floor_id -or $floor.parent_floor_id -is [DBNull])
            HasShop   = [RunShop]::new($this.Id).IsPresent($floorId)
            Remaining = $alive + $left
            Yen       = [Wallet]::GetInstance().valeur
        }
    }
}
