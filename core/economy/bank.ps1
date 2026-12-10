# Bank : comptes, journal et liaisons cle -> compte. Montants en centimes ([long]).
# BankMenu : lignes de body, menus JSON et ecrans de la commande bank.
class Bank {
    static [string] FormatAmount([long]$minor) {
        $v = [decimal]$minor / $global:economy_minor_units
        $s = $v.ToString('#,##0.00', [cultureinfo]::InvariantCulture).Replace(',', ' ').Replace('.', ',')
        return "$s $($global:economy_devise)"
    }

    # Saisie en devise ("12,34" ou "12.34") -> centimes, $null si invalide
    static [object] ParseAmount([string]$text) {
        $t = "$text".Trim().Replace(' ', '').Replace(',', '.')
        if ($t -notmatch '^\d{1,12}(\.\d{1,2})?$') { return $null }
        return [long]([decimal]::Parse($t, [cultureinfo]::InvariantCulture) * $global:economy_minor_units)
    }

    static [Bank] GetInstance() {
        if ($null -eq $global:economy_bank) {
            $global:economy_bank = [Bank]::new()
        }
        return $global:economy_bank
    }

    # Ecritures : transaction imbricable puis rafraichissement du cache du wallet
    hidden [void] Tx([scriptblock]$body) {
        try {
            [EconomyDb]::GetInstance().InTx($body)
        }
        finally {
            if ($null -ne $global:economy_wallet) { $global:economy_wallet.Reload() }
        }
    }

    [object] Get([string]$code) {
        $r = [EconomyDb]::GetInstance().Query('SELECT id,code,label,balance,created_at,closed_at FROM account WHERE code=@c', @{ c = $code })
        if ($r.Count -eq 0) { return $null }
        return $r[0]
    }

    hidden [object] GetOpen([string]$code) {
        $a = $this.Get($code)
        if ($null -eq $a) { throw "Compte introuvable : $code" }
        if ($null -ne $a.closed_at) { throw "Compte fermé : $code" }
        return $a
    }

    [object[]] List([bool]$includeClosed) {
        $where = if ($includeClosed) { '' } else { 'WHERE closed_at IS NULL' }
        return [EconomyDb]::GetInstance().Query("SELECT id,code,label,balance,created_at,closed_at FROM account $where ORDER BY CASE code WHEN 'wallet' THEN 0 ELSE 1 END, created_at, id")
    }

    [object] Open([string]$code, [string]$label) {
        if ($code -cnotmatch '^[a-z0-9][a-z0-9-]{0,23}$') {
            throw "Code invalide : minuscules, chiffres et tirets, 24 caractères maximum"
        }
        if ($code -eq 'wallet') { throw "Le code 'wallet' est réservé" }
        if ([string]::IsNullOrWhiteSpace($label)) { $label = $code }
        $bank = $this
        $this.Tx({
                if ($null -ne $bank.Get($code)) { throw "Code déjà utilisé : $code" }
                [EconomyDb]::GetInstance().Query('INSERT INTO account (code,label,balance,created_at) VALUES (@c,@l,0,@d)', @{ c = $code; l = $label.Trim(); d = [EconomyDb]::Now() }) | Out-Null
            }.GetNewClosure())
        return $this.Get($code)
    }

    [void] Rename([string]$code, [string]$label) {
        if ([string]::IsNullOrWhiteSpace($label)) { throw "Libellé vide" }
        $a = $this.GetOpen($code)
        [EconomyDb]::GetInstance().Query('UPDATE account SET label=@l WHERE id=@i', @{ l = $label.Trim(); i = $a.id }) | Out-Null
    }

    # Mouvement unique : credit si > 0, debit si < 0, 0 pour tracer un evenement.
    # allowNegative ne concerne que les debits : un credit sur un compte a decouvert passe toujours.
    [void] Post([string]$code, [long]$amount, [string]$kind, [string]$label, [string]$ref, [bool]$allowNegative) {
        $this.PostAt($code, $amount, $kind, $label, $ref, $allowNegative, [EconomyDb]::Now())
    }

