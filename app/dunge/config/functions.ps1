# dependances core : warning explicite, sans exception
if (-not ('Menu' -as [type])) {
    Write-Warning "app dunge : core menu requis (a placer dans core.txt)"
    return
}
if (-not ('DataBaseManager' -as [type]) -or -not ('SqliteStore' -as [type])) {
    Write-Warning "app dunge : core database requis (a placer dans core.txt)"
    return
}
if (-not ('Wallet' -as [type])) {
    Write-Warning "app dunge : core economy requis (a placer dans core.txt)"
    return
}

# boutique meta : enregistrement seul, sans acces base
Add-EconomyCatalog -Name 'dunge' -Path $global:dunge_meta_catalog -CategoryColors @{ dunge = 'DarkRed' }

# modules, dans l'ordre de dependance
foreach ($dunge_file in @(
        'core/dungedb/dungedb.ps1'
        'core/settings/settings.ps1'      # apres dungedb
        'core/catalog/catalog.ps1'
        'core/rng/rng.ps1'
        'core/scanner/scanner.ps1'
        'core/monster/monster.ps1'        # apres catalog, rng
        'core/combat/combatant.ps1'       # apres dungedb
        'core/combat/intent.ps1'          # apres combatant, catalog, rng
        'core/combat/engine.ps1'          # apres combatant, rng
        'core/combat/turnengine.ps1'      # apres engine, settings, catalog
        'core/inventory/inventory.ps1'    # apres dungedb, catalog, rng
        'core/shop/shop.ps1'              # apres inventory
        'core/event/event.ps1'            # apres combatant, inventory
        'core/run/run.ps1'                # apres tous les modules core
        'app/pause/pause.ps1'             # apres run
        'app/inventory/inventory.ps1'     # apres pause
        'app/combat/combat.ps1'           # apres inventory
        'app/shop/shop.ps1'               # apres inventory
        'app/class/class.ps1'             # apres pause
        'app/floor/floor.ps1'             # apres combat, shop, class
        'app/main/mainmenu.ps1'           # apres floor
    )) {
    $dunge_module = Join-Path $global:dunge_modules $dunge_file
    if (Test-Path -LiteralPath $dunge_module) {
        . $dunge_module
    }
}

# Vide le journal des runs anciens (les $keepRuns plus recents sont gardes)
function dunge_PurgeLog([int] $keepRuns) {
    $db = [DungeDb]::GetInstance()
    $db.Query('DELETE FROM run_log WHERE run_id NOT IN (SELECT id FROM run ORDER BY id DESC LIMIT @n)', @{ n = $keepRuns }) | Out-Null
}

# Chemin saisi (relatif, ~) -> chemin complet ; $null si ce n'est pas un dossier existant
function dunge_ResolveDir([string] $path) {
    if ([string]::IsNullOrWhiteSpace($path)) { return $null }
    try {
        $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($path.Trim().Trim('"'))
        $full = [System.IO.Path]::GetFullPath($full)
        if ([System.IO.Directory]::Exists($full)) { return $full }
    } catch {}
    return $null
}

function dunge {
    [DungeMenu]::Run()
}
