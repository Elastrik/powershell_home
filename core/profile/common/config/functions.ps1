
function browser($url) { Start-Process $url }

# Raccourcis
function youtube { browser "https://www.youtube.com/" }
Set-Alias yt youtube
# Ouvre la bibliothèque
function steam { Start-Process "steam://open/games" }
function musique { browser "https://music.youtube.com/" }

function teams {
    Start-Process "ms-teams:"
}


function diskbar {
    $drives = @("C", "D", "E", "F")

    foreach ($letter in $drives) {
        $drive = Get-PSDrive -Name $letter -ErrorAction SilentlyContinue
        if (-not $drive) { continue }

        $used = $drive.Used
        $free = $drive.Free
        $total = $used + $free
        $pct = [math]::Round(($used / $total) * 100)

        # Couleur selon le remplissage
        $color = if ($pct -ge 80) { "Red" } elseif ($pct -ge 60) { "Yellow" } else { "Green" }

        # Barre ASCII
        $barWidth = 30
        $filled = [math]::Round($pct * $barWidth / 100)
        $empty = $barWidth - $filled
        $bar = ("█" * $filled) + ("░" * $empty)

        $usedGo = [math]::Round($used / 1GB, 1)
        $totalGo = [math]::Round($total / 1GB, 1)

        Write-Host "  ${letter}:\ " -NoNewline -ForegroundColor DarkGray
        Write-Host $bar -NoNewline -ForegroundColor $color
        Write-Host " $pct% " -NoNewline -ForegroundColor White
        Write-Host "($usedGo Go / $totalGo Go)" -ForegroundColor DarkGray
    }
}



function ShowColors() {
    $colors = [enum]::GetValues([System.ConsoleColor])
    Foreach ($bgcolor in $colors) {
        Foreach ($fgcolor in $colors) { Write-Host "$fgcolor|"  -ForegroundColor $fgcolor -BackgroundColor $bgcolor -NoNewLine }
        Write-Host " on $bgcolor"
    }
}


function New-Profile {
    $name = Read-Host "Nom du profil à céer"
    
    if ([string]::IsNullOrEmpty($name)) {
        Write-Host "Nom invalide." -ForegroundColor Red
        return
    }

    $base = Join-Path $global:powershell_folder "home/profile/$($name)"

    if (Test-Path $base) {
        Write-Host "Le profil '$name' existe déjà." -ForegroundColor Red
        return
    }

    # Arborescence
    $config = Join-Path $base "config"
    $base, $config, (Join-Path $base "persistent") | ForEach-Object { New-Item -ItemType Directory -Path $_ | Out-Null }

    $mainMenu = [ordered]@{
        title    = "~~ $name ~~"
        subtitle = "Que souhaitez-vous faire ?"
        color    = "White"
        mode     = "select"
        options  = @(
            [ordered]@{ key = "A"; label = "Apps"; command = "Start-AppsMenu"; color = "White" }
            [ordered]@{ key = "D"; label = "Apps au démarrage"; command = "Start-AppsStartupMenu"; color = "White" }
            [ordered]@{ key = "Q"; label = "Quitter"; command = "exit"; color = "Gray" }
        )
    } | ConvertTo-Json -Depth 5

    # Contenu minimal : chemin relatif au profil -> lignes
    $files = [ordered]@{
        "core.txt"             = @("# Modules core a charger (un par ligne, dans l'ordre de chargement)", "menu", "apps", "welcome")
        "app.txt"              = @("# Applications a charger (une par ligne) ; menu principal : « Apps au démarrage »")
        "config/variables.ps1" = @('$global:default_location = $HOME')
        "config/functions.ps1" = @("# Fonctions du profil")
        "config/alias.ps1"     = @("# Alias du profil")
        "config/logo.ps1"      = @("# Logo du profil")
        "config/welcome.ps1"   = @('# Write-Host "  Tapez mm pour ouvrir le menu." -ForegroundColor DarkGray')
        "config/main.menu.json" = @($mainMenu)
    }
    foreach ($file in $files.Keys) {
        Set-Content -LiteralPath (Join-Path $base $file) -Value $files[$file] -Encoding utf8NoBOM
    }

    Write-Host ""
    Write-Host "  Profil '$name' créé !" -ForegroundColor Green
    Write-Host "  $base"                 -ForegroundColor DarkGray
    Write-Host ""
}
# Ouvre Microsoft Outlook (application de bureau)