    hidden [void] PostAt([string]$code, [long]$amount, [string]$kind, [string]$label, [string]$ref, [bool]$allowNegative, [string]$createdAt) {
        $bank = $this
        $this.Tx({
                $db = [EconomyDb]::GetInstance()
                # ecriture relative en premier : le verrou est pris avant toute lecture (processus concurrents)
                $db.Query('UPDATE account SET balance = balance + @a WHERE code=@c AND closed_at IS NULL', @{ a = $amount; c = $code }) | Out-Null
                $a = $bank.GetOpen($code)
                $after = [long]$a.balance
                if (-not $allowNegative -and $amount -lt 0 -and $after -lt 0) { throw "Fonds insuffisants" }
                $db.Query('INSERT INTO account_entry (account_id,amount,balance_after,kind,label,ref,created_at) VALUES (@i,@a,@b,@k,@l,@r,@d)', @{
                        i = $a.id; a = $amount; b = $after; k = $kind
                        l = $(if ($label) { $label } else { [DBNull]::Value })
                        r = $(if ($ref) { $ref } else { [DBNull]::Value })
                        d = $createdAt
                    }) | Out-Null
            }.GetNewClosure())
    }

    [void] Transfer([string]$from, [string]$to, [long]$amount, [string]$label) {
        if ($amount -le 0) { throw "Montant invalide" }
        if ($from -eq $to) { throw "Comptes identiques" }
        $ref = "transfer.$([guid]::NewGuid().ToString('N'))"
        $bank = $this
        $this.Tx({
                $bank.Post($from, - $amount, 'transfer', $label, $ref, $false)
                $bank.Post($to, $amount, 'transfer', $label, $ref, $false)
            }.GetNewClosure())
    }

    [bool] HasRef([string]$ref) {
        return ([long][EconomyDb]::GetInstance().Scalar('SELECT COUNT(*) FROM account_entry WHERE ref=@r', @{ r = $ref }) -gt 0)
    }

    [object[]] GetEntries([string]$code, [int]$limit, [int]$offset) {
        return [EconomyDb]::GetInstance().Query('SELECT e.id,e.amount,e.balance_after,e.kind,e.label,e.ref,e.created_at FROM account_entry e JOIN account a ON a.id=e.account_id WHERE a.code=@c ORDER BY e.created_at DESC, e.id DESC LIMIT @n OFFSET @o', @{ c = $code; n = $limit; o = $offset })
    }

    [void] Bind([string]$key, [string]$code) {
        $a = $this.GetOpen($code)
        [EconomyDb]::GetInstance().Query('INSERT INTO account_binding (key,account_id) VALUES (@k,@i) ON CONFLICT(key) DO UPDATE SET account_id=excluded.account_id', @{ k = $key; i = $a.id }) | Out-Null
    }

    # Compte lie a la cle s'il est ouvert, sinon wallet
    [object] Resolve([string]$key) {
        $r = [EconomyDb]::GetInstance().Query('SELECT a.id,a.code,a.label,a.balance,a.created_at,a.closed_at FROM account_binding b JOIN account a ON a.id=b.account_id WHERE b.key=@k AND a.closed_at IS NULL', @{ k = $key })
        if ($r.Count -gt 0) { return $r[0] }
        return $this.Get('wallet')
    }

    [object[]] GetHoldings([string]$code) {
        return [EconomyDb]::GetInstance().Query('SELECT h.asset,h.quantity,h.cost_basis FROM account_holding h JOIN account a ON a.id=h.account_id WHERE a.code=@c AND h.quantity > 0 ORDER BY h.asset', @{ c = $code })
    }

