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
        $active = $false
        $count = 0
        try { $active = ([SchedulerTask]::New()).IsActive() } catch { $active = $false }
        $store = [SchedulerStore]::New($global:scheduler_db)
        try { $count = @($store.GetJobs()).Count } finally { $store.Close() }

        $state = 'INACTIF'
        $color = 'DarkGray'
        $toggle = 'Activer le scheduler'
        if ($active) {
            $state = 'ACTIF'
            $color = 'Green'
            $toggle = 'Desactiver le scheduler'
        }
        $menu = @{
            title    = "~~ SCHEDULER ~~"
            subtitle = "Etat : $state | $count job(s)"
            color    = $color
            options  = @(
                @{ key = "1"; label = $toggle; command = "back"; color = $color },
                @{ key = "2"; label = "Liste des jobs"; command = "back"; color = "White" },
                @{ key = "3"; label = "Ajouter un job"; command = "back"; color = "White" },
                @{ key = "Q"; label = "Quitter"; command = "back"; color = "Gray" }
            )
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
}
