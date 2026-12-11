# Gestion des apps d'un profil : manifestes (AppsCatalog) et listes core.txt / app.txt (AppsProfile).
# Aucune UI : les erreurs sont levées.

# Lecture des manifestes app/<x>/app.json et core/<x>/core.json
class AppsCatalog {

    # @{ Data ; Error } : Error vide si le manifeste est exploitable
    static [hashtable] ReadManifest([string] $path, [bool] $isApp) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            return @{ Data = $null; Error = 'manifeste absent' }
        }
        $data = $null
        try { $data = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop }
        catch { return @{ Data = $null; Error = 'manifeste invalide : JSON illisible' } }

        if ([string]::IsNullOrWhiteSpace($data.label)) {
            return @{ Data = $null; Error = 'manifeste invalide : label manquant' }
        }
        if ($null -eq $data.PSObject.Properties['requires']) {
            return @{ Data = $null; Error = 'manifeste invalide : requires manquant' }
        }
        if ($isApp) {
            $entries = @($data.entries | Where-Object { $null -ne $_ })
            if ($entries.Count -eq 0) {
                return @{ Data = $null; Error = 'manifeste invalide : entries vide' }
            }
            $keys = @{}
            foreach ($entry in $entries) {
                if ([string]::IsNullOrWhiteSpace($entry.key) -or [string]::IsNullOrWhiteSpace($entry.label) -or [string]::IsNullOrWhiteSpace($entry.command)) {
                    return @{ Data = $null; Error = 'manifeste invalide : entrée sans key, label ou command' }
                }
                # Q est la touche de retour du sous-menu
                if ($entry.key -eq 'Q' -or $keys.ContainsKey([string]$entry.key)) {
                    return @{ Data = $null; Error = "manifeste invalide : key '$($entry.key)' réservée ou en double" }
                }
                $keys[[string]$entry.key] = $true
            }
        }
        return @{ Data = $data; Error = '' }
    }

    static [string[]] GetRequires([object] $data) {
        return [string[]]@($data.requires | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    }

    static [bool] CoreExists([string] $name) {
        return Test-Path -LiteralPath (Join-Path $global:powershell_core "$name/core.ps1") -PathType Leaf
    }

    # Cores nécessaires à $names (eux compris), dépendances d'abord ; l'ordre reçu est conservé
    # tant qu'il respecte les dépendances. $strict : core ou manifeste manquant = erreur.
    static [string[]] ResolveCores([string[]] $names, [bool] $strict) {
        $order = [System.Collections.Generic.List[string]]::new()
        $state = @{}
        foreach ($name in $names) {
            [AppsCatalog]::Visit($name, $names, $strict, $state, $order)
        }
        return $order.ToArray()
    }

    hidden static [void] Visit([string] $name, [string[]] $names, [bool] $strict, [hashtable] $state, [System.Collections.Generic.List[string]] $order) {
        if ($state[$name] -eq 'done') { return }
        if ($state[$name] -eq 'visiting') { throw "Cycle de dépendances sur le core '$name'." }
        $state[$name] = 'visiting'

        if ($strict -and -not [AppsCatalog]::CoreExists($name)) { throw "Core manquant : '$name'." }
        $manifest = [AppsCatalog]::ReadManifest((Join-Path $global:powershell_core "$name/core.json"), $false)
        if ($manifest.Error) {
            if ($strict) { throw "Core '$name' : $($manifest.Error)." }
        }
        else {
            # Dépendances visitées dans l'ordre de la liste reçue, les absentes ensuite
            $requires = [AppsCatalog]::GetRequires($manifest.Data) | Sort-Object -Stable {
                $wanted = $_
                $at = 0
                while ($at -lt $names.Count -and $names[$at] -ne $wanted) { $at++ }
                $at
            }
            foreach ($required in $requires) {
                [AppsCatalog]::Visit($required, $names, $strict, $state, $order)
            }
        }

        $state[$name] = 'done'
        $order.Add($name)
    }

    # Une app (dossier de app/) ; $null si elle n'existe pas
    static [pscustomobject] GetApp([string] $name) {
        $dir = Get-ChildItem -LiteralPath $global:powershell_app -Directory | Where-Object { $_.Name -eq $name } | Select-Object -First 1
        if ($null -eq $dir) { return $null }

        $manifest = [AppsCatalog]::ReadManifest((Join-Path $dir.FullName 'app.json'), $true)
        $label = $dir.Name
        $requires = @()
        $entries = @()
        $onDisable = ''
        if (-not $manifest.Error) {
            $label = [string]$manifest.Data.label
            $requires = [AppsCatalog]::GetRequires($manifest.Data)
            $entries = @($manifest.Data.entries)
            if (-not [string]::IsNullOrWhiteSpace($manifest.Data.onDisable)) {
                $onDisable = Join-Path $dir.FullName $manifest.Data.onDisable
            }
        }

        return [pscustomobject]@{
            Name     = $dir.Name
            Label    = $label
            Requires = $requires
            Entries  = $entries
            OnDisable = $onDisable                                                                    # script ('' si aucun)
            Error    = $manifest.Error
            Enabled  = [AppsProfile]::ReadNames([AppsProfile]::ListPath('app')) -contains $dir.Name   # app.txt actuel
            Loaded   = $global:apps_loaded -contains $dir.Name                                       # app.txt au démarrage
        }
    }

    static [object[]] GetApps() {
        $apps = foreach ($dir in (Get-ChildItem -LiteralPath $global:powershell_app -Directory | Sort-Object Name)) {
            [AppsCatalog]::GetApp($dir.Name)
        }
        return @($apps)
    }
}

