# API publique

# Apps du dépôt avec manifeste, état activé (app.txt) et chargé (session)
function Get-AppsCatalog {
    [AppsCatalog]::GetApps()
}

function Enable-AppsApp {
    param([Parameter(Mandatory)][string] $Name)
    [AppsProfile]::Enable($Name)
}

function Disable-AppsApp {
    param([Parameter(Mandatory)][string] $Name)
    [AppsProfile]::Disable($Name)
}

# Helpers d'écran

function apps_Notice([string] $Text, [string] $Color) {
    Write-Host "  $Text" -ForegroundColor $Color
    Start-Sleep -Milliseconds 800
}

function apps_Launch([string] $Command) {
    try { Invoke-Expression $Command | Out-Host }
    catch {
        Write-Host "  « $Command » a échoué : $($_.Exception.Message)" -ForegroundColor Red
        Read-Host 'Entrée pour continuer' | Out-Null
    }
}

function apps_RunEntries($App) {
    while ($true) {
        $choice = [Menu]::new([AppsMenu]::GetEntriesJson($App)).Show()
        if ($choice -in '', 'Q') { return }
        $entry = $App.Entries | Where-Object { $_.key -eq $choice } | Select-Object -First 1
        if ($null -eq $entry) { apps_Notice 'Choix invalide.' 'Red'; continue }
        apps_Launch $entry.command
    }
}

# Bascule une app au démarrage ; renvoie les lignes de body qui décrivent le résultat
function apps_Toggle($App) {
    try {
        if ($App.Enabled) { $result = Disable-AppsApp -Name $App.Name }
        else { $result = Enable-AppsApp -Name $App.Name }
    }
    catch {
        return @{ text = $_.Exception.Message; color = 'Red' }
    }
    $state = if ($result.Enabled) { 'activée' } else { 'désactivée' }
    @{ text = "$($App.Label) : $state"; color = 'Green' }
    if ($result.AddedCores) { @{ text = "Cores ajoutés : $($result.AddedCores -join ', ')"; color = 'Cyan' } }
    if ($result.RemovedCores) { @{ text = "Cores retirés : $($result.RemovedCores -join ', ')"; color = 'Cyan' } }
    foreach ($message in $result.Messages) { @{ text = $message; color = 'Cyan' } }
    foreach ($warning in $result.Warnings) { @{ text = $warning; color = 'Yellow' } }
}

# Points d'entrée interactifs

function Start-AppsMenu {
    while ($true) {
        $keys = @{}
        $menu = [Menu]::new([AppsMenu]::GetLaunchJson((Get-AppsCatalog), $keys))
        $choice = $menu.Show()
        if ($choice -in '', 'Q') { return }
        $app = $keys[$choice]
        if ($null -eq $app) { apps_Notice 'Choix invalide.' 'Red' }
        elseif ($app.Entries.Count -eq 1) { apps_Launch $app.Entries[0].command }
        else { apps_RunEntries $app }
    }
}

function Start-AppsStartupMenu {
    $notes = @()
    while ($true) {
        $keys = @{}
        $json = [AppsMenu]::GetStartupJson((Get-AppsCatalog), $keys, $notes, [AppsProfile]::PendingRestart())
        $choice = [Menu]::new($json).Show()
        if ($choice -in '', 'Q') { return }
        $app = $keys[$choice]
        if ($null -eq $app) { apps_Notice 'Choix invalide.' 'Red'; continue }
        $notes = @(apps_Toggle $app)
    }
}
