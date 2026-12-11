
function testDb ($db_name, $query = $null){
    
    $db_path = Join-Path $global:persistent_data 'database'
    $db_path = Join-Path $db_path $db_name
    write-host "Database path : $($db_path)" -ForegroundColor White
    $db = [DataBaseManager]::New($db_path, $true)
    $db.Connect()
    if($null -ne $query){
        $result = $db.Query($query)
        $db.DisplayResult($result)
    }
    $db.CheckConfig()
    $db.Disconnect()
}

# Normalise le nom de fichier d'une base de données : impose l'extension .sqlite
function db_normalizeName ([string] $db_name) {
    if ($db_name -notmatch '\.sqlite$') {
        $db_name = "$db_name.sqlite"
    }
    return $db_name
}

# Retourne le repertoire des bases de donnees (sous le persistent du profil actif)
function db_getDirectory {
    return Join-Path $global:persistent_data 'database'
}

# Cree une base de donnees SQLite. Si $db_name n'est pas fourni, le demande a l'utilisateur.
function db_create ($db_name) {

    if ([string]::IsNullOrWhiteSpace($db_name)) {
        $db_name = Read-Host "Nom de la base de données à créer"
    }

    if ([string]::IsNullOrWhiteSpace($db_name)) {
        write-host "Nom invalide." -ForegroundColor Red
        return
    }

    $db_name = db_normalizeName $db_name
    $db_dir = db_getDirectory

    if (-not (Test-Path $db_dir)) {
        New-Item -Path $db_dir -ItemType Directory -Force | Out-Null
        write-host "Répertoire créé : $($db_dir)" -ForegroundColor Green
    }

    $db_path = Join-Path $db_dir $db_name

    if (Test-Path $db_path) {
        write-host "La base de données '$db_name' existe déjà : $($db_path)" -ForegroundColor Yellow
        return
    }

    [DataBaseManager]::New($db_path, $true) | Out-Null
    write-host "Base de données '$db_name' créée : $($db_path)" -ForegroundColor Green
}

# Propose a l'utilisateur la liste des bases de donnees existantes et retourne le nom choisi
function db_selectDatabase {

    $db_dir = db_getDirectory

    if (-not (Test-Path $db_dir)) {
        write-host "Aucun répertoire de bases de données trouvé : $($db_dir)" -ForegroundColor Red
        return $null
    }

    $databases = @(Get-ChildItem -Path $db_dir -Filter '*.sqlite' -File)

    if ($databases.Count -eq 0) {
        write-host "Aucune base de données trouvée dans $($db_dir)" -ForegroundColor Red
        return $null
    }

    $index = dbm_ChooseDatabase @($databases | ForEach-Object { $_.BaseName })
    if ($index -lt 0) { return $null }

    return $databases[$index].Name
}

# Liste les tables d'une base de donnees. Si $db_name n'est pas fourni, propose un choix.
function db_listTables ($db_name) {

    if ([string]::IsNullOrWhiteSpace($db_name)) {
        $db_name = db_selectDatabase
    }

    if ([string]::IsNullOrWhiteSpace($db_name)) {
        return
    }

    $db_name = db_normalizeName $db_name
    $db_dir = db_getDirectory
    $db_path = Join-Path $db_dir $db_name

    if (-not (Test-Path $db_path)) {
        write-host "Base de données introuvable : $($db_path)" -ForegroundColor Red
        return
    }

    $db = [DataBaseManager]::New($db_path, $true)
    $db.Connect()

    $tables = $db.GetTables()
    if ($tables.Count -eq 0) {
        write-host "Aucune table dans $($db_name)." -ForegroundColor Yellow
    }
    else {
        write-host "`nTables de $($db_name) :" -ForegroundColor Cyan
        $tables | ForEach-Object { write-host " - $_" -ForegroundColor White }
    }

    $db.Disconnect()
}

# ---------------------------------------------------------------------------
# Helpers menu database (dbm_*)
# ---------------------------------------------------------------------------

function dbm_LoadSettings {
    if (-not (Test-Path -LiteralPath $global:database_settings -PathType Leaf)) {
        return @{ dir = ''; previewRows = 10; verbose = $false; queryTimeout = 10 }
    }
    try {
        return (Get-Content $global:database_settings -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable)
    } catch {
        return @{ dir = ''; previewRows = 10; verbose = $false; queryTimeout = 10 }
    }
}

