# Ecrans JSON dynamiques du scheduler (pattern guide core/menu §6).
# La navigation (boucles) est geree dans config/functions.ps1 : Show() ne re-boucle pas sur le parent.
# Toutes les options ont la commande "back" : la fonction appelante lit la touche retournee par Show().

class SchedulerMenu {

    static [string] FmtDate([object] $v) {
        $t = [JobSchedule]::Str($v)
        if ($t -eq '') { return '-' }
        if ($t.Length -gt 16) { $t = $t.Substring(0, 16) }
        return $t.Replace('T', ' ')
    }

    static [string] Main() {
        $info = $null
        $task = $null
        $otherCount = 0
        try { $task = [SchedulerTask]::New(); $info = $task.GetInfo() } catch { $info = $null }
        try { $otherCount = @([SchedulerTask]::ListOthers()).Count } catch { $otherCount = 0 }
        $store = [SchedulerStore]::New($global:scheduler_db)
        $count = 0
        try { $count = @($store.GetJobs()).Count } finally { $store.Close() }

        $taskName = $global:scheduler_task_name
        $exists = ($null -ne $info) -and $info.Exists
        $foreign = ($null -ne $info) -and $info.Foreign

        if (-not $exists) {
            $state = 'ABSENTE'
            $stateColor = 'DarkGray'
        }
        elseif ($foreign) {
            $sameRunner = [SchedulerTask]::SamePath($info.RunnerPath, $task.RunnerPath)
            if ($sameRunner) { $state = 'AUTRE PROFIL' } else { $state = 'AUTRE INSTALLATION' }
            $stateColor = 'Red'
        }
        elseif ($info.Active) {
            $state = 'ACTIF'
            $stateColor = 'Green'
        }
        else {
            $state = 'INACTIF'
            $stateColor = 'DarkGray'
        }

        $options = @()
        if ($exists -and -not $foreign) {
            $toggle = if ($info.Active) { 'Desactiver le scheduler' } else { 'Activer le scheduler' }
            $toggleColor = if ($info.Active) { 'Green' } else { 'DarkGray' }
            $options += @{ key = "1"; label = $toggle; command = "back"; color = $toggleColor }
        }
        if ($exists) {
            $options += @{ key = "I"; label = "Desinscrire la tache Windows"; command = "back"; color = "Red" }
        }
        else {
            $options += @{ key = "I"; label = "Inscrire la tache Windows"; command = "back"; color = "White" }
        }
        $options += @{ key = "N"; label = "Nom de la tache"; command = "back"; color = "White" }
        if ($otherCount -gt 0) {
            $options += @{ key = "T"; label = "Taches PSH detectees ($otherCount)"; command = "back"; color = "Yellow" }
        }
        $options += @(
            @{ key = "2"; label = "Liste des jobs"; command = "back"; color = "White" },
            @{ key = "3"; label = "Ajouter un job"; command = "back"; color = "White" },
            @{ key = "4"; label = "Parametrage"; command = "back"; color = "White" },
            @{ key = "Q"; label = "Quitter"; command = "back"; color = "Gray" }
        )

        $menu = @{
            title    = "~~ SCHEDULER ~~"
            subtitle = "Tache : $taskName | $state | $count job(s)"
            color    = $stateColor
            options  = $options
        }
        return $menu | ConvertTo-Json -Depth 5
    }

    static [string] TaskList() {
        $others = @([SchedulerTask]::ListOthers())
        $options = @()
        $i = 0
        foreach ($o in $others) {
            $i++
            $state = if ($o.Active) { 'ACTIF' } else { 'INACTIF' }
            $color = if ($o.Class -eq 'orpheline') { 'Yellow' } else { 'Gray' }
            $runner = if ($o.RunnerPath) { $o.RunnerPath } else { '(illisible)' }
            $label = "$($o.Name) | $($o.Class) | profil $($o.TaskProfile) | $state | $runner"
            $options += @{ key = [string]$i; label = $label; command = "back"; color = $color }
        }
        $options += @{ key = "*"; label = "Retour (autre touche)"; catchAll = $true; command = "back"; color = "Gray" }

        $menu = @{
            title    = "~~ SCHEDULER : TACHES DETECTEES ~~"
            subtitle = "$($others.Count) tache(s) - saisir le numero pour desinscrire"
            color    = "Cyan"
            options  = $options
        }
        return $menu | ConvertTo-Json -Depth 5
    }

