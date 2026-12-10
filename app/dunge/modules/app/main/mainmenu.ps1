class DungeMenu {

    static [object[]] MainLines([object] $row, [object] $player, [object] $floor, [long] $yen) {
        $lines = @([PauseMenu]::FieldLine('Solde', "$yen $($global:economy_devise)", 'Yellow'))
        if ($null -eq $row) {
            $lines += [PauseMenu]::Seg('Aucun run en cours', 'DarkGray')
        }
        else {
            $lines += [PauseMenu]::FieldLine('Run en cours', "$($floor.path) — étage $([int]$row.floors_cleared + 1)/$($row.floors_target) — $($player.Hp)/$($player.HpMax) PV", 'Cyan')
        }
        return $lines
    }

    static [void] Run() {
        while ($true) {
            $run = [DungeRun]::Active()
            $row = $null
            $player = $null
            $floor = $null
            if ($run) {
                $row = $run.Row()
                $player = $run.Player()
                $floor = $run.CurrentFloor()
            }
            $options = @([PauseMenu]::Opt('1', 'Nouveau run', 'Green'))
            if ($run) { $options += [PauseMenu]::Opt('2', 'Reprendre', 'Green') }
            $options += [PauseMenu]::Opt('3', 'Boutique méta', 'DarkYellow')
            $options += [PauseMenu]::Opt('4', 'Records', 'Cyan')
            $options += [PauseMenu]::Opt('5', 'Réglages', 'White')
            if ($run) { $options += [PauseMenu]::Opt('6', 'Abandonner le run actif', 'DarkGray') }
            $options += [PauseMenu]::CatchAll('Q', 'Quitter', 'Gray')

            $body = [DungeMenu]::MainLines($row, $player, $floor, [Wallet]::GetInstance().valeur)
            $choice = [PauseMenu]::Ask([PauseMenu]::Json('~~ DUNGE ~~', 'Chaque dossier est un étage', $body, $options))

            if ($choice -eq 'Q') { return }
            if ($choice -eq '1') {
                if ([DungeMenu]::NewRun($run)) { return }
            }
            elseif ($choice -eq '2') {
                if ([DungeMenu]::Play($run)) { return }
            }
            elseif ($choice -eq '3') {
                Show-Merchant -Category dunge -App dunge
            }
            elseif ($choice -eq '4') { [DungeMenu]::Records() }
            elseif ($choice -eq '5') { [DungeMenu]::Settings() }
            elseif ($choice -eq '6') {
                if ([DungeMenu]::Confirm('Abandonner le run en cours ?')) {
                    $run.Abandon()
                    [PauseMenu]::Notice('Run abandonné.', 'DarkGray')
                }
            }
        }
    }

    # --- Confirmation ---

    static [string] ConfirmJson([string] $question) {
        $options = @(
            [PauseMenu]::Opt('O', 'Confirmer', 'Yellow')
            [PauseMenu]::CatchAll('N', 'Annuler', 'Gray')
        )
        return [PauseMenu]::Json('~~ CONFIRMATION ~~', 'Action définitive', @([PauseMenu]::Seg($question, 'Red')), $options)
    }

    static [bool] Confirm([string] $question) {
        return ([PauseMenu]::Ask([DungeMenu]::ConfirmJson($question)) -eq 'O')
    }

    # $true : run quitte en cours de route (retour au prompt)
    static [bool] Play([DungeRun] $run) {
        [FloorMenu]::Run($run)
        return ($run.Row().status -eq 'active')
    }

    static [bool] NewRun([DungeRun] $active) {
        if ($active -and -not [DungeMenu]::Confirm('Abandonner le run en cours ?')) { return $false }
        $default = [DungeSettings]::Get('start_dir')
        $typed = Read-Host "  Dossier de départ [$default]"
        if ([string]::IsNullOrWhiteSpace($typed)) { $typed = $default }
        $dir = dunge_ResolveDir $typed
        $run = if ($dir) { [DungeRun]::Create($dir) } else { $null }
        if ($null -eq $run) {
            [PauseMenu]::Notice("Dossier introuvable ou illisible : $typed", 'Red')
            return $false
        }
        return [DungeMenu]::Play($run)
    }

    # --- Records (calcules sur la table run) ---

    static [string] Duration([object] $seconds) {
        if ($null -eq $seconds -or $seconds -is [DBNull]) { return '—' }
        $t = [timespan]::FromSeconds([double]$seconds)
        return '{0}:{1:00}:{2:00}' -f [int][math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds
    }

    static [object[]] RecordsLines() {
        $db = [DungeDb]::GetInstance()
        $seconds = "CAST((julianday(ended_at) - julianday(started_at)) * 86400 AS INTEGER)"
        $last = $db.Query("SELECT status, floors_cleared, floors_target, kills, octets_earned, yen_earned, started_at, $seconds AS seconds FROM run ORDER BY id DESC LIMIT 10")
        $t = $db.Query("SELECT COUNT(*) AS runs, COALESCE(SUM(status='won'),0) AS won, COALESCE(SUM(status='dead'),0) AS dead,
            COALESCE(MAX(floors_cleared),0) AS best_floors, COALESCE(MAX(kills),0) AS best_kills, COALESCE(MAX(octets_earned),0) AS best_octets,
            COALESCE(MAX(yen_earned),0) AS best_yen, COALESCE(SUM(kills),0) AS kills, COALESCE(SUM(yen_earned),0) AS yen,
            SUM($seconds) AS seconds, MIN(CASE WHEN status='won' THEN $seconds END) AS fastest FROM run")[0]

        if ([int]$t.runs -eq 0) { return @([PauseMenu]::Seg('Aucun run.', 'DarkGray')) }

        $lines = @([PauseMenu]::Seg('Derniers runs', 'Gray'))
        $status = @{ active = 'en cours'; won = 'victoire'; dead = 'mort'; abandoned = 'abandon' }
        foreach ($r in $last) {
            $date = ([datetime]$r.started_at).ToLocalTime().ToString('dd/MM HH:mm')
            $color = if ($r.status -eq 'won') { 'Green' } else { 'White' }
            $text = "{0}  {1,-9} étages {2}/{3}  kills {4}  octets {5}  {6} {7}  {8}" -f $date, $status[[string]$r.status],
                $r.floors_cleared, $r.floors_target, $r.kills, $r.octets_earned, $global:economy_devise, $r.yen_earned, [DungeMenu]::Duration($r.seconds)
            $lines += [PauseMenu]::Seg($text, $color)
        }
        $lines += [PauseMenu]::Separator()
        $lines += [PauseMenu]::FieldLine('Meilleurs', "étages $($t.best_floors), kills $($t.best_kills), octets $($t.best_octets), $($global:economy_devise) $($t.best_yen), victoire la plus rapide $([DungeMenu]::Duration($t.fastest))", 'Magenta')
        $lines += [PauseMenu]::FieldLine('Totaux   ', "$($t.runs) runs, $($t.won) victoires, $($t.dead) morts, $($t.kills) kills, $($global:economy_devise) $($t.yen), durée $([DungeMenu]::Duration($t.seconds))", 'Cyan')
        return $lines
    }

    static [string] RecordsJson() {
        $options = @([PauseMenu]::CatchAll('Q', 'Retour', 'Gray'))
        return [PauseMenu]::Json('~~ RECORDS ~~', 'Derniers runs et meilleurs scores', [DungeMenu]::RecordsLines(), $options)
    }

    static [void] Records() {
        [PauseMenu]::Ask([DungeMenu]::RecordsJson()) | Out-Null
    }

    # --- Reglages ---

    static [void] Settings() {
        while ($true) {
            $keys = [DungeSettings]::Keys
            $options = @()
            for ($i = 0; $i -lt $keys.Count; $i++) {
                $options += [PauseMenu]::Opt("$($i + 1)", "$($keys[$i].PadRight(16)) $([DungeSettings]::Get($keys[$i]))", 'White')
            }
            $options += [PauseMenu]::Opt('P', 'Purger le journal des anciens runs', 'Yellow')
            $options += [PauseMenu]::CatchAll('Q', 'Retour', 'Gray')
            $choice = [PauseMenu]::Ask([PauseMenu]::Json('~~ RÉGLAGES ~~', "Saisie libre, '-' = valeur par défaut", @(), $options))

            if ($choice -eq 'Q') { break }
            if ($choice -eq 'P') {
                dunge_PurgeLog ([DungeSettings]::Int('log_keep_runs'))
                [PauseMenu]::Notice('Journal purgé.', 'Green')
                continue
            }
            $key = $keys[[int]$choice - 1]
            $typed = Read-Host "  $key (Entrée = inchangé)"
            if ([string]::IsNullOrWhiteSpace($typed)) { continue }
            if ($typed.Trim() -eq '-') {
                [DungeSettings]::Reset($key)
                continue
            }
            $value = [DungeSettings]::Normalize($key, $typed)
            if ($null -eq $value) {
                [PauseMenu]::Notice("Valeur inutilisable pour $key.", 'Red')
                continue
            }
            [DungeSettings]::Set($key, [string]$value)
        }
    }
}
