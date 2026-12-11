$global:core_scheduler = Join-Path $global:powershell_core "scheduler"

# base SQLite (par profil), parametres et logs des runs
$global:scheduler_db       = Join-Path $global:persistent_data "database/scheduler.sqlite"
$global:scheduler_settings = Join-Path $global:persistent_data "scheduler/settings.json"
$global:scheduler_logs     = Join-Path $global:persistent_data "scheduler/logs"

# nom de la tache planifiee Windows (une par profil, prefixe impose)
$global:scheduler_task_prefix = 'PSH-Scheduler-'
$global:scheduler_task_name = "$($global:scheduler_task_prefix)$($global:profile_name)"

# surcharge si settings.json contient logs_path / task_name
if (Test-Path -LiteralPath $global:scheduler_settings -PathType Leaf) {
    try {
        $_ss = Get-Content $global:scheduler_settings -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not [string]::IsNullOrWhiteSpace($_ss.logs_path)) {
            $global:scheduler_logs = $_ss.logs_path
        }
        if (-not [string]::IsNullOrWhiteSpace($_ss.task_name) -and
            $_ss.task_name.StartsWith($global:scheduler_task_prefix) -and
            ($_ss.task_name.Substring($global:scheduler_task_prefix.Length) -match '^[A-Za-z0-9._-]{1,100}$')) {
            $global:scheduler_task_name = $_ss.task_name
        }
    } catch {}
    Remove-Variable _ss -ErrorAction SilentlyContinue
}

# duree (minutes) au-dela de laquelle un job est tue / un verrou est perime
$global:scheduler_default_max_minutes = 360