function dbm_SaveSettings ([hashtable] $s) {
    $dir = Split-Path $global:database_settings
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $s | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $global:database_settings -Encoding UTF8 -NoNewline
    if ($s.dir)               { $global:database_menu_dir     = $s.dir }
    if ($s.previewRows)       { $global:database_menu_preview = $s.previewRows }
    if ($null -ne $s.verbose) { $global:database_menu_verbose = [bool]$s.verbose }
    if ($null -ne $s.queryTimeout) { $global:database_query_timeout = $s.queryTimeout }
}

# Menu de choix d'une base ; renvoie son indice dans $names, -1 si annulé ou numéro hors bornes
function dbm_ChooseDatabase ([string[]] $names) {
    while ($true) {
        $menu   = [Menu]::new([DatabaseMenu]::GetDbChoiceJson($names))
        $choice = $menu.Show()
        if ($choice -eq '' -or $choice -eq 'Q') { return -1 }

        $n = 0
        if ([int]::TryParse($choice, [ref]$n)) {
            if ($n -ge 1 -and $n -le $names.Count) { return $n - 1 }
            [DatabaseMenu]::Notice('Numéro invalide.', 'Red')
            return -1
        }
        [DatabaseMenu]::Notice('Choix invalide.', 'Red')
    }
}

function dbm_SettingsLoop {
    while ($true) {
        $menu = [Menu]::new([DatabaseMenu]::GetSettingsJson())
        $choice = $menu.Show()
        if ($choice -eq '') { return }

        $number = 0
        if ([int]::TryParse($choice, [ref]$number)) {
            [DatabaseMenu]::Notice('Numéro invalide.', 'Red')
            continue
        }

        # 1re lettre : action ; reste : valeur saisie sur la ligne
        $key   = $choice.Substring(0, 1).ToUpper()
        $value = $choice.Substring(1).Trim()
        # une valeur n'a de sens que pour D, N, T : « rr » ne doit pas réinitialiser
        if ($value -and $key -notin 'D', 'N', 'T') { $key = '' }

        switch ($key) {
            'D' {
                $path = if ($value) { $value } else { Read-Host "Répertoire des bases (vide = défaut)" }
                if ([string]::IsNullOrWhiteSpace($path)) {
                    $path = Join-Path $global:persistent_data 'database'
                }
                if (-not (Test-Path -LiteralPath $path -PathType Container)) {
                    [DatabaseMenu]::Notice("Répertoire introuvable : $path", 'Red')
                } else {
                    $s = dbm_LoadSettings
                    $s.dir = $path
                    dbm_SaveSettings $s
                }
            }
            'N' {
                $raw = if ($value) { $value } else { Read-Host "Nombre de lignes d'aperçu" }
                $n = 0
                if ([int]::TryParse($raw, [ref]$n) -and $n -gt 0) {
                    $s = dbm_LoadSettings
                    $s.previewRows = $n
                    dbm_SaveSettings $s
                } else {
                    [DatabaseMenu]::Notice("Valeur invalide (entier > 0 requis).", 'Red')
                }
            }
            'V' {
                $s = dbm_LoadSettings
                $s.verbose = -not [bool]$s.verbose
                dbm_SaveSettings $s
            }
            'T' {
                $raw = if ($value) { $value } else { Read-Host "Attente maximale sur base verrouillée, en secondes (1-600)" }
                $n = 0
                if ([int]::TryParse($raw, [ref]$n) -and $n -ge 1 -and $n -le 600) {
                    $s = dbm_LoadSettings
                    $s.queryTimeout = $n
                    dbm_SaveSettings $s
                } else {
                    [DatabaseMenu]::Notice("Valeur invalide (entier de 1 à 600 requis).", 'Red')
                }
            }
            'R' {
                $s = @{ dir = ''; previewRows = 10; verbose = $false; queryTimeout = 10 }
                $global:database_query_timeout = 10
                $global:database_menu_dir     = Join-Path $global:persistent_data 'database'
                $global:database_menu_preview = 10
                $global:database_menu_verbose = $false
                dbm_SaveSettings $s
            }
            'Q' { return }
            default { [DatabaseMenu]::Notice('Choix invalide.', 'Red') }
        }
    }
}

# Écran de lignes ; reste ouvert jusqu'à Retour/Échap
function dbm_ShowRows ([string] $subtitle, [object[]] $rows, [int] $limit) {
    $json = [DatabaseMenu]::GetRowsJson($subtitle, $rows, $limit)
    while ($true) {
        $menu   = [Menu]::new($json)
        $choice = $menu.Show()
        if ($choice -eq '' -or $choice -eq 'Q') { return }

        $n = 0
        if ([int]::TryParse($choice, [ref]$n)) {
            [DatabaseMenu]::Notice('Numéro invalide.', 'Red')
        } else {
            [DatabaseMenu]::Notice('Choix invalide.', 'Red')
        }
    }
}

