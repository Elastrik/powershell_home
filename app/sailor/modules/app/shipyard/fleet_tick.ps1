# Script du job scheduler 'sailor-fleet' : charge le profil puis fait avancer la flotte d'une etape.
# Lance par le Core scheduler : pwsh -NoProfile -NonInteractive -File fleet_tick.ps1 -ProfileName <p>
param([string] $ProfileName)
$sw = [Diagnostics.Stopwatch]::StartNew()
. (Join-Path $PSScriptRoot '..\..\..\..\..\launcher.ps1') -ProfileName $ProfileName   # -> powershell_home/launcher.ps1
try   { [Fleet]::GetInstance().Tick(); $code = 0 }
catch { [Fleet]::GetInstance().AddEvent($null, 'error', "Tick : $($_.Exception.Message)"); $code = 1 }
Write-Output "fleet tick: $($sw.ElapsedMilliseconds) ms"
exit $code