    # Echange cash <-> actif en une seule transaction. Cles : Account, Asset, Side (buy/sell), Quantity,
    # Price, Fee, Cash (variation signee), CostDelta, Realized, App, Ref, Label, CreatedAt (optionnel)
    [void] RecordTrade([hashtable]$t) {
        if ([string]$t.Side -cnotin 'buy', 'sell') { throw "Sens d'échange invalide : $($t.Side)" }
        if ([long]$t.Quantity -le 0) { throw "Quantité invalide" }
        if (-not $t.Asset) { throw "Actif manquant" }
        $createdAt = if ($t.CreatedAt) { [string]$t.CreatedAt } else { [EconomyDb]::Now() }
        $bank = $this
        $this.Tx({
                $db = [EconomyDb]::GetInstance()
                $bank.PostAt($t.Account, [long]$t.Cash, 'trade', $t.Label, $t.Ref, $false, $createdAt)
                $id = [long]$bank.Get($t.Account).id
                $key = @{ i = $id; s = [string]$t.Asset }
                $held = $db.Query('SELECT quantity,cost_basis FROM account_holding WHERE account_id=@i AND asset=@s', $key)
                $quantity = [long]0
                $cost = [long]0
                if ($held.Count -gt 0) {
                    $quantity = [long]$held[0].quantity
                    $cost = [long]$held[0].cost_basis
                }
                if ($t.Side -eq 'sell') {
                    if ($quantity -lt [long]$t.Quantity) { throw "Quantité détenue insuffisante" }
                    $quantity -= [long]$t.Quantity
                }
                else {
                    $quantity += [long]$t.Quantity
                }
                $cost += [long]$t.CostDelta
                if ($quantity -eq 0) {
                    $db.Query('DELETE FROM account_holding WHERE account_id=@i AND asset=@s', $key) | Out-Null
                }
                else {
                    $db.Query('INSERT INTO account_holding (account_id,asset,quantity,cost_basis) VALUES (@i,@s,@q,@c) ON CONFLICT(account_id,asset) DO UPDATE SET quantity=excluded.quantity, cost_basis=excluded.cost_basis', @{ i = $id; s = [string]$t.Asset; q = $quantity; c = $cost }) | Out-Null
                }
                $db.Query('INSERT INTO holding_entry (account_id,asset,side,quantity,price,fee,cash,cost_delta,realized,app,ref,created_at) VALUES (@i,@s,@side,@q,@p,@f,@cash,@cd,@r,@app,@ref,@d)', @{
                        i = $id; s = [string]$t.Asset; side = [string]$t.Side; q = [long]$t.Quantity
                        p = [long]$t.Price; f = [long]$t.Fee; cash = [long]$t.Cash; cd = [long]$t.CostDelta; r = [long]$t.Realized
                        app = $(if ($t.App) { [string]$t.App } else { [DBNull]::Value })
                        ref = $(if ($t.Ref) { [string]$t.Ref } else { [DBNull]::Value })
                        d = $createdAt
                    }) | Out-Null
            }.GetNewClosure())
    }

    # Filtres optionnels : Account, App, Asset, Side, Year
    [object[]] GetTrades([hashtable]$filter) {
        $columns = @{ Account = 'a.code'; App = 'h.app'; Asset = 'h.asset'; Side = 'h.side'; Year = 'substr(h.created_at,1,4)' }
        $where = @()
        $p = @{}
        if ($filter) {
            foreach ($k in $columns.Keys) {
                if ($filter[$k]) {
                    $where += "$($columns[$k]) = @$k"
                    $p[$k] = [string]$filter[$k]
                }
            }
        }
        $clause = if ($where.Count -gt 0) { 'WHERE ' + ($where -join ' AND ') } else { '' }
        $sql = "SELECT h.id,a.code AS account,h.asset,h.side,h.quantity,h.price,h.fee,h.cash,h.cost_delta,h.realized,h.app,h.ref,h.created_at FROM holding_entry h JOIN account a ON a.id=h.account_id $clause ORDER BY h.created_at DESC, h.id DESC"
        return [EconomyDb]::GetInstance().Query($sql, $p)
    }

    # Valeur des positions d'apres les evaluateurs ; un actif sans evaluateur est ignore
    [long] GetHoldingsValue([string]$code) {
        $total = [long]0
        foreach ($h in $this.GetHoldings($code)) {
            foreach ($valuer in @($global:economy_valuers.Values)) {
                $v = & $valuer ([string]$h.asset) ([long]$h.quantity)
                if ($null -ne $v) {
                    $total += [long]$v
                    break
                }
            }
        }
        return $total
    }

    [string[]] GetClosePreview([string]$code) {
        $lines = @()
        foreach ($hook in @($global:economy_close_hooks.Values)) {
            $lines += @(& $hook.Preview $code | Where-Object { $_ })
        }
        return [string[]]$lines
    }

