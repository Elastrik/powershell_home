# Runner : un tick, sans interface. Appele toutes les minutes par la tache planifiee Windows.
# Lance un jobrun.ps1 (processus dedie, sans attente) par job echu.
param([string] $ProfileName = "default")

$ErrorActionPreference = 'Stop'

function Write-RunnerLog {
    param([string] $Message)
    try {
        $dir = $global:scheduler_logs
        if (-not $dir) { $dir = Join-Path $env:TEMP 'scheduler-logs' }
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        Add-Content -Path (Join-Path $dir 'runner.log') -Value "$((Get-Date).ToString('s')) $Message"
    }
    catch { }
}

$store = $null
try {
    # globales minimales (comme launcher.ps1, sans apploader)
    $global:PSConfigRoot = (Resolve-Path "$PSScriptRoot\..\..").Path
    $global:profile_name = $ProfileName
    $global:profile_path = Join-Path $global:PSConfigRoot "home\profile\$ProfileName"
    $global:powershell_core = Join-Path $global:PSConfigRoot "core"
    $global:powershell_app = Join-Path $global:PSConfigRoot "app"

    # dot-source en instructions separees : les classes doivent exister avant le parsing de la suivante
    . (Join-Path $global:PSConfigRoot "core\profile\common\config\variables.ps1")
    . (Join-Path $global:powershell_core "database\core.ps1")
    . (Join-Path $global:powershell_core "scheduler\config\variables.ps1")
    . (Join-Path $global:powershell_core "scheduler\scheduler.ps1")

    $store = [SchedulerStore]::New($global:scheduler_db)
    $now = Get-Date
    $pwsh = (Get-Process -Id $PID).Path
    $jobrun = Join-Path $PSScriptRoot 'jobrun.ps1'

    foreach ($job in $store.GetDueJobs($now)) {
        $locked = $false
        try {
            $schedule = [JobSchedule]::FromRow($job)
            $next = $schedule.GetNextRun($now)
            if (-not $store.LockJob([int]$job.id, $now, $next)) { continue }
            $locked = $true
            $argLine = "-NoProfile -NonInteractive -File `"$jobrun`" -ProfileName `"$ProfileName`" -JobId $($job.id)"
            Start-Process -FilePath $pwsh -ArgumentList $argLine -WindowStyle Hidden | Out-Null
        }
        catch {
            Write-RunnerLog "job $($job.id) : $($_.Exception.Message)"
            if ($locked) {
                try { $store.ReleaseJob([int]$job.id, 'failed', $null) } catch { }
            }
        }
    }
}
catch {
    Write-RunnerLog "runner : $($_.Exception.Message)"
}
finally {
    if ($null -ne $store) {
        try { $store.Close() } catch { }   # Close() = Disconnect() du DataBaseManager
    }
}
