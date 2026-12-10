@{
    Version = 7
    Name    = 'bank'
    Up      = {
        param([EconomyDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS account (id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, label TEXT NOT NULL, balance INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL, closed_at TEXT NULL);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS account_entry (id INTEGER PRIMARY KEY, account_id INTEGER NOT NULL, amount INTEGER NOT NULL, balance_after INTEGER NOT NULL, kind TEXT NOT NULL, label TEXT, ref TEXT, created_at TEXT NOT NULL);") | Out-Null
        $db.Query("CREATE INDEX IF NOT EXISTS ix_account_entry_account ON account_entry (account_id);") | Out-Null
        $db.Query("CREATE INDEX IF NOT EXISTS ix_account_entry_ref ON account_entry (ref);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS account_holding (account_id INTEGER NOT NULL, asset TEXT NOT NULL, quantity INTEGER NOT NULL, cost_basis INTEGER NOT NULL, PRIMARY KEY (account_id, asset));") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS holding_entry (id INTEGER PRIMARY KEY, account_id INTEGER NOT NULL, asset TEXT NOT NULL, side TEXT NOT NULL, quantity INTEGER NOT NULL, price INTEGER NOT NULL, fee INTEGER NOT NULL, cash INTEGER NOT NULL, cost_delta INTEGER NOT NULL, realized INTEGER NOT NULL, app TEXT, ref TEXT, created_at TEXT NOT NULL);") | Out-Null
        $db.Query("CREATE INDEX IF NOT EXISTS ix_holding_entry_account ON holding_entry (account_id);") | Out-Null
        $db.Query("CREATE INDEX IF NOT EXISTS ix_holding_entry_app ON holding_entry (app);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS account_binding (key TEXT PRIMARY KEY, account_id INTEGER NOT NULL);") | Out-Null

        # reprise du solde : la table wallet reste en place mais n'est plus utilisee ensuite
        $old = $db.Scalar('SELECT valeur FROM wallet WHERE id=1')
        if ($null -eq $old) { $old = $global:economy_wallet_start }
        $balance = [long]$old * [long]$global:economy_minor_units
        $now = [EconomyDb]::Now()
        $db.Query("INSERT OR IGNORE INTO account (code,label,balance,created_at) VALUES ('wallet','Wallet',@b,@c)", @{ b = $balance; c = $now }) | Out-Null
        if ([int]$db.Scalar('SELECT changes()') -eq 1) {
            $id = [long]$db.Scalar("SELECT id FROM account WHERE code='wallet'")
            $db.Query("INSERT INTO account_entry (account_id,amount,balance_after,kind,label,created_at) VALUES (@i,@b,@b,'open','Reprise du wallet',@c)", @{ i = $id; b = $balance; c = $now }) | Out-Null
        }

        $check = $db.Scalar("SELECT balance FROM account WHERE code='wallet'")
        return ($null -ne $check -and [long]$check -eq $balance)
    }
}
