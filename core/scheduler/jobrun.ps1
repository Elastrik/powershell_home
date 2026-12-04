# Executeur : un job, dans un processus dedie. Le verrou est deja pose par le runner (ou Invoke-SchedulerJob).
param(
    [string] $ProfileName = "default",
    [Parameter(Mandatory)][int] $JobId
)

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
$job = $null
$runId = 0
$status = 'failed'
$exitCode = $null
$log = ''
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
    $job = $store.GetJob($JobId)

    if ($null -eq $job) {
        Write-RunnerLog "jobrun : job $JobId introuvable"
    }
    elseif (-not (Test-Path -LiteralPath ([string]$job.script_path) -PathType Leaf)) {
        $status = 'missing_script'
        Write-RunnerLog "job $JobId : script introuvable : $($job.script_path)"
    }
    else {
        $runId = $store.StartRun($JobId)    # insere job_runs + met a jour last_run
        $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
        $log = Join-Path $global:scheduler_logs "${JobId}_$stamp.log"
        $err = "$log.err"
        $pwsh = (Get-Process -Id $PID).Path
        $argLine = "-NoProfile -NonInteractive -File `"$($job.script_path)`" $($job.arguments)"

        $p = Start-Process -FilePath $pwsh -ArgumentList $argLine -PassThru -WindowStyle Hidden `
            -RedirectStandardOutput $log -RedirectStandardError $err
        $null = $p.Handle    # garantit la lecture de ExitCode apres WaitForExit(ms)
        $maxMinutes = [int]$job.max_minutes
        if (-not $p.WaitForExit($maxMinutes * 60000)) {
            $p.Kill($true)
            $p.WaitForExit()
            $status = 'timeout'
        }
        else {
            $exitCode = $p.ExitCode
            if ($exitCode -eq 0) { $status = 'success' } else { $status = 'failed' }
        }

        # fusion de la sortie d'erreur dans le log, puis suppression du .err
        if (Test-Path -LiteralPath $err) {
            $errText = Get-Content -LiteralPath $err -Raw
            if (-not [string]::IsNullOrEmpty($errText)) {
                Add-Content -LiteralPath $log -Value "`n--- STDERR ---`n$errText"
            }
            Remove-Item -LiteralPath $err -Force
        }
    }
}
catch {
    Write-RunnerLog "jobrun $JobId : $($_.Exception.Message)"
}
finally {
    if ($null -ne $store -and $null -ne $job) {
        try {
            if ($runId -gt 0) { $store.EndRun($runId, $exitCode, $status, $log) }
        }
        catch { Write-RunnerLog "jobrun $JobId EndRun : $($_.Exception.Message)" }
        try { $store.ReleaseJob($JobId, $status, $exitCode) }
        catch { Write-RunnerLog "jobrun $JobId ReleaseJob : $($_.Exception.Message)" }
    }
    if ($null -ne $store) {
        try { $store.Close() } catch { }
    }
}
