# Fonctions du scheduler. Chaque fonction ouvre et ferme son SchedulerStore.
# Les fonctions renvoient des objets et n'affichent rien, sauf Start-SchedulerMenu et ses helpers sched_*.

function sched_OpenStore {
    return [SchedulerStore]::New($global:scheduler_db)
}

# valeur SQL -> $null si DBNull
function sched_Val {
    param($Value)
    if ($null -eq $Value -or $Value -is [System.DBNull]) { return $null }
    return $Value
}

# ligne SQL (snake_case) -> hashtable de saisie (PascalCase) acceptee par AddJob / UpdateJob
function sched_RowToInput {
    param($Row)
    return @{
        Id              = [int]$Row.id
        Name            = [string]$Row.name
        ScriptPath      = [string]$Row.script_path
        Arguments       = [string](sched_Val $Row.arguments)
        ScheduleType    = [string]$Row.schedule_type
        IntervalMinutes = sched_Val $Row.interval_minutes
        AtTime          = sched_Val $Row.at_time
        DaysOfWeek      = sched_Val $Row.days_of_week
        RunAt           = sched_Val $Row.run_at
        MaxMinutes      = [int]$Row.max_minutes
        Enabled         = ([int]$Row.enabled -eq 1)
    }
}

function sched_StartJobRun {
    param([int]$Id)
    $pwsh = (Get-Process -Id $PID).Path
    $jobrun = Join-Path $global:core_scheduler 'jobrun.ps1'
    $argLine = "-NoProfile -NonInteractive -File `"$jobrun`" -ProfileName `"$($global:profile_name)`" -JobId $Id"
    return Start-Process -FilePath $pwsh -ArgumentList $argLine -WindowStyle Hidden -PassThru
}

# --- etat du scheduler (tache Windows) ---

function Enable-Scheduler {
    [CmdletBinding()]
    param()
    $task = [SchedulerTask]::New()
    $task.Enable()
    return $task.GetInfo()
}

function Disable-Scheduler {
    [CmdletBinding()]
    param()
    $task = [SchedulerTask]::New()
    $task.Disable()
    return $task.GetInfo()
}

# desinscrit la tache Windows quand plus aucun job n'existe ; une tache etrangere est conservee
function Remove-SchedulerIdleTask {
    [CmdletBinding()]
    param()
    $count = 0
    if (Test-Path -LiteralPath $global:scheduler_db -PathType Leaf) {
        $store = sched_OpenStore
        try { $count = @($store.GetJobs()).Count } finally { $store.Close() }
    }
    $task = [SchedulerTask]::New()
    $info = $task.GetInfo()
    $remove = ($count -eq 0 -and $info.Exists -and -not $info.Foreign)
    if ($remove) { $task.Remove() }
    return [pscustomobject]@{ TaskName = $info.TaskName; JobCount = $count; Exists = $info.Exists; Foreign = $info.Foreign; Removed = $remove }
}

function Get-SchedulerStatus {
    [CmdletBinding()]
    param()
    $info = ([SchedulerTask]::New()).GetInfo()
    $store = sched_OpenStore
    try { $jobs = @($store.GetJobs()) } finally { $store.Close() }
    $enabled = @($jobs | Where-Object { [int]$_.enabled -eq 1 })
    $next = $enabled | Where-Object { -not [string]::IsNullOrEmpty([string](sched_Val $_.next_run)) } | Sort-Object next_run | Select-Object -First 1
    return [pscustomobject]@{
        TaskName    = $info.TaskName
        Active      = $info.Active
        State       = $info.State
        LastTick    = $info.LastRunTime
        NextTick    = $info.NextRunTime
        JobCount    = $jobs.Count
        ActiveJobs  = $enabled.Count
        NextJobName = if ($next) { $next.name } else { $null }
        NextJobRun  = if ($next) { $next.next_run } else { $null }
        RunnerPath  = $info.RunnerPath
        Foreign     = $info.Foreign
    }
}

# --- jobs ---

function Add-SchedulerJob {
    [CmdletBinding(DefaultParameterSetName = 'Interval')]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$ScriptPath,
        [string]$Arguments = '',
        [Parameter(Mandatory, ParameterSetName = 'Interval')][int]$Interval,
        [Parameter(Mandatory, ParameterSetName = 'Daily')][string]$Daily,
        [Parameter(Mandatory, ParameterSetName = 'Weekly')][int[]]$Weekly,
        [Parameter(Mandatory, ParameterSetName = 'Weekly')][string]$At,
        [Parameter(Mandatory, ParameterSetName = 'Once')][datetime]$Once,
        [int]$MaxMinutes = $global:scheduler_default_max_minutes,
        [switch]$Disabled
    )
    $job = @{
        Name         = $Name
        ScriptPath   = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ScriptPath)
        Arguments    = $Arguments
        MaxMinutes   = $MaxMinutes
        Enabled      = (-not $Disabled)
    }
    switch ($PSCmdlet.ParameterSetName) {
        'Interval' { $job.ScheduleType = 'interval'; $job.IntervalMinutes = $Interval }
        'Daily' { $job.ScheduleType = 'daily'; $job.AtTime = $Daily }
        'Weekly' { $job.ScheduleType = 'weekly'; $job.DaysOfWeek = $Weekly; $job.AtTime = $At }
        'Once' { $job.ScheduleType = 'once'; $job.RunAt = $Once }
    }
    $store = sched_OpenStore
    try {
        $id = $store.AddJob($job)
        return $store.GetJob($id)
    }
    finally { $store.Close() }
}

function Get-SchedulerJob {
    [CmdletBinding()]
    param(
        [int]$Id,
        [string]$Name
    )
    $store = sched_OpenStore
    try {
        if ($PSBoundParameters.ContainsKey('Id')) { $jobs = @($store.GetJob($Id)) }
        elseif ($Name) { $jobs = @($store.GetJobByName($Name)) }
        else { $jobs = @($store.GetJobs()) }
    }
    finally { $store.Close() }
    foreach ($j in $jobs) {
        if ($null -eq $j) { continue }
        $j | Add-Member -NotePropertyName schedule_text -NotePropertyValue ([JobSchedule]::FromRow($j).ToText()) -Force -PassThru
    }
}

function Set-SchedulerJob {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][int]$Id,
        [string]$Name,
        [string]$ScriptPath,
        [string]$Arguments,
        [int]$Interval,
        [string]$Daily,
        [int[]]$Weekly,
        [string]$At,
        [datetime]$Once,
        [int]$MaxMinutes
    )
    $kinds = @('Interval', 'Daily', 'Weekly', 'Once') | Where-Object { $PSBoundParameters.ContainsKey($_) }
    if (@($kinds).Count -gt 1) { throw "Set-SchedulerJob : une seule planification a la fois (Interval, Daily, Weekly ou Once)." }

    $store = sched_OpenStore
    try {
        $row = $store.GetJob($Id)
        if ($null -eq $row) { throw "Job introuvable : id $Id." }
        $job = sched_RowToInput $row
        if ($PSBoundParameters.ContainsKey('Name')) { $job.Name = $Name }
        if ($PSBoundParameters.ContainsKey('ScriptPath')) { $job.ScriptPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ScriptPath) }
        if ($PSBoundParameters.ContainsKey('Arguments')) { $job.Arguments = $Arguments }
        if ($PSBoundParameters.ContainsKey('MaxMinutes')) { $job.MaxMinutes = $MaxMinutes }
        if ($PSBoundParameters.ContainsKey('Interval')) { $job.ScheduleType = 'interval'; $job.IntervalMinutes = $Interval }
        if ($PSBoundParameters.ContainsKey('Daily')) { $job.ScheduleType = 'daily'; $job.AtTime = $Daily }
        if ($PSBoundParameters.ContainsKey('Weekly')) { $job.ScheduleType = 'weekly'; $job.DaysOfWeek = $Weekly }
        if ($PSBoundParameters.ContainsKey('Once')) { $job.ScheduleType = 'once'; $job.RunAt = $Once }
        if ($PSBoundParameters.ContainsKey('At')) { $job.AtTime = $At }
        $store.UpdateJob($job)
        return $store.GetJob($Id)
    }
    finally { $store.Close() }
}

function Enable-SchedulerJob {
    [CmdletBinding()]
    param([Parameter(Mandatory)][int]$Id)
    $store = sched_OpenStore
    try {
        $store.SetEnabled($Id, $true)
        return $store.GetJob($Id)
    }
    finally { $store.Close() }
}

function Disable-SchedulerJob {
    [CmdletBinding()]
    param([Parameter(Mandatory)][int]$Id)
    $store = sched_OpenStore
    try {
        $store.SetEnabled($Id, $false)
        return $store.GetJob($Id)
    }
    finally { $store.Close() }
}

function Remove-SchedulerJob {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param([Parameter(Mandatory)][int]$Id)
    $store = sched_OpenStore
    try {
        $job = $store.GetJob($Id)
        if ($null -eq $job) { throw "Job introuvable : id $Id." }
        if ($PSCmdlet.ShouldProcess("job #$Id ($($job.name))", 'Supprimer')) {
            return [pscustomobject]@{ Id = $Id; Name = $job.name; Removed = $store.RemoveJob($Id) }
        }
    }
    finally { $store.Close() }
}

