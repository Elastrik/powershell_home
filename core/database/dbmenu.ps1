class DatabaseMenu {

    # --- Helpers statiques ---

    static [hashtable] Opt([string] $key, [string] $label, [string] $color) {
        return @{ key = $key; label = $label; command = 'exit'; color = $color }
    }

    # Mode select : saisie sur la ligne, le menu renvoie <key><saisie>
    static [hashtable] InputOpt([string] $key, [string] $label, [string] $color) {
        return @{ key = $key; label = $label; command = 'exit'; color = $color; input = $true }
    }

    static [hashtable] Back([string] $label) {
        return @{ key = 'Q'; label = $label; command = 'exit'; color = 'Gray'; catchAll = $true }
    }

    # Message affiché le temps d'être lu avant le redessin du menu
    static [void] Notice([string] $text, [string] $color) {
        Write-Host $text -ForegroundColor $color
        Start-Sleep -Milliseconds 800
    }

    static [void] Pause() {
        Read-Host 'Entrée pour continuer' | Out-Null
    }

    # --- Éléments de body ---

    # Ligne « libellé : valeur » ; libellés alignés par l'appelant
    static [hashtable] FieldLine([string] $label, [string] $value) {
        return @{ segments = @(
            @{ text = $label; color = 'Gray' }
            @{ text = ' : '; color = 'DarkGray' }
            @{ text = $value; color = 'Cyan' }
        ) }
    }

    # Tableau de résultats ; $limit > 0 borne le nombre de lignes affichées
    static [object[]] RowsLines([object[]] $rows, [int] $limit) {
        if ($null -eq $rows -or $rows.Count -eq 0) {
            return @(@{ text = 'Aucun résultat.'; color = 'Yellow' })
        }

        $data = $rows
        $title = "Résultats : $($rows.Count) ligne(s)"
        if ($limit -gt 0 -and $rows.Count -gt $limit) {
            $data = $rows[0..($limit - 1)]
            $title += " — $limit affichée(s)"
        }

        $width = 80
        try {
            if ([Console]::WindowWidth -gt 0) { $width = [math]::Max(40, [Console]::WindowWidth - 6) }
        }
        catch { }

        # Sans les séquences ANSI des en-têtes : elles fausseraient la largeur du cadre
        $table = ($data | Format-Table -AutoSize | Out-String -Width $width) -replace '\e\[[0-9;]*m', ''

        $lines = [System.Collections.Generic.List[object]]::new()
        $lines.Add(@{ text = $title; color = 'Cyan' })
        foreach ($line in ($table.Trim("`r", "`n") -split '\r?\n')) {
            $lines.Add(@{ text = $line.TrimEnd(); color = 'White' })
        }
        return $lines.ToArray()
    }

    # --- Constructeurs de menus JSON ---

    static [string] GetSettingsJson() {
        $body = @(
            [DatabaseMenu]::FieldLine('Répertoire des bases', [string]$global:database_menu_dir)
            [DatabaseMenu]::FieldLine("Lignes d'aperçu     ", [string]$global:database_menu_preview)
            [DatabaseMenu]::FieldLine('Verbose             ', [string]$global:database_menu_verbose)
            [DatabaseMenu]::FieldLine('Attente verrou (s)  ', [string]$global:database_query_timeout)
        )

        $opts = [System.Collections.Generic.List[hashtable]]::new()
        $opts.Add([DatabaseMenu]::InputOpt('D', 'Changer le répertoire', 'White'))
        $opts.Add([DatabaseMenu]::InputOpt('N', "Changer les lignes d'aperçu", 'White'))
        $opts.Add([DatabaseMenu]::Opt('V', 'Basculer verbose', 'White'))
        $opts.Add([DatabaseMenu]::InputOpt('T', "Changer l'attente verrou (1-600 s)", 'White'))
        $opts.Add([DatabaseMenu]::Opt('R', 'Réinitialiser les valeurs par défaut', 'Yellow'))
        $opts.Add([DatabaseMenu]::Back('Retour'))
        $menu = @{ title = '~~ BASES DE DONNÉES ~~'; subtitle = 'Paramétrage'; color = 'DarkCyan'; mode = 'select'; body = $body; options = $opts.ToArray() }
        return ($menu | ConvertTo-Json -Depth 6)
    }

    static [string] GetMainJson([string[]] $dbs, [string] $dir) {
        $body = [System.Collections.Generic.List[object]]::new()
        $body.Add([DatabaseMenu]::FieldLine('Répertoire', $dir))
        $body.Add([DatabaseMenu]::FieldLine('Bases     ', [string]$dbs.Count))
        if ($dbs.Count -eq 0) {
            $body.Add(@{ text = '(aucune base — C pour en créer une)'; color = 'DarkGray' })
        }

        $opts = [System.Collections.Generic.List[hashtable]]::new()
        $i = 0
        foreach ($db in $dbs) {
            $i++
            $opts.Add([DatabaseMenu]::Opt([string]$i, $db, 'White'))
        }
        $opts.Add([DatabaseMenu]::Opt('C', 'Créer une base', 'Green'))
        $opts.Add([DatabaseMenu]::Opt('R', 'Requête libre', 'Cyan'))
        $opts.Add([DatabaseMenu]::Opt('P', 'Paramétrage', 'DarkCyan'))
        $opts.Add([DatabaseMenu]::Back('Quitter'))
        $menu = @{ title = '~~ BASES DE DONNÉES ~~'; subtitle = 'Menu principal'; color = 'DarkCyan'; mode = 'select'; body = $body.ToArray(); options = $opts.ToArray() }
        return ($menu | ConvertTo-Json -Depth 6)
    }

    static [string] GetDbChoiceJson([string[]] $dbs) {
        $opts = [System.Collections.Generic.List[hashtable]]::new()
        $i = 0
        foreach ($db in $dbs) {
            $i++
            $opts.Add([DatabaseMenu]::Opt([string]$i, $db, 'White'))
        }
        $opts.Add([DatabaseMenu]::Back('Annuler'))
        $menu = @{ title = '~~ BASES DE DONNÉES ~~'; subtitle = 'Choisir une base'; color = 'DarkCyan'; mode = 'select'; options = $opts.ToArray() }
        return ($menu | ConvertTo-Json -Depth 6)
    }

    static [string] GetTablesJson([string[]] $tables, [string] $dbName) {
        $body = [System.Collections.Generic.List[object]]::new()
        $body.Add([DatabaseMenu]::FieldLine('Base  ', $dbName))
        $body.Add([DatabaseMenu]::FieldLine('Tables', [string]$tables.Count))
        if ($tables.Count -eq 0) {
            $body.Add(@{ text = '(aucune table)'; color = 'DarkGray' })
        }

        $opts = [System.Collections.Generic.List[hashtable]]::new()
        $i = 0
        foreach ($t in $tables) {
            $i++
            $opts.Add([DatabaseMenu]::Opt([string]$i, $t, 'White'))
        }
        $opts.Add([DatabaseMenu]::Back('Retour'))
        $menu = @{ title = '~~ BASES DE DONNÉES ~~'; subtitle = "Tables : $dbName"; color = 'DarkCyan'; mode = 'select'; body = $body.ToArray(); options = $opts.ToArray() }
        return ($menu | ConvertTo-Json -Depth 6)
    }

    # Écran de lignes : aperçu de table ou résultat SELECT
    static [string] GetRowsJson([string] $subtitle, [object[]] $rows, [int] $limit) {
        $body = [DatabaseMenu]::RowsLines($rows, $limit)
        $opts = @([DatabaseMenu]::Back('Retour'))
        $menu = @{ title = '~~ BASES DE DONNÉES ~~'; subtitle = $subtitle; color = 'DarkCyan'; mode = 'select'; body = $body; options = $opts }
        return ($menu | ConvertTo-Json -Depth 6)
    }
}