    static [string] JobList() {
        $store = [SchedulerStore]::New($global:scheduler_db)
        $jobs = @()
        try { $jobs = @($store.GetJobs()) } finally { $store.Close() }

        $options = @()
        foreach ($j in $jobs) {
            $s = [JobSchedule]::FromRow($j)
            $on = ([int]$j.enabled -eq 1)
            $state = 'INACTIF'
            $color = 'DarkGray'
            if ($on) { $state = 'ACTIF'; $color = 'Green' }
            $last = [JobSchedule]::Str($j.last_status)
            if ($last -eq '') { $last = '-' }
            $label = "$($j.name) | $($s.ToText()) | prochain : $([SchedulerMenu]::FmtDate($j.next_run)) | dernier : $last | $state"
            $options += @{ key = [string]$j.id; label = $label; command = "back"; color = $color }
        }
        $options += @{ key = "*"; label = "Retour (autre touche)"; catchAll = $true; command = "back"; color = "Gray" }

        $menu = @{
            title    = "~~ SCHEDULER : JOBS ~~"
            subtitle = "$($jobs.Count) job(s) - saisir l'ID pour le detail"
            color    = "Cyan"
            options  = $options
        }
        return $menu | ConvertTo-Json -Depth 5
    }

    static [string] JobDetail([int] $id) {
        $store = [SchedulerStore]::New($global:scheduler_db)
        $j = $null
        try { $j = $store.GetJob($id) } finally { $store.Close() }
        if ($null -eq $j) { throw "Job introuvable : id $id." }

        $s = [JobSchedule]::FromRow($j)
        $on = ([int]$j.enabled -eq 1)
        $state = 'INACTIF'
        $color = 'DarkGray'
        $toggle = 'Activer'
        if ($on) { $state = 'ACTIF'; $color = 'Green'; $toggle = 'Desactiver' }
        $last = [JobSchedule]::Str($j.last_status)
        if ($last -eq '') { $last = '-' }
        if ([int]$j.running -eq 1) { $last = "$last (en cours)" }

        $menu = @{
            title    = "~~ JOB #$($j.id) : $($j.name) [$state] ~~"
            subtitle = "$($s.ToText()) | prochain : $([SchedulerMenu]::FmtDate($j.next_run)) | dernier : $last"
            color    = $color
            options  = @(
                @{ key = "E"; label = "$toggle le job"; command = "back"; color = "White" },
                @{ key = "M"; label = "Modifier"; command = "back"; color = "White" },
                @{ key = "R"; label = "Executer maintenant"; command = "back"; color = "White" },
                @{ key = "H"; label = "Historique (10 derniers runs)"; command = "back"; color = "White" },
                @{ key = "S"; label = "Supprimer"; command = "back"; color = "Red" },
                @{ key = "*"; label = "Retour (autre touche)"; catchAll = $true; command = "back"; color = "Gray" }
            )
        }
        return $menu | ConvertTo-Json -Depth 5
    }

    static [string] Settings() {
        $cur = if ([string]::IsNullOrWhiteSpace($global:scheduler_logs)) { '(defaut)' } else { $global:scheduler_logs }
        $menu = @{
            title    = "~~ SCHEDULER : PARAMETRAGE ~~"
            subtitle = "Repertoire des logs : $cur"
            color    = "Cyan"
            options  = @(
                @{ key = "L"; label = "Changer le repertoire des logs"; command = "back"; color = "White" },
                @{ key = "R"; label = "Reinitialiser (defaut)";         command = "back"; color = "White" },
                @{ key = "*"; label = "Retour (autre touche)"; catchAll = $true; command = "back"; color = "Gray" }
            )
        }
        return $menu | ConvertTo-Json -Depth 5
    }
}