    [void] Close([string]$code) {
        if ($code -eq 'wallet') { throw "Le wallet ne peut pas être fermé" }
        $bank = $this
        $this.Tx({
                $db = [EconomyDb]::GetInstance()
                $a = $bank.GetOpen($code)
                foreach ($hook in @($global:economy_close_hooks.Values)) {
                    & $hook.Execute $code | Out-Null
                }
                if (@($bank.GetHoldings($code)).Count -gt 0) { throw "Positions non liquidées" }
                $balance = [long]$bank.Get($code).balance
                if ($balance -ne 0) {
                    $bank.Post($code, - $balance, 'close', "Fermeture vers wallet", $null, $true)
                    $bank.Post('wallet', $balance, 'close', "Fermeture de $code", $null, $true)
                }
                $db.Query('UPDATE account SET closed_at=@d WHERE id=@i', @{ d = [EconomyDb]::Now(); i = $a.id }) | Out-Null
                $db.Query('DELETE FROM account_binding WHERE account_id=@i', @{ i = $a.id }) | Out-Null
            }.GetNewClosure())
    }

    [string[]] GetBindingKeys([string]$code) {
        $r = [EconomyDb]::GetInstance().Query('SELECT b.key FROM account_binding b JOIN account a ON a.id=b.account_id WHERE a.code=@c ORDER BY b.key', @{ c = $code })
        return [string[]]@($r | ForEach-Object { [string]$_.key })
    }
}

class BankMenu {
    static [string] Cut([string]$text, [int]$width) {
        if ($text.Length -gt $width) { return $text.Substring(0, $width - 1) + '…' }
        return $text.PadRight($width)
    }

    # $rows : @{ Code; Label; Balance; Positions; Keys }
    static [object[]] AccountLines([object[]]$rows) {
        $header = "{0,2}  {1} {2} {3,15} {4,15} {5,15}" -f 'N°', [BankMenu]::Cut('Code', 14), [BankMenu]::Cut('Libellé', 15), 'Solde', 'Positions', 'Total'
        $lines = @(@{ text = $header; color = 'Gray' })
        $n = 0
        foreach ($r in $rows) {
            $n++
            $color = if ($r.Balance -lt 0) { 'Red' } else { 'Yellow' }
            $lines += @{ segments = @(
                    @{ text = ("{0,2}  " -f $n); color = 'Yellow' }
                    @{ text = "$([BankMenu]::Cut($r.Code, 14)) "; color = 'Cyan' }
                    @{ text = "$([BankMenu]::Cut($r.Label, 15)) "; color = 'Gray' }
                    @{ text = ("{0,15} " -f [Bank]::FormatAmount($r.Balance)); color = $color }
                    @{ text = ("{0,15} " -f [Bank]::FormatAmount($r.Positions)); color = 'Magenta' }
                    @{ text = ("{0,15}" -f [Bank]::FormatAmount($r.Balance + $r.Positions)); color = 'Yellow' }
                ) }
            $tags = @()
            if ($r.Code -eq 'wallet') { $tags += 'défaut' }
            if (@($r.Keys).Count -gt 0) { $tags += "liaisons : $(@($r.Keys) -join ', ')" }
            if ($tags.Count -gt 0) {
                $lines += @{ segments = @(@{ text = '    ' }, @{ text = ($tags -join ' · '); color = 'DarkGray' }) }
            }
        }
        return $lines
    }

    static [object[]] EntryLines([object]$account, [object[]]$entries) {
        $lines = @(@{ segments = @(
                    @{ text = 'Solde : '; color = 'Gray' }
                    @{ text = [Bank]::FormatAmount($account.balance); color = 'Yellow' }
                ) })
        if (@($entries).Count -eq 0) {
            $lines += @{ text = '(aucun mouvement)'; color = 'DarkGray' }
        }
        foreach ($e in $entries) {
            $date = ([datetime]$e.created_at).ToLocalTime().ToString('dd/MM/yy HH:mm')
            $text = if ($e.label) { [string]$e.label } else { '' }
            $color = if ($e.amount -lt 0) { 'Red' } else { 'Green' }
            $lines += @{ segments = @(
                    @{ text = "$date "; color = 'DarkGray' }
                    @{ text = "$([BankMenu]::Cut([string]$e.kind, 8)) "; color = 'Cyan' }
                    @{ text = "$([BankMenu]::Cut($text, 26)) "; color = 'Gray' }
                    @{ text = ("{0,14} " -f [Bank]::FormatAmount($e.amount)); color = $color }
                    @{ text = ("{0,15}" -f [Bank]::FormatAmount($e.balance_after)); color = 'Yellow' }
                ) }
        }
        return $lines
    }

    static [string] Main([object[]]$rows) {
        $menu = @{
            title    = "BANQUE"
            subtitle = "Que souhaitez-vous faire ?"
            color    = "Yellow"
            mode     = "select"
            body     = @([BankMenu]::AccountLines($rows))
            options  = @(
                @{ key = "O"; label = "Ouvrir un compte"; command = "exit"; color = "Green" },
                @{ key = "T"; label = "Transférer"; command = "exit"; color = "Cyan" },
                @{ key = "D"; label = "Détail d'un compte (journal)"; command = "exit"; color = "Cyan" },
                @{ key = "N"; label = "Renommer un compte"; command = "exit"; color = "Yellow" },
                @{ key = "F"; label = "Fermer un compte"; command = "exit"; color = "Red" },
                @{ key = "Q"; label = "Retour"; command = "exit"; color = "DarkGray"; catchAll = $true }
            )
        }
        return $menu | ConvertTo-Json -Depth 6
    }

    static [string] Journal([object]$account, [object[]]$entries, [int]$page) {
        $menu = @{
            title    = "JOURNAL"
            subtitle = "$($account.code) - page $($page + 1)"
            color    = "Yellow"
            mode     = "select"
            body     = @([BankMenu]::EntryLines($account, $entries))
            options  = @(
                @{ key = "N"; label = "Page suivante (plus ancien)"; command = "exit"; color = "Cyan" },
                @{ key = "P"; label = "Page précédente"; command = "exit"; color = "Cyan" },
                @{ key = "Q"; label = "Retour"; command = "exit"; color = "DarkGray"; catchAll = $true }
            )
        }
        return $menu | ConvertTo-Json -Depth 6
    }

    # Une option 1..n par compte (ordre de la liste affichée)
    static [string] AccountMenu([string]$title, [object[]]$accounts) {
        $options = @()
        $n = 0
        foreach ($a in $accounts) {
            $n++
            $options += @{ key = "$n"; label = "$($a.code) — $($a.label)"; command = "exit"; color = "White" }
        }
        $options += @{ key = "Q"; label = "Annuler"; command = "exit"; color = "DarkGray"; catchAll = $true }
        $menu = @{
            title    = $title
            subtitle = "Numéro ou code du compte"
            color    = "Yellow"
            mode     = "select"
            options  = $options
        }
        return $menu | ConvertTo-Json -Depth 5
    }

    static [string] CloseMenu([object]$account, [string[]]$previewLines) {
        $body = @($previewLines | ForEach-Object { @{ text = $_; color = 'Gray' } })
        $body += @{ segments = @(
                @{ text = 'Solde actuel transféré au wallet : '; color = 'Gray' }
                @{ text = [Bank]::FormatAmount($account.balance); color = 'Yellow' }
            ) }
        if (@($previewLines).Count -gt 0) {
            $body += @{ text = 'Le produit des ventes ci-dessus est ajouté au transfert.'; color = 'DarkGray' }
        }
        $menu = @{
            title    = "FERMETURE $($account.code)"
            subtitle = "Confirmer la fermeture ?"
            color    = "Yellow"
            mode     = "select"
            body     = $body
            options  = @(
                @{ key = "O"; label = "Fermer le compte"; command = "exit"; color = "Red" },
                @{ key = "N"; label = "Annuler"; command = "exit"; color = "DarkGray"; catchAll = $true }
            )
        }
        return $menu | ConvertTo-Json -Depth 6
    }

    static [object[]] Rows() {
        $bank = [Bank]::GetInstance()
        return @($bank.List($false) | ForEach-Object {
                @{
                    Code      = [string]$_.code
                    Label     = [string]$_.label
                    Balance   = [long]$_.balance
                    Positions = $bank.GetHoldingsValue($_.code)
                    Keys      = $bank.GetBindingKeys($_.code)
                }
            })
    }

    static [void] Run() {
        $continue = $true
        while ($continue) {
            $menu = [Menu]::new([BankMenu]::Main([BankMenu]::Rows()))
            $choice = "$($menu.Show())".Trim().ToUpper()
            try {
                switch ($choice) {
                    'O' { [BankMenu]::OpenAccount() }
                    'T' { [BankMenu]::TransferFunds() }
                    'D' { [BankMenu]::ShowJournal() }
                    'N' { [BankMenu]::RenameAccount() }
                    'F' { [BankMenu]::CloseAccount() }
                    default {
                        # numéro hors bornes : l'écran reste ouvert
                        if ($choice -match '^\d+$') { [BankMenu]::Notice('Numéro invalide.', 'Red') }
                        else { $continue = $false }
                    }
                }
            }
            catch {
                Write-Host "  $($_.Exception.Message)" -ForegroundColor Red
                Start-Sleep -Milliseconds 1500
            }
        }
    }