# execution immediate : pose le verrou (refus si deja en cours), jobrun.ps1 le libere ; next_run inchange
function Invoke-SchedulerJob {
    [CmdletBinding()]
    param([Parameter(Mandatory)][int]$Id)
    $store = sched_OpenStore
    try {
        $job = $store.GetJob($Id)
        if ($null -eq $job) { throw "Job introuvable : id $Id." }
        if (-not $store.LockJobManual($Id, (Get-Date))) { throw "Le job #$Id ($($job.name)) est deja en cours d'execution." }
        try {
            $p = sched_StartJobRun -Id $Id
        }
        catch {
            $store.ReleaseJob($Id, $job.last_status, $job.last_exit_code)
            throw
        }
        return [pscustomobject]@{ Id = $Id; Name = $job.name; ProcessId = $p.Id; Started = $true }
    }
    finally { $store.Close() }
}

function Get-SchedulerRun {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][int]$Id,
        [int]$Last = 10
    )
    $store = sched_OpenStore
    try { return $store.GetRuns($Id, $Last) }
    finally { $store.Close() }
}

# --- ecrans (menu) ---

function sched_LoadSettings {
    if (-not (Test-Path -LiteralPath $global:scheduler_settings -PathType Leaf)) { return @{} }
    try { return (Get-Content $global:scheduler_settings -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable) }
    catch { return @{} }
}

function sched_SaveSettings {
    param([hashtable]$Settings)
    $dir = Split-Path $global:scheduler_settings
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $Settings | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $global:scheduler_settings -Encoding UTF8 -NoNewline
}

function sched_SettingsLoop {
    $default = Join-Path $global:persistent_data "scheduler/logs"
    while ($true) {
        try { $choice = ([Menu]::New([SchedulerMenu]::Settings())).Show() }
        catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red; sched_Pause; return }
        switch ($choice.ToUpper()) {
            'L' {
                $path = sched_Ask "Repertoire des logs (chemin absolu)" $global:scheduler_logs
                if ([string]::IsNullOrWhiteSpace($path)) { continue }
                $path = $path.TrimEnd('\', '/')
                if (-not (Test-Path -LiteralPath $path -PathType Container)) {
                    $cr = sched_Ask "Dossier absent. Creer ? (O/N)" "O"
                    if ($cr -notmatch '^[Oo]') { continue }
                    New-Item -ItemType Directory -Path $path -Force | Out-Null
                }
                $s = sched_LoadSettings
                $s['logs_path'] = $path
                sched_SaveSettings $s
                $global:scheduler_logs = $path
                Write-Host "Repertoire mis a jour : $path" -ForegroundColor Green
                sched_Pause
            }
            'R' {
                $s = sched_LoadSettings
                $s['logs_path'] = ''
                sched_SaveSettings $s
                $global:scheduler_logs = $default
                Write-Host "Repertoire reinitialise : $default" -ForegroundColor Green
                sched_Pause
            }
            default { return }
        }
    }
}

function sched_Ask {
    param([string]$Prompt, $Default)
    $suffix = ''
    if ($null -ne $Default -and "$Default" -ne '') { $suffix = " [$Default]" }
    $v = Read-Host "$Prompt$suffix"
    if ([string]::IsNullOrWhiteSpace($v)) { return $Default }
    return $v.Trim()
}

function sched_Pause {
    Read-Host "Entree pour continuer" | Out-Null
}