# Lecture et réécriture de core.txt / app.txt du profil actif
class AppsProfile {

    static [string] ListPath([string] $kind) {
        return Join-Path $global:profile_path "$kind.txt"
    }

    # Même règle que le loader : commentaire et espaces de bord ignorés
    static [string] NameOf([string] $line) {
        return ($line -split '#')[0].Trim()
    }

    static [string[]] ReadLines([string] $path) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return @() }
        return [string[]]@(Get-Content -LiteralPath $path)
    }

    static [string[]] ReadNames([string] $path) {
        return [string[]]@([AppsProfile]::ReadLines($path) | ForEach-Object { [AppsProfile]::NameOf($_) } | Where-Object { $_ })
    }

    # @{ Header ; Entries (Name, Auto, Lines : commentaires précédents + ligne) ; Tail }
    hidden static [hashtable] Parse([string[]] $lines) {
        $header = [System.Collections.Generic.List[string]]::new()
        $entries = [System.Collections.Generic.List[object]]::new()
        $pending = [System.Collections.Generic.List[string]]::new()
        foreach ($line in $lines) {
            $name = [AppsProfile]::NameOf($line)
            if (-not $name) {
                $pending.Add($line)
                continue
            }
            if ($entries.Count -eq 0) {
                $header.AddRange($pending)
                $pending.Clear()
            }
            $block = [System.Collections.Generic.List[string]]::new($pending)
            $block.Add($line)
            $entries.Add(@{ Name = $name; Auto = ($line -match '#\s*auto\b'); Lines = $block })
            $pending.Clear()
        }
        if ($entries.Count -eq 0) {
            $header.AddRange($pending)
            $pending.Clear()
        }
        return @{ Header = $header; Entries = $entries; Tail = $pending }
    }

    hidden static [void] Save([string] $path, [hashtable] $list) {
        $lines = [System.Collections.Generic.List[string]]::new()
        $lines.AddRange($list.Header)
        foreach ($entry in $list.Entries) { $lines.AddRange($entry.Lines) }
        $lines.AddRange($list.Tail)
        [System.IO.File]::WriteAllLines($path, $lines, [System.Text.UTF8Encoding]::new($false))
    }

    # Retire les entrées retenues par $drop ; leurs commentaires passent à l'entrée suivante
    hidden static [void] Remove([hashtable] $list, [scriptblock] $drop) {
        $kept = [System.Collections.Generic.List[object]]::new()
        $orphans = [System.Collections.Generic.List[string]]::new()
        foreach ($entry in $list.Entries) {
            if (& $drop $entry) {
                $orphans.AddRange($entry.Lines.GetRange(0, $entry.Lines.Count - 1))
                continue
            }
            $entry.Lines.InsertRange(0, $orphans)
            $orphans.Clear()
            $kept.Add($entry)
        }
        $list.Tail.InsertRange(0, $orphans)
        $list.Entries = $kept
    }

    # Remet les entrées de core.txt dans un ordre de chargement valide
    hidden static [void] Sort([hashtable] $list) {
        $names = [string[]]@($list.Entries | ForEach-Object { $_.Name })
        $sorted = [System.Collections.Generic.List[object]]::new()
        foreach ($name in [AppsCatalog]::ResolveCores($names, $false)) {
            foreach ($entry in $list.Entries) {
                if ($entry.Name -eq $name) { $sorted.Add($entry) }
            }
        }
        $list.Entries = $sorted
    }

    # Ajoute l'app à app.txt et ses cores manquants à core.txt (« # auto »)
    static [pscustomobject] Enable([string] $name) {
        $app = [AppsCatalog]::GetApp($name)
        if ($null -eq $app) { throw "App inconnue : '$name'." }
        if ($app.Error) { throw "App '$($app.Name)' : $($app.Error)." }
        $closure = [AppsCatalog]::ResolveCores($app.Requires, $true)

        $corePath = [AppsProfile]::ListPath('core')
        $appPath = [AppsProfile]::ListPath('app')
        $cores = [AppsProfile]::Parse([AppsProfile]::ReadLines($corePath))
        $apps = [AppsProfile]::Parse([AppsProfile]::ReadLines($appPath))

        $present = @($cores.Entries | ForEach-Object { $_.Name })
        $added = [string[]]@($closure | Where-Object { $present -notcontains $_ })
        foreach ($core in $added) {
            $cores.Entries.Add(@{ Name = $core; Auto = $true; Lines = [System.Collections.Generic.List[string]]::new([string[]]@("$core  # auto")) })
        }
        $before = @($cores.Entries | ForEach-Object { $_.Name }) -join '|'
        [AppsProfile]::Sort($cores)
        $reordered = $before -ne (@($cores.Entries | ForEach-Object { $_.Name }) -join '|')
        if ($added.Count -gt 0 -or $reordered) { [AppsProfile]::Save($corePath, $cores) }

        $changed = @($apps.Entries | ForEach-Object { $_.Name }) -notcontains $app.Name
        if ($changed) {
            $apps.Entries.Add(@{ Name = $app.Name; Auto = $false; Lines = [System.Collections.Generic.List[string]]::new([string[]]@($app.Name)) })
            [AppsProfile]::Save($appPath, $apps)
        }

        return [pscustomobject]@{ Name = $app.Name; Enabled = $true; Changed = $changed; AddedCores = $added; RemovedCores = [string[]]@(); Messages = [string[]]@(); Warnings = [string[]]@() }
    }

    # Script « onDisable » de l'app : nettoie ce qui lui survivrait (job, tâche...). Il renvoie les messages
    # à afficher ; son échec n'empêche pas la désactivation, il est signalé dans Warnings.
    hidden static [hashtable] RunDisableHook([string] $name) {
        $app = [AppsCatalog]::GetApp($name)
        # liste remplie au fil de l'eau : ce qui a été fait avant un échec reste affiché
        $messages = [System.Collections.Generic.List[string]]::new()
        $warnings = @()
        if ($null -ne $app -and $app.OnDisable) {
            try { & $app.OnDisable | ForEach-Object { $messages.Add([string]$_) } }
            catch { $warnings = @("Nettoyage de '$($app.Name)' incomplet : $($_.Exception.Message) (réactiver puis désactiver l'app pour le relancer).") }
        }
        return @{ Messages = $messages.ToArray(); Warnings = [string[]]$warnings }
    }

    # Exécute le « onDisable » de l'app, la retire de app.txt, puis les cores « # auto » dont plus rien n'a besoin
    static [pscustomobject] Disable([string] $name) {
        $corePath = [AppsProfile]::ListPath('core')
        $appPath = [AppsProfile]::ListPath('app')
        $cores = [AppsProfile]::Parse([AppsProfile]::ReadLines($corePath))
        $apps = [AppsProfile]::Parse([AppsProfile]::ReadLines($appPath))

        $removed = [System.Collections.Generic.List[string]]::new()
        if (@($apps.Entries | ForEach-Object { $_.Name }) -notcontains $name) {
            return [pscustomobject]@{ Name = $name; Enabled = $false; Changed = $false; AddedCores = [string[]]@(); RemovedCores = $removed.ToArray(); Messages = [string[]]@(); Warnings = [string[]]@() }
        }
        $hook = [AppsProfile]::RunDisableHook($name)
        [AppsProfile]::Remove($apps, { param($entry) $entry.Name -eq $name })

        # Racines : cores manuels + requires des apps restantes
        $roots = [System.Collections.Generic.List[string]]::new()
        foreach ($entry in $cores.Entries) {
            if (-not $entry.Auto -and [AppsCatalog]::CoreExists($entry.Name)) { $roots.Add($entry.Name) }
        }
        # Besoins inconnus (manifeste manquant ou invalide) : aucun core retiré
        $known = $true
        foreach ($entry in $apps.Entries) {
            $other = [AppsCatalog]::GetApp($entry.Name)
            if ($null -eq $other) { continue }
            if ($other.Error) { $known = $false }
            else { $roots.AddRange([string[]]$other.Requires) }
        }
        $needed = @()
        if ($known) {
            try { $needed = [AppsCatalog]::ResolveCores($roots.ToArray(), $true) }
            catch { $known = $false }
        }
        if ($known) {
            foreach ($entry in $cores.Entries) {
                if ($entry.Auto -and $needed -notcontains $entry.Name) { $removed.Add($entry.Name) }
            }
        }
        if ($removed.Count -gt 0) {
            [AppsProfile]::Remove($cores, { param($entry) $entry.Auto -and $removed -contains $entry.Name })
            [AppsProfile]::Save($corePath, $cores)
        }
        [AppsProfile]::Save($appPath, $apps)

        return [pscustomobject]@{ Name = $name; Enabled = $false; Changed = $true; AddedCores = [string[]]@(); RemovedCores = $removed.ToArray(); Messages = $hook.Messages; Warnings = $hook.Warnings }
    }

    # Vrai tant que les apps de app.txt diffèrent de celles chargées au démarrage
    static [bool] PendingRestart() {
        $enabled = @([AppsProfile]::ReadNames([AppsProfile]::ListPath('app')) | Sort-Object -Unique)
        $loaded = @($global:apps_loaded | Sort-Object -Unique)
        return ($enabled -join '|') -ne ($loaded -join '|')
    }
}
