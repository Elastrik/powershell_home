# Désactivation de sailor (app.json « onDisable », lancé par le core apps) : supprime le job 'sailor-fleet',
# puis la tâche Windows s'il ne reste aucun job. Renvoie les messages à afficher.
$ErrorActionPreference = 'Stop'

# scheduler non chargé dans la session (retiré de core.txt à la main) : le job peut exister quand même
if (-not (Get-Command Remove-SchedulerIdleTask -ErrorAction SilentlyContinue)) {
    if (-not ('DataBaseManager' -as [type])) { . (Join-Path $global:powershell_core 'database/core.ps1') }
    . (Join-Path $global:powershell_core 'scheduler/core.ps1')
    if (-not (Get-Command Remove-SchedulerIdleTask -ErrorAction SilentlyContinue)) { throw 'core scheduler impossible à charger' }
}

# sans base, aucun job (et on n'en crée pas une)
if (Test-Path -LiteralPath $global:scheduler_db -PathType Leaf) {
    foreach ($job in @(Get-SchedulerJob -Name 'sailor-fleet')) {
        Remove-SchedulerJob -Id $job.id -Confirm:$false | Out-Null
        'Job sailor-fleet supprimé.'
    }
}

$task = Remove-SchedulerIdleTask
if ($task.Removed) { "Tâche Windows $($task.TaskName) désinscrite (plus aucun job)." }
elseif ($task.Foreign -and $task.JobCount -eq 0) { "Tâche Windows $($task.TaskName) conservée : autre installation ou autre profil." }
