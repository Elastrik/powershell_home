# app/sailor/modules/app/shortcut/shortcut.ps1
# Raccourcis de repertoires (SQLite) avec recompenses. Depend de wallet, bag, merchant, Menu, SailorDb.

class ShortcutDb {
    [SailorDb] $Db

    ShortcutDb() {
        $this.Db = [SailorDb]::GetInstance()
    }

    [object[]] GetAll() {
        return @($this.Db.Query("SELECT * FROM shortcut ORDER BY id;"))
    }

    [int] Count() {
        return @($this.GetAll()).Count
    }
    

    [bool] Exists([string] $path) {
        $rows = $this.Db.Query("SELECT id FROM shortcut WHERE lower(path) = lower(@p);", @{ p = $path })
        return ($null -ne $rows -and @($rows).Count -gt 0)
    }

    [void] Add([string] $path, [string] $label) {
        $now = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        $this.Db.Query("INSERT INTO shortcut (path, label, use_count, added_at) VALUES (@p, @l, 0, @d);", @{ p = $path; l = $label; d = $now }) | Out-Null
    }

    [void] Remove([int] $id) {
        $this.Db.Query("DELETE FROM shortcut WHERE id = @i;", @{ i = $id }) | Out-Null
    }

    [void] SetLabel([int] $id, [string] $label) {
        $this.Db.Query("UPDATE shortcut SET label = @l WHERE id = @i;", @{ l = $label; i = $id }) | Out-Null
    }

    [void] RecordUse([int] $id) {
        $now = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        $this.Db.Query("UPDATE shortcut SET use_count = use_count + 1, last_used = @d WHERE id = @i;", @{ d = $now; i = $id }) | Out-Null
    }

    [int] GetEarned([string] $day) {
        $rows = $this.Db.Query("SELECT earned FROM shortcut_reward WHERE day = @d;", @{ d = $day })
        if ($null -eq $rows -or @($rows).Count -eq 0) { return 0 }
        return [int]@($rows)[0].earned
    }

    [void] AddEarned([string] $day, [int] $amount) {
        $this.Db.Query("INSERT INTO shortcut_reward (day, earned) VALUES (@d, @a) ON CONFLICT(day) DO UPDATE SET earned = earned + @a;", @{ d = $day; a = $amount }) | Out-Null
    }
}

class Treasure {
    # Gain de base d'une ouverture (bonus en %)
    static [int] RollGain([int] $bonusPercent) {
        $base = Get-Random -Minimum $global:sailor_shortcut_gain_min -Maximum ($global:sailor_shortcut_gain_max + 1)
        $gain = [int][Math]::Round($base * (1 + $bonusPercent / 100.0))
        return [Math]::Max(1, $gain)
    }

    # Tirage d'un coffre : @{ kind = common|rare|relic; amount = int }
    static [hashtable] Draw([bool] $rareUnlocked) {
        $roll = Get-Random -Minimum 1 -Maximum 101
        if ($roll -le 10) {
            return @{ kind = "relic"; amount = 0 }
        }
        if ($rareUnlocked -and $roll -le 30) {
            return @{ kind = "rare"; amount = (Get-Random -Minimum 50 -Maximum 151) }
        }
        return @{ kind = "common"; amount = (Get-Random -Minimum 10 -Maximum 31) }
    }

    static [Item] NewRelic() {
        return [Item]::new("Carte au trésor", "Une vieille carte jaunie, trouvée dans un coffre. Décorative ou revendable.", "shortcut", 150, 1, @{})
    }
}

class Shortcut {
    [ShortcutDb] $Store
    [bool] $TerminalMode = $false

    static [Shortcut] GetInstance() {
        if ($null -eq $global:sailor_shortcut) {
            $global:sailor_shortcut = [Shortcut]::new()
        }
        return $global:sailor_shortcut
    }

    Shortcut() {
        $this.Store = [ShortcutDb]::new()
    }

