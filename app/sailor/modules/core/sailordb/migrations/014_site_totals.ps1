@{
    Version = 14
    Name    = 'site_totals'
    Up      = {
        param([SailorDb]$db)

        # compteurs cumules du chantier (fichiers / valeur dechargee), jamais remis a 0
        # aucune reprise : les chantiers existants demarrent a 0
        foreach ($col in @('files_total', 'value_total')) {
            $siteCols = @($db.Query('PRAGMA table_info(fleet_site)') | ForEach-Object { [string]$_.name })
            if ($siteCols -notcontains $col) {
                $db.Query("ALTER TABLE fleet_site ADD COLUMN $col INTEGER NOT NULL DEFAULT 0") | Out-Null
            }
        }

        $siteCols = @($db.Query('PRAGMA table_info(fleet_site)') | ForEach-Object { [string]$_.name })
        return (($siteCols -contains 'files_total') -and ($siteCols -contains 'value_total'))
    }
}