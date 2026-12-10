@{
    Version = 15
    Name    = 'drop_economy'
    Up      = {
        param([SailorDb]$db)

        # Les 7 tables wallet / bag / item / marchand appartiennent desormais a economy.sqlite
        # (SFD wallet-core-extraction, lot 7). Garde : ne rien supprimer tant que economy n'a pas
        # fini sa reprise (migration economy 006 => user_version >= 6).
        if (-not ('EconomyDb' -as [type])) {
            Write-Host "[SailorDb] migration 15 : core economy requis (a placer dans core.txt)" -ForegroundColor Red
            return $false
        }
        $eco = [EconomyDb]::GetInstance()
        if ([int]$eco.Scalar('PRAGMA user_version;') -lt 6) { return $false }

        # ordre impose par les cles etrangeres (bag_item et merchant_stock referencent item)
        foreach ($t in @('bag_item', 'merchant_stock', 'item', 'item_effect', 'wallet_metadata', 'wallet', 'bag_state')) {
            $db.Query("DROP TABLE IF EXISTS $t;") | Out-Null
        }

        return ([int]$db.Scalar("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name IN ('item_effect','item','wallet','wallet_metadata','bag_item','bag_state','merchant_stock')") -eq 0)
    }
}