    # Isole l'ouverture de l'Explorateur (stubbable en test)
    static [void] LaunchExplorer([string] $path) {
        Start-Process -FilePath "explorer.exe" -ArgumentList "`"$path`""
    }

    [int] MaxShortcuts() {
        if ([Bag]::GetInstance().HasFlag("CanShortcutMany")) { return [int]::MaxValue }
        return [int]$global:sailor_shortcut_max_shortcuts
    }

    [void] Execute([object[]] $arguments) {
        $a = @($arguments)
        if ($a.Count -eq 0) { $this.ShowMenu(); return }
        $cmd = [string]$a[0]
        switch ($cmd.ToLower()) {
            "list" { $this.List() }
            "ls" { $this.List() }
            "rm" {
                if ($a.Count -lt 2 -or "$($a[1])" -notmatch '^\d+$') { Write-Host "Usage : shortcut rm <n>" -ForegroundColor Yellow }
                else { $this.Remove([int]"$($a[1])") }
            }
            "shop" { $this.Shop() }
            "label" {
                if ($a.Count -lt 3 -or "$($a[1])" -notmatch '^\d+$') { Write-Host "Usage : shortcut label <n> <nom>" -ForegroundColor Yellow }
                else { $this.Label([int]"$($a[1])", (($a[2..($a.Count - 1)]) -join " ")) }
            }
            default {
                if ($cmd -match '^\d+$') { $this.Open([int]$cmd) }
                else { $this.Add($cmd) }
            }
        }
    }

    [void] Add([string] $inputPath) {
        $resolved = $null
        try { $resolved = (Resolve-Path -LiteralPath $inputPath -ErrorAction Stop).ProviderPath } catch { $resolved = $null }
        if ($null -eq $resolved -or -not (Test-Path -LiteralPath $resolved -PathType Container)) {
            Write-Host "Ce n'est pas un dossier valide : $inputPath" -ForegroundColor Red
            return
        }
        # Normalise : pas de '\' final sauf racine de lecteur (C:\)
        if ($resolved.Length -gt 3) { $resolved = $resolved.TrimEnd('\') }
        if ($this.Store.Exists($resolved)) {
            Write-Host "Shortcut deja enregistre : $resolved" -ForegroundColor Yellow
            return
        }
        if ($this.Store.Count() -ge $this.MaxShortcuts()) {
            Write-Host "Limite de $($this.MaxShortcuts()) shortcuts atteinte. Le marchand vend peut-etre de quoi l'etendre." -ForegroundColor Yellow
            return
        }
        $label = Split-Path -Leaf $resolved
        if ([string]::IsNullOrEmpty($label)) { $label = $resolved }
        $this.Store.Add($resolved, $label)
        Write-Host "Shortcut ajoute : $label ($resolved)" -ForegroundColor Green
    }

    [object] GetByIndex([int] $n) {
        $all = @($this.Store.GetAll())
        if ($n -lt 1 -or $n -gt $all.Count) { return $null }
        return $all[$n - 1]
    }

    [void] List() {
        $all = @($this.Store.GetAll())
        if ($all.Count -eq 0) {
            Write-Host "Aucun shortcut. Utilisez : shortcut <chemin> ou shortcut ." -ForegroundColor Gray
            return
        }
        $i = 1
        foreach ($s in $all) {
            Write-Host ("{0,3}. {1} - {2} (x{3})" -f $i, $s.label, $s.path, $s.use_count) -ForegroundColor Cyan
            $i++
        }
    }

    [void] Remove([int] $n) {
        $s = $this.GetByIndex($n)
        if ($null -eq $s) { Write-Host "Shortcut introuvable : $n" -ForegroundColor Red; return }
        $this.Store.Remove([int]$s.id)
        Write-Host "Shortcut supprime : $($s.label)" -ForegroundColor Yellow
    }

    [void] Label([int] $n, [string] $name) {
        if (-not [Bag]::GetInstance().HasFlag("CanShortcutLabel")) {
            $opt = [Merchant]::LockedOption("CanShortcutLabel", "Renommer un shortcut", "L")
            Invoke-Expression ([string]$opt.command)
            return
        }
        $s = $this.GetByIndex($n)
        if ($null -eq $s) { Write-Host "Shortcut introuvable : $n" -ForegroundColor Red; return }
        $this.Store.SetLabel([int]$s.id, $name)
        Write-Host "Shortcut renomme : $name" -ForegroundColor Green
    }

    [void] Shop() {
        Merchant -Category shortcut
    }

    # Ouvre le shortcut n (Explorateur ou terminal) puis calcule la recompense
    [void] Open([int] $n) {
        $s = $this.GetByIndex($n)
        if ($null -eq $s) { Write-Host "Shortcut introuvable : $n" -ForegroundColor Red; return }
        if (-not (Test-Path -LiteralPath $s.path -PathType Container)) {
            Write-Host "Chemin introuvable : $($s.path)" -ForegroundColor Red
            $answer = Read-Host "Supprimer ce shortcut ? (o/N)"
            if ($answer -match '^[oOyY]') { $this.Store.Remove([int]$s.id); Write-Host "Shortcut supprime." -ForegroundColor Yellow }
            return
        }
        if ($this.TerminalMode -and [Bag]::GetInstance().HasFlag("CanShortcutTerminal")) {
            Set-Location -LiteralPath $s.path
        }
        else {
            [Shortcut]::LaunchExplorer([string]$s.path)
        }
        $this.Store.RecordUse([int]$s.id)
        $this.Reward()
    }

    [void] Reward() {
        $wallet = [Wallet]::GetInstance()
        $bag = [Bag]::GetInstance()
        $devise = if ($wallet.devise) { $wallet.devise } else { '$' }
        $day = (Get-Date).ToString("yyyy-MM-dd")

        $earned = $this.Store.GetEarned($day)
        $cap = [int]$global:sailor_shortcut_daily_cap + $bag.GetModifier("ShortcutDailyCap")
        $remaining = $cap - $earned

        if ($remaining -le 0) {
            Write-Host "La mer est calme aujourd'hui." -ForegroundColor DarkGray
        }
        else {
            $gain = [Math]::Min([Treasure]::RollGain($bag.GetModifier("ShortcutGoldBonus")), $remaining)
            $rewards = $this.Store
            Invoke-EconomyLinked -Store $rewards.Db -Amount $gain -Label 'Gain' -Body { $rewards.AddEarned($day, $gain) }.GetNewClosure()
            $remaining -= $gain
            Write-Host "+$gain $devise" -ForegroundColor Yellow

            $chance = [int]$global:sailor_shortcut_treasure_chance + $bag.GetModifier("ShortcutLuck")
            if ($remaining -gt 0 -and (Get-Random -Minimum 1 -Maximum 101) -le $chance) {
                $chest = [Treasure]::Draw($bag.HasFlag("CanShortcutRareChest"))
                if ($chest.kind -eq "relic") {
                    $bag.AddItem([Treasure]::NewRelic())
                    Write-Host "Tresor ! Une Carte au tresor rejoint votre sac." -ForegroundColor Magenta
                }
                else {
                    $amount = [Math]::Min([int]$chest.amount, $remaining)
                    if ($amount -gt 0) {
                        Invoke-EconomyLinked -Store $rewards.Db -Amount $amount -Label 'Gain' -Body { $rewards.AddEarned($day, $amount) }.GetNewClosure()
                        Write-Host "Tresor ($($chest.kind)) ! +$amount $devise" -ForegroundColor Magenta
                    }
                }
            }
        }

        # Paliers d'usage (hors plafond)
        $opens = 0
        $current = $wallet.GetMetadata("shortcut_opens")
        if ($null -ne $current) { $opens = [int]$current }
        $opens++
        $wallet.SetMetadata("shortcut_opens", $opens)
        if ($global:sailor_shortcut_milestones.ContainsKey($opens)) {
            $bonus = [int]$global:sailor_shortcut_milestones[$opens]
            $wallet.AddValue($bonus)
            Write-Host "Palier de $opens ouvertures ! +$bonus $devise" -ForegroundColor Green
        }
    }

    [string] GetMenuJson() {
        $all = @($this.Store.GetAll())
        $bag = [Bag]::GetInstance()
        $mode = if ($this.TerminalMode -and $bag.HasFlag("CanShortcutTerminal")) { "Terminal" } else { "Explorateur" }
        $menu = @{
            title    = "Shortcuts"
            subtitle = "ouverture : $mode"
            color    = "Cyan"
            mode     = "select"
            options  = @()
        }
        $i = 1
        foreach ($s in $all) {
            $menu.options += @{
                key     = $i.ToString()
                label   = "$($s.label) - $($s.path)"
                command = "exit"
                color   = "White"
            }
            $i++
        }
        if ($bag.HasFlag("CanShortcutTerminal")) {
            $menu.options += @{ key = "T"; label = "Basculer Explorateur / Terminal"; command = "exit"; color = "Yellow" }
        }
        else {
            $menu.options += [Merchant]::LockedOption("CanShortcutTerminal", "Ouvrir dans le terminal", "T")
        }
        if ($all.Count -gt 0) {
            $menu.options += @{ key = "D"; label = "Supprimer un shortcut"; command = "exit"; color = "Red" }
        }
        $menu.options += @{ key = "S"; label = "Boutique"; command = "exit"; color = "DarkYellow" }
        $menu.options += @{ key = "?"; label = "Aide"; command = "exit"; color = "Cyan" }
        $menu.options += @{ key = "Q"; label = "Quitter"; command = "exit"; color = "Gray"; catchAll = $true }
        return $menu | ConvertTo-Json -Depth 5
    }

    [object[]] HelpLines() {
        return @(
            "Principe : dossiers favoris ouverts par numero (Explorateur, ou terminal si debloque)."
            "Chaque ouverture rapporte un gain (plafonne par jour), avec une chance de tresor."
            "Touches : <numero> ouvre le dossier, T bascule Explorateur/Terminal, D supprime, S boutique, Q quitte."
            "Echap quitte le menu."
            "Commandes : shortcut <chemin>|.   shortcut <n>   ls   rm <n>   label <n> <nom>   shop"
        )
    }

    [void] ShowHelp() {
        [void][SailorScreen]::Choose([SailorScreen]::Json('~~ AIDE SHORTCUT ~~', 'Aide', 'Cyan', @([SailorScreen]::Back('Retour')), $this.HelpLines()))
    }

    [string] GetDeleteMenuJson() {
        $all = @($this.Store.GetAll())
        $menu = @{
            title    = "Supprimer un shortcut"
            subtitle = "choisir le shortcut a supprimer"
            color    = "Red"
            mode     = "select"
            options  = @()
        }
        $i = 1
        foreach ($s in $all) {
            $menu.options += @{
                key     = $i.ToString()
                label   = "$($s.label) - $($s.path)"
                command = "exit"
                color   = "White"
            }
            $i++
        }
        $menu.options += @{ key = "Q"; label = "Retour"; command = "exit"; color = "Gray"; catchAll = $true }
        return $menu | ConvertTo-Json -Depth 5
    }

    [void] ShowDeleteMenu() {
        $choice = ""
        while ($choice -ne "Q") {
            if (@($this.Store.GetAll()).Count -eq 0) {
                Write-Host "Aucun shortcut a supprimer." -ForegroundColor Gray
                return
            }
            $menu = [Menu]::New($this.GetDeleteMenuJson())
            $choice = ([string]$menu.Show()).Trim().ToUpper()
            if ([SailorScreen]::BadNumber($menu, $choice)) { continue }
            if ($choice -match '^\d+$') {
                $s = $this.GetByIndex([int]$choice)
                if ($null -eq $s) { continue }
                $answer = Read-Host "Supprimer '$($s.label)' ($($s.path)) ? (o/N)"
                if ($answer -match '^[oOyY]') { $this.Remove([int]$choice) }
            }
            else {
                $choice = "Q"
            }
        }
    }

    [void] ShowMenu() {
        $choice = ""
        while ($choice -ne "Q") {
            $menu = [Menu]::New($this.GetMenuJson())
            $choice = ([string]$menu.Show()).Trim().ToUpper()
            if ([SailorScreen]::BadNumber($menu, $choice)) { continue }
            if ($choice -match '^\d+$') {
                $this.Open([int]$choice)
                $choice = "Q"
            }
            elseif ($choice -eq "T" -and [Bag]::GetInstance().HasFlag("CanShortcutTerminal")) {
                $this.TerminalMode = -not $this.TerminalMode
            }
            elseif ($choice -eq "S") {
                $this.Shop()
            }
            elseif ($choice -eq "D") {
                $this.ShowDeleteMenu()
            }
            elseif ($choice -eq "?") {
                $this.ShowHelp()
            }
            elseif ($choice -ne "Q" -and $choice -ne "T" -and $choice -ne "D" -and $choice -ne "?") {
                $choice = "Q"
            }
        }
    }
}