function dbm_ShowTable ([DataBaseManager] $db, [string] $table) {
    $sql  = "SELECT * FROM $table LIMIT $global:database_menu_preview"
    $rows = $db.Query($sql)
    dbm_ShowRows "Table : $table" $rows $global:database_menu_preview
}

function dbm_RunFreeQuery ([string] $dbPath) {
    $db = [DataBaseManager]::new($dbPath, $global:database_menu_verbose)
    try {
        $db.Connect()
        $sql = Read-Host "Requête SQL"
        if ([string]::IsNullOrWhiteSpace($sql)) { return }
        $rows = $db.Query($sql)
        # LastError est typé [string] : vide (jamais $null) quand la requête a réussi
        $failed   = -not [string]::IsNullOrEmpty($db.LastError)
        $showRows = -not $failed -and $sql -match '^\s*SELECT'
        if ($failed) {
            [DatabaseMenu]::Notice("Erreur : $($db.LastError)", 'Red')
        } elseif (-not $showRows) {
            # connexion propre à cette requête : son total de changements est celui de la requête
            Write-Host "Requête exécutée. Lignes affectées : $($db.TotalChanges())" -ForegroundColor Green
        }
    } finally {
        $db.Disconnect()
    }
    # connexion fermée avant l'écran de lignes : la base n'est pas retenue pendant la lecture
    if ($showRows) {
        $dbName = [System.IO.Path]::GetFileNameWithoutExtension($dbPath)
        dbm_ShowRows "Requête libre : $dbName" $rows 0
    } else {
        [DatabaseMenu]::Pause()
    }
}

function dbm_RunTablesMenu ([string] $dbPath) {
    $dbName = [System.IO.Path]::GetFileNameWithoutExtension($dbPath)
    $db     = [DataBaseManager]::new($dbPath, $global:database_menu_verbose)
    try {
        $db.Connect()
        while ($true) {
            $tables = @($db.GetTables())
            $menu   = [Menu]::new([DatabaseMenu]::GetTablesJson($tables, $dbName))
            $choice = $menu.Show()
            if ($choice -eq '' -or $choice -eq 'Q') { break }

            $idx = 0
            if (-not [int]::TryParse($choice, [ref]$idx)) {
                [DatabaseMenu]::Notice('Choix invalide.', 'Red')
            } elseif ($idx -ge 1 -and $idx -le $tables.Count) {
                dbm_ShowTable $db $tables[$idx - 1]
            } else {
                [DatabaseMenu]::Notice('Numéro invalide.', 'Red')
            }
        }
    } finally {
        $db.Disconnect()
    }
}

function database {
    $s = dbm_LoadSettings
    if ($s.dir -and (Test-Path -LiteralPath $s.dir -PathType Container)) {
        $global:database_menu_dir = $s.dir
    }

    $running = $true
    while ($running) {
        $files = @()
        if (Test-Path -LiteralPath $global:database_menu_dir -PathType Container) {
            $files = @(Get-ChildItem -Path $global:database_menu_dir -Filter '*.sqlite' -File)
        }
        $dbs = @($files | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_.Name) })

        $menu   = [Menu]::new([DatabaseMenu]::GetMainJson($dbs, $global:database_menu_dir))
        $choice = $menu.Show()

        $idx = 0
        if ([int]::TryParse($choice, [ref]$idx)) {
            if ($idx -ge 1 -and $idx -le $dbs.Count) {
                dbm_RunTablesMenu $files[$idx - 1].FullName
            } else {
                [DatabaseMenu]::Notice('Numéro invalide.', 'Red')
            }
            continue
        }

        switch ($choice.ToUpper()) {
            'R' {
                if ($dbs.Count -eq 0) {
                    [DatabaseMenu]::Notice("Aucune base disponible dans $global:database_menu_dir.", 'Red')
                } elseif ($dbs.Count -eq 1) {
                    dbm_RunFreeQuery $files[0].FullName
                } else {
                    $n = dbm_ChooseDatabase $dbs
                    if ($n -ge 0) { dbm_RunFreeQuery $files[$n].FullName }
                }
            }
            'C' {
                db_create
                [DatabaseMenu]::Pause()
            }
            'P' { dbm_SettingsLoop }
            { $_ -in '', 'Q' } { $running = $false }
            default { [DatabaseMenu]::Notice('Choix invalide.', 'Red') }
        }
    }
}