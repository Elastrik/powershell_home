# SqliteStore : base des classes d'acces a une base SQLite (connexion courte, transactions imbriquees).
# Nouvelle base : classe derivee qui passe chemin, libelle des messages, pragmas et dossier des migrations
# au constructeur ; son etape propre apres migration se met dans AfterMigrate().
#
# Regles d'ecriture des migrations (<dossier>/NNN_nom.ps1) :
#  - ne jamais appeler GetInstance() (la base est en cours de creation) ;
#  - ajouter `| Out-Null` sur tous les appels (Query, SetMeta, ...) ;
#  - la derniere sortie de Up doit etre $true (succes) ou $false (echec) ;
#  - les scriptblocks n'utilisent que `param($db)` ou `param([<Store>]$db)`, et des variables globales ;
#  - le fichier renvoie une hashtable : @{ Version; Name; Up; PostCommit (optionnel) }.

class SqliteStore {
    [DataBaseManager] $db
    [string] $DbPath
    [int] $txDepth = 0
    [bool] $rollbackOnly = $false
    hidden [string] $Label
    hidden [string[]] $Pragmas
    hidden [string] $MigrationsPath

    SqliteStore([string]$path, [string]$label, [string[]]$pragmas, [string]$migrationsPath) {
        $this.DbPath = $path
        $this.db = [DataBaseManager]::new($path, $false)   # cree le fichier et son dossier
        $this.Label = $label
        $this.Pragmas = $pragmas
        $this.MigrationsPath = $migrationsPath
    }

    hidden [void] Open() {
        if (-not $this.db.IsConnected()) {
            $this.db.Connect()
            foreach ($pragma in $this.Pragmas) {
                $this.db.Query($pragma) | Out-Null
            }
        }
        if (-not $this.db.IsConnected()) {
            throw "[$($this.Label)] connexion impossible"
        }
    }

    [object[]] Query([string]$sql) {
        return $this.Query($sql, $null)
    }

    [object[]] Query([string]$sql, [hashtable]$p) {
        $this.Open()
        # En transaction, db.ThrowOnError = $true : toute erreur SQL leve (connexion conservee)
        if ($null -eq $p) {
            $r = $this.db.Query($sql)
        } else {
            $r = $this.db.Query($sql, $p)
        }
        if ($this.txDepth -eq 0) {
            $this.db.Disconnect()
        }
        if ($null -eq $r) { return @() }
        return @($r)
    }

    [object] Scalar([string]$sql) {
        return $this.Scalar($sql, $null)
    }

    [object] Scalar([string]$sql, [hashtable]$params) {
        $r = $this.Query($sql, $params)
        if ($r.Count -eq 0) { return $null }
        $prop = $r[0].PSObject.Properties | Select-Object -First 1
        if ($null -eq $prop -or $prop.Value -is [DBNull]) { return $null }
        return $prop.Value
    }

    [void] BeginTx() {
        $this.Open()
        if ($this.txDepth -eq 0) {
            $this.db.ThrowOnError = $true
            try {
                $this.db.Query("BEGIN TRANSACTION;") | Out-Null
            } catch {
                $this.db.ThrowOnError = $false
                $this.db.Disconnect()
                throw
            }
        }
        $this.txDepth++
    }

    [void] CommitTx() {
        # Aucune transaction active (deja annulee par un rollback imbrique) : jamais de COMMIT
        if ($this.txDepth -eq 0) { return }
        $this.txDepth--
        if ($this.txDepth -eq 0) {
            $wasRollbackOnly = $this.rollbackOnly
            $this.rollbackOnly = $false
            try {
                if ($wasRollbackOnly) {
                    $this.db.Query("ROLLBACK;") | Out-Null
                } else {
                    try {
                        $this.db.Query("COMMIT;") | Out-Null
                    } catch {
                        # COMMIT refuse : la transaction reste ouverte et garde son verrou
                        $commitError = $_
                        try { $this.db.Query("ROLLBACK;") | Out-Null } catch {}
                        throw $commitError
                    }
                }
            } finally {
                $this.db.ThrowOnError = $false
                $this.db.Disconnect()
            }
            if ($wasRollbackOnly) {
                throw "[$($this.Label)] transaction annulee (rollback imbrique)"
            }
        }
    }

    [void] RollbackTx() {
        if ($this.txDepth -gt 1) {
            # imbrique : on marque rollback-only, le niveau externe annulera
            $this.rollbackOnly = $true
            $this.txDepth--
            return
        }
        try {
            if ($this.txDepth -gt 0) {
                $this.db.Query("ROLLBACK;") | Out-Null
            }
        } finally {
            $this.rollbackOnly = $false
            $this.txDepth = 0
            $this.db.ThrowOnError = $false
            $this.db.Disconnect()
        }
    }

    [void] InTx([scriptblock]$body) {
        $this.BeginTx()
        try {
            & $body | Out-Null
            $this.CommitTx()
        } catch {
            $this.RollbackTx()
            throw
        }
    }

    # Applique les migrations de version superieure a user_version, puis AfterMigrate()
    [void] Migrate() {
        $cur = [int]($this.Scalar("PRAGMA user_version;"))

        if (-not (Test-Path -LiteralPath $this.MigrationsPath)) {
            throw "[$($this.Label)] dossier des migrations introuvable : $($this.MigrationsPath)"
        }
        $all = @()
        foreach ($f in (Get-ChildItem -LiteralPath $this.MigrationsPath -Filter *.ps1 | Sort-Object Name)) {
            $out = & $f.FullName
            $m = $out | Where-Object { $_ -is [hashtable] } | Select-Object -Last 1
            if ($null -ne $m) { $all += $m }
        }
        $pending = @($all | Where-Object { [int]$_.Version -gt $cur } | Sort-Object { [int]$_.Version })

        # sauvegarde avant evolution du schema ; si la copie echoue, aucune migration n'est appliquee
        if ($pending.Count -gt 0 -and $cur -gt 0) {
            $this.db.Disconnect()
            Copy-Item -LiteralPath $this.DbPath -Destination "$($this.DbPath).bak-v$cur" -Force -ErrorAction Stop
        }

        foreach ($m in $pending) {
            $this.BeginTx()
            try {
                $res = @(& $m.Up $this)
                if (-not ($res.Count -gt 0 -and $res[-1] -eq $true)) { throw 'Up n''a pas renvoyé $true' }
                $this.db.Query("PRAGMA user_version = $([int]$m.Version);") | Out-Null
                $this.CommitTx()
            } catch {
                $cause = $_.Exception.Message
                # un ROLLBACK refuse (transaction deja close par SQLite) ne doit pas masquer la cause
                try { $this.RollbackTx() } catch {}
                throw "[$($this.Label)] migration $($m.Version) $($m.Name) échouée : $cause"
            }
            if ($m.PostCommit) {
                try {
                    & $m.PostCommit $this | Out-Null
                } catch {
                    Write-Warning "[$($this.Label)] PostCommit $($m.Name) en erreur : $($_.Exception.Message)"
                }
            }
        }

        $this.AfterMigrate()
    }

    # Etape propre a une base derivee, executee a chaque Migrate (meme sans migration en attente)
    hidden [void] AfterMigrate() {}
}