# saisie guidee ; $Current = ligne SQL a modifier (ou $null). Renvoie une hashtable de saisie.
function sched_ReadJobInput {
    param($Current)
    $def = @{}
    if ($Current) { $def = sched_RowToInput $Current }
    $job = @{}
    if ($Current) { $job.Id = $def.Id }

    # 1. nom
    do { $job.Name = sched_Ask "Nom" $def.Name } while ([string]::IsNullOrWhiteSpace($job.Name))
    # 2. script
    do {
        $job.ScriptPath = sched_Ask "Script (.ps1, chemin absolu)" $def.ScriptPath
    } while ([string]::IsNullOrWhiteSpace($job.ScriptPath))
    if (-not (Test-Path -LiteralPath $job.ScriptPath -PathType Leaf)) {
        Write-Host "  Attention : script introuvable pour l'instant." -ForegroundColor Yellow
    }
    # 3. arguments
    $job.Arguments = sched_Ask "Arguments (optionnel)" $def.Arguments
    # 4. type
    do {
        $job.ScheduleType = (sched_Ask "Type (interval / daily / weekly / once)" $def.ScheduleType).ToString().ToLower()
        $typeOk = @('interval', 'daily', 'weekly', 'once') -contains $job.ScheduleType
        if (-not $typeOk) { Write-Host "  Type inconnu." -ForegroundColor Red }
    } until ($typeOk)
    # 5. champs du type, valides en boucle
    $same = ($def.ScheduleType -eq $job.ScheduleType)
    do {
        $ok = $false
        switch ($job.ScheduleType) {
            'interval' { $job.IntervalMinutes = sched_Ask "Intervalle (minutes)" $(if ($same) { $def.IntervalMinutes }) }
            'daily' { $job.AtTime = sched_Ask "Heure (HH:mm)" $(if ($same) { $def.AtTime }) }
            'weekly' {
                $job.DaysOfWeek = sched_Ask "Jours (1=lun ... 7=dim, ex. 1,3,5)" $(if ($same) { $def.DaysOfWeek })
                $job.AtTime = sched_Ask "Heure (HH:mm)" $(if ($same) { $def.AtTime })
            }
            'once' { $job.RunAt = sched_Ask "Date et heure (yyyy-MM-dd HH:mm)" $(if ($same) { ([string]$def.RunAt).Replace('T', ' ') }) }
        }
        try {
            ([JobSchedule]::FromInput($job)).Validate()
            $ok = $true
        }
        catch {
            Write-Host "  $($_.Exception.Message)" -ForegroundColor Red
        }
    } until ($ok)
    # 6. duree max
    $defMax = $global:scheduler_default_max_minutes
    if ($Current) { $defMax = $def.MaxMinutes }
    do {
        $m = sched_Ask "Duree max (minutes)" $defMax
        $n = 0
        $mOk = [int]::TryParse([string]$m, [ref]$n) -and $n -ge 1
        if (-not $mOk) { Write-Host "  Entier >= 1 attendu." -ForegroundColor Red }
    } until ($mOk)
    $job.MaxMinutes = $n
    return $job
}

function sched_AddJobScreen {
    try {
        $job = sched_ReadJobInput $null
        $store = sched_OpenStore
        try { $id = $store.AddJob($job) } finally { $store.Close() }
        Write-Host "Job #$id cree." -ForegroundColor Green
    }
    catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red }
    sched_Pause
}

function sched_JobDetailLoop {
    param([int]$Id)
    while ($true) {
        try { $choice = ([Menu]::New([SchedulerMenu]::JobDetail($Id))).Show() }
        catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red; sched_Pause; return }
        switch ($choice.ToUpper()) {
            'E' {
                try {
                    $store = sched_OpenStore
                    try {
                        $j = $store.GetJob($Id)
                        $store.SetEnabled($Id, ([int]$j.enabled -ne 1))
                    }
                    finally { $store.Close() }
                }
                catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red; sched_Pause }
            }
            'M' {
                try {
                    $store = sched_OpenStore
                    try {
                        $row = $store.GetJob($Id)
                        $job = sched_ReadJobInput $row
                        $store.UpdateJob($job)
                    }
                    finally { $store.Close() }
                    Write-Host "Job #$Id modifie." -ForegroundColor Green
                }
                catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red }
                sched_Pause
            }
            'R' {
                try {
                    $r = Invoke-SchedulerJob -Id $Id
                    Write-Host "Job #$Id lance (PID $($r.ProcessId))." -ForegroundColor Green
                }
                catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red }
                sched_Pause
            }
            'H' {
                try {
                    Get-SchedulerRun -Id $Id -Last 10 | Format-Table id, started_at, ended_at, status, exit_code, log_path -AutoSize | Out-Host
                }
                catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red }
                sched_Pause
            }
            'S' {
                $a = Read-Host "Supprimer le job #$Id et son historique ? (o/N)"
                if ($a -match '^(o|oui|y|yes)$') {
                    try {
                        Remove-SchedulerJob -Id $Id -Confirm:$false | Out-Null
                        Write-Host "Job #$Id supprime." -ForegroundColor Green
                    }
                    catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red }
                    sched_Pause
                    return
                }
            }
            default { return }
        }
    }
}

function sched_RenameTask {
    $prefix = $global:scheduler_task_prefix
    $curName = $global:scheduler_task_name
    $curSuffix = if ($curName.StartsWith($prefix)) { $curName.Substring($prefix.Length) } else { $global:profile_name }
    $suffixInput = sched_Ask "Suffixe de la tache ($prefix<suffixe> ; '-' = defaut)" $curSuffix
    if ([string]::IsNullOrWhiteSpace($suffixInput)) { return }
    $suffixInput = $suffixInput.Trim()

    $resetToDefault = $false
    if ($suffixInput -eq '-') {
        $resetToDefault = $true
        $newName = "$prefix$($global:profile_name)"
    }
    elseif ($suffixInput -match '^[A-Za-z0-9._-]{1,100}$') {
        $newName = "$prefix$suffixInput"
    }
    else {
        Write-Host "Suffixe invalide (lettres, chiffres, '.', '_', '-' uniquement)." -ForegroundColor Red
        sched_Pause
        return
    }

    if ($newName -eq $curName) { return }

    $existing = Get-ScheduledTask -TaskName $newName -ErrorAction SilentlyContinue
    if ($null -ne $existing) {
        $probe = [SchedulerTask]::New($newName)
        $info = $probe.GetInfo()
        if ($info.Foreign) {
            Write-Host "Nom deja utilise par une tache etrangere (runner $($info.RunnerPath), profil $($info.TaskProfile))." -ForegroundColor Red
            sched_Pause
            return
        }
    }

    $old = [SchedulerTask]::New($curName)
    $oldInfo = $old.GetInfo()
    if ($oldInfo.Exists -and -not $oldInfo.Foreign) {
        $a = sched_Ask "Desinscrire l'ancienne tache $curName ? (O/n)" "O"
        if ($a -match '^[Oo]') {
            try { $old.Remove() }
            catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red; sched_Pause; return }
        }
    }

    $s = sched_LoadSettings
    if ($resetToDefault) { $s['task_name'] = '' } else { $s['task_name'] = $newName }
    sched_SaveSettings $s
    $global:scheduler_task_name = $newName
    Write-Host "Nom de tache : $newName" -ForegroundColor Green
    sched_Pause
}

function sched_TaskListLoop {
    while ($true) {
        try { $choice = ([Menu]::New([SchedulerMenu]::TaskList())).Show() }
        catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red; sched_Pause; return }
        $idx = 0
        if (-not [int]::TryParse([string]$choice, [ref]$idx)) { return }
        $others = @([SchedulerTask]::ListOthers())
        if ($idx -lt 1 -or $idx -gt $others.Count) { return }
        $name = $others[$idx - 1].Name
        try {
            [SchedulerTask]::New($name).Remove()
            Write-Host "Tache desinscrite : $name" -ForegroundColor Green
        }
        catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red }
        sched_Pause
        if (@([SchedulerTask]::ListOthers()).Count -eq 0) { return }
    }
}

function sched_JobListLoop {
    while ($true) {
        try { $choice = ([Menu]::New([SchedulerMenu]::JobList())).Show() }
        catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red; sched_Pause; return }
        $id = 0
        if (-not [int]::TryParse([string]$choice, [ref]$id)) { return }
        $store = sched_OpenStore
        try { $exists = ($null -ne $store.GetJob($id)) } finally { $store.Close() }
        if (-not $exists) { return }
        sched_JobDetailLoop -Id $id
    }
}

function Start-SchedulerMenu {
    [CmdletBinding()]
    param()
    while ($true) {
        try {
            $menu = [Menu]::New([SchedulerMenu]::Main())
            $menu.SetHeader({
                try {
                    $info = ([SchedulerTask]::New()).GetInfo()
                    if ($info.Exists -and $info.RunnerPath) {
                        $color = if ($info.Foreign) { 'Red' } else { 'DarkGray' }
                        Write-Host "Runner : $($info.RunnerPath)" -ForegroundColor $color
                    }
                }
                catch {}
            })
            $choice = $menu.Show()
        }
        catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red; return }
        switch ($choice.ToUpper()) {
            '1' {
                try {
                    if (([SchedulerTask]::New()).IsActive()) { Disable-Scheduler | Out-Null }
                    else { Enable-Scheduler | Out-Null }
                }
                catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red; sched_Pause }
            }
            'I' {
                try {
                    $task = [SchedulerTask]::New()
                    if ($task.GetInfo().Exists) {
                        $task.Remove()
                        Write-Host "Tache desinscrite." -ForegroundColor Green
                    }
                    else {
                        Enable-Scheduler | Out-Null
                        Write-Host "Tache inscrite." -ForegroundColor Green
                    }
                }
                catch { Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red }
                sched_Pause
            }
            'N' { sched_RenameTask }
            'T' { sched_TaskListLoop }
            '2' { sched_JobListLoop }
            '3' { sched_AddJobScreen }
            '4' { sched_SettingsLoop }
            'Q' { return }
        }
    }
}
