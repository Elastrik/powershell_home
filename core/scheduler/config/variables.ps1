$global:core_scheduler = Join-Path $global:powershell_core "scheduler"

# base SQLite (par profil) et logs des runs
$global:scheduler_db = Join-Path $global:persistent_data "database/scheduler.sqlite"
$global:scheduler_logs = Join-Path $global:persistent_data "scheduler/logs"

# nom de la tache planifiee Windows (une par profil)
$global:scheduler_task_name = "PSH-Scheduler-$global:profile_name"

# duree (minutes) au-dela de laquelle un job est tue / un verrou est perime
$global:scheduler_default_max_minutes = 360