    # Compte ouvert choisi dans la liste, par numéro ou par code ; $null si annulé
    static [object] ChooseAccount([string]$title) {
        $accounts = @([Bank]::GetInstance().List($false))
        $menu = [Menu]::new([BankMenu]::AccountMenu($title, $accounts))
        while ($true) {
            $text = "$($menu.Show())".Trim()
            if (-not $text -or $text -eq 'Q') { return $null }
            $n = 0
            if ([int]::TryParse($text, [ref]$n) -and $n -ge 1 -and $n -le $accounts.Count) { return $accounts[$n - 1] }
            $found = $accounts | Where-Object { $_.code -eq $text } | Select-Object -First 1
            if ($null -ne $found) { return $found }
            if ($text -notmatch '^\d+$') { throw "Compte introuvable : $text" }
            [BankMenu]::Notice('Numéro invalide.', 'Red')
        }
        return $null
    }

    static [void] Notice([string]$message, [string]$color) {
        Write-Host "  $message" -ForegroundColor $color
        Start-Sleep -Milliseconds 800
    }

    static [void] Done([string]$message) {
        [BankMenu]::Notice($message, 'Green')
    }

    static [void] OpenAccount() {
        $code = "$(Read-Host '  Code (minuscules, chiffres, tirets)')".Trim()
        if (-not $code) { return }
        $label = "$(Read-Host '  Libellé')".Trim()
        [Bank]::GetInstance().Open($code, $label) | Out-Null
        [BankMenu]::Done("Compte ouvert : $code")
    }

    static [void] TransferFunds() {
        $from = [BankMenu]::ChooseAccount('Compte source')
        if ($null -eq $from) { return }
        $to = [BankMenu]::ChooseAccount('Compte cible')
        if ($null -eq $to) { return }
        $amount = [Bank]::ParseAmount((Read-Host "  Montant ($($global:economy_devise))"))
        if ($null -eq $amount) { throw "Montant invalide" }
        [Bank]::GetInstance().Transfer($from.code, $to.code, $amount, "Virement $($from.code) > $($to.code)")
        [BankMenu]::Done("Transfert effectué : $([Bank]::FormatAmount($amount))")
    }

    static [void] ShowJournal() {
        $account = [BankMenu]::ChooseAccount('Compte')
        if ($null -eq $account) { return }
        $bank = [Bank]::GetInstance()
        $code = [string]$account.code
        $page = 0
        while ($true) {
            $entries = @($bank.GetEntries($code, 20, $page * 20))
            $current = $bank.Get($code)
            $menu = [Menu]::new([BankMenu]::Journal($current, $entries, $page))
            $choice = "$($menu.Show())".Trim().ToUpper()
            if ($choice -eq 'N') {
                if (@($bank.GetEntries($code, 1, ($page + 1) * 20)).Count -gt 0) { $page++ }
            }
            elseif ($choice -eq 'P') {
                if ($page -gt 0) { $page-- }
            }
            elseif ($choice -match '^\d+$') { [BankMenu]::Notice('Numéro invalide.', 'Red') }
            else { return }
        }
    }

    static [void] RenameAccount() {
        $account = [BankMenu]::ChooseAccount('Compte à renommer')
        if ($null -eq $account) { return }
        $label = "$(Read-Host '  Nouveau libellé')".Trim()
        if (-not $label) { return }
        [Bank]::GetInstance().Rename($account.code, $label)
        [BankMenu]::Done('Compte renommé')
    }

    static [void] CloseAccount() {
        $account = [BankMenu]::ChooseAccount('Compte à fermer')
        if ($null -eq $account) { return }
        if ($account.code -eq 'wallet') { throw "Le wallet ne peut pas être fermé" }
        $bank = [Bank]::GetInstance()
        $menu = [Menu]::new([BankMenu]::CloseMenu($account, $bank.GetClosePreview($account.code)))
        if ("$($menu.Show())".Trim() -ne 'O') {
            [BankMenu]::Notice('Fermeture annulée.', 'DarkGray')
            return
        }
        $bank.Close($account.code)
        [BankMenu]::Done("Compte fermé : $($account.code)")
    }
}