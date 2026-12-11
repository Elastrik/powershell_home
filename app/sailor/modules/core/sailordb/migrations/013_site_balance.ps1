@{
    Version = 13
    Name    = 'site_balance'
    Up      = {
        param([SailorDb]$db)

        # solde du chantier (en monnaie), credite au dechargement, encaisse au chantier
        # aucune reprise : hold_value / hold_files des bateaux restent en place, ignores
        $siteCols = @($db.Query('PRAGMA table_info(fleet_site)') | ForEach-Object { [string]$_.name })
        if ($siteCols -notcontains 'balance') {
            $db.Query('ALTER TABLE fleet_site ADD COLUMN balance INTEGER NOT NULL DEFAULT 0') | Out-Null
        }

        $siteCols = @($db.Query('PRAGMA table_info(fleet_site)') | ForEach-Object { [string]$_.name })
        return ($siteCols -contains 'balance')
    }
}
