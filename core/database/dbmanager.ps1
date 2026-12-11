class DataBaseManager {
    [string] $DbPath
    $Connection
    [bool]   $Verbose = $false
    [bool]   $ThrowOnError = $false
    [string] $LastError = $null

    # Constructeur standard (silencieux)
    DataBaseManager([string] $dbPath) {
        $this.Init($dbPath, $false)
    }

    # Constructeur avec contrôle explicite de la verbosité (usage CLI)
    DataBaseManager([string] $dbPath, [bool] $verbose) {
        $this.Init($dbPath, $verbose)
    }

    hidden [void] Init([string] $dbPath, [bool] $verbose) {
        $this.Verbose = $verbose
        $this.Connection = $null
        $this.DbPath = $dbPath
        if (-not (Test-Path $this.DbPath)) {
            New-Item -Path $this.DbPath -ItemType File -Force | Out-Null
            if ($this.Verbose) {
                Write-Host "Base de données créée : $($this.DbPath)" -ForegroundColor Green
            }
        }
    }

    [bool] CheckConfig() {
        if (-not (Test-Path $this.DbPath)) {
            Write-Host "Base de données introuvable : $($this.DbPath)" -ForegroundColor Red
            return $false
        }
        if (-not $this.IsConnected()) {
            Write-Host "Connexion à la base de données introuvable : $($this.DbPath)" -ForegroundColor Red
            return $false
        }
        return $true
    }

    [bool] IsConnected() {
        return ($null -ne $this.Connection)
    }

    [void] Connect() {
        if ($this.IsConnected()) {
            return
        }
        try {
            $this.Connection = New-SQLiteConnection -DataSource $this.DbPath
            if ($this.Verbose) {
                Write-Host "Connexion à la base de données établie : $($this.DbPath)" -ForegroundColor Green
            }
        }
        catch {
            $this.LastError = $_.Exception.Message
            Write-Host "Erreur de connexion : $($_.Exception.Message)" -ForegroundColor Red
            $this.Connection = $null
        }
    }

    [void] Disconnect() {
        if (-not $this.IsConnected()) {
            return
        }
        try {
            $this.Connection.Close()
            $this.Connection.Dispose()
        }
        catch {
            # connexion déjà fermée / invalide : ignoré volontairement
        }
        $this.Connection = $null
        if ($this.Verbose) {
            Write-Host "Connexion fermée : $($this.DbPath)" -ForegroundColor DarkGray
        }
    }

    # Exécute une requête SQL simple (SELECT ou écriture). Connecte automatiquement si besoin.
    [object[]] Query([string] $sql) {
        return $this.Query($sql, $null)
    }

    # Exécution équivalente à Invoke-SqliteQuery (PSSQLite), avec attente bornée
    # et commande libérée même en cas d'échec (sinon elle retient le verrou).
    hidden [object] ExecuteRows([string] $sql, [hashtable] $parameters) {
        # lu à chaque exécution : un réglage modifié s'applique aux instances existantes
        $timeout = $global:database_query_timeout -as [int]
        if ($null -eq $timeout -or $timeout -lt 1 -or $timeout -gt 600) { $timeout = 10 }

        $cmd = $null
        $adapter = $null
        $ds = [System.Data.DataSet]::new()
        try {
            $cmd = $this.Connection.CreateCommand()
            $cmd.CommandText = $sql
            $cmd.CommandTimeout = $timeout
            if ($null -ne $parameters) {
                foreach ($p in $parameters.GetEnumerator()) {
                    $value = $p.Value
                    if ($null -eq $value) { $value = [DBNull]::Value }
                    elseif ($value -is [datetime]) { $value = $value.ToString("yyyy-MM-dd HH:mm:ss") }
                    $cmd.Parameters.AddWithValue("@$($p.Key)", $value) | Out-Null
                }
            }
            # New-Object : le type n'existe qu'une fois PSSQLite importé
            $adapter = New-Object -TypeName System.Data.SQLite.SQLiteDataAdapter -ArgumentList $cmd
            [void]$adapter.Fill($ds)
        }
        finally {
            if ($null -ne $adapter) { $adapter.Dispose() }
            if ($null -ne $cmd) { $cmd.Dispose() }
        }

        if ($ds.Tables.Count -eq 0 -or $ds.Tables[0].Rows.Count -eq 0) { return $null }
        $table = $ds.Tables[0]
        $rows = [System.Collections.Generic.List[object]]::new()
        foreach ($row in $table.Rows) {
            $o = [psobject]::new()
            foreach ($column in $table.Columns) {
                $value = $null
                if (-not $row.IsNull($column)) { $value = $row[$column] }
                $o.PSObject.Properties.Add([System.Management.Automation.PSNoteProperty]::new($column.ColumnName, $value))
            }
            $rows.Add($o)
        }
        return $rows.ToArray()
    }

    # Exécute une requête SQL paramétrée (protection anti-injection par paramètres @nom).
    [object[]] Query([string] $sql, [hashtable] $parameters) {
        $this.LastError = $null
        if (-not $this.IsConnected()) {
            $this.Connect()
        }
        if (-not $this.IsConnected()) {
            if ([string]::IsNullOrEmpty($this.LastError)) {
                $this.LastError = "Impossible d'exécuter la requête : pas de connexion active."
            }
            if ($this.ThrowOnError) {
                throw [System.InvalidOperationException]::new($this.LastError)
            }
            Write-Host "Impossible d'exécuter la requête : pas de connexion active." -ForegroundColor Red
            return $null
        }

        if ($this.Verbose) {
            Write-Host "Executing query : $sql" -ForegroundColor White
        }

        $result = $null
        try {
            # toute erreur SQL passe par le catch (LastError renseigné) ;
            # le catch décide ensuite de lever (ThrowOnError) ou d'afficher et renvoyer $null
            $result = $this.ExecuteRows($sql, $parameters)
        }
        catch {
            $this.LastError = $_.Exception.Message
            if ($this.ThrowOnError) {
                throw
            }
            Write-Host "Erreur SQL : $($_.Exception.Message)" -ForegroundColor Red
            return $null
        }

        if ($this.Verbose) {
            if ($null -ne $result) {
                Write-Host "Query result : $(@($result).Count) ligne(s)" -ForegroundColor Cyan
            }
            else {
                Write-Host "Query executed (no data)" -ForegroundColor Yellow
            }
        }

        return $result
    }

    # --- Transactions ---

    [void] BeginTransaction() {
        $this.Query("BEGIN TRANSACTION;") | Out-Null
    }

    [void] Commit() {
        $this.Query("COMMIT;") | Out-Null
    }

    [void] Rollback() {
        $this.Query("ROLLBACK;") | Out-Null
    }

    # --- Utilitaires métier ---

    # Lignes insérées, modifiées ou supprimées (déclencheurs compris) depuis l'ouverture de la
    # connexion courante ; 0 hors connexion. Ne touche pas à LastError.
    [long] TotalChanges() {
        if (-not $this.IsConnected()) {
            return 0
        }
        return $this.ExecuteRows('SELECT total_changes() AS n;', $null)[0].n
    }

    [bool] TableExists([string] $tableName) {
        $result = $this.Query(
            "SELECT name FROM sqlite_master WHERE type='table' AND name = @name;",
            @{ name = $tableName }
        )
        return ($null -ne $result -and @($result).Count -gt 0)
    }

    [string[]] GetTables() {
        $result = $this.Query("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%';")
        if ($null -eq $result) {
            return @()
        }
        return @($result | ForEach-Object { $_.name })
    }

    # --- Affichage CLI (prend directement des objets, plus de JSON intermédiaire) ---

    [void] DisplayResult([object[]] $rows) {
        if ($null -eq $rows -or @($rows).Count -eq 0) {
            Write-Host "Aucun résultat." -ForegroundColor Yellow
            return
        }
        Write-Host "`nRésultats ($(@($rows).Count) ligne(s)) :" -ForegroundColor Cyan
        $rows | Format-Table -AutoSize | Out-String | Write-Host -ForegroundColor White
    }
}