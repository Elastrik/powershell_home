# SailorDb : base SQLite unique de Sailor (persistent_data/database/sailor.sqlite)
#
# Regles d'ecriture des migrations (migrations/NNN_nom.ps1) :
#  - ne jamais appeler GetInstance() (la base est en cours de creation) ;
#  - ajouter `| Out-Null` sur tous les appels (Query, SetMeta, ...) ;
#  - la derniere sortie de Up doit etre $true (succes) ou $false (echec) ;
#  - les scriptblocks n'utilisent que `param($db)` et des variables globales.
#  - le fichier renvoie une hashtable : @{ Version; Name; Up; PostCommit (optionnel) }

class SailorDb {
    [DataBaseManager] $db
    [string] $DbPath
    [int] $txDepth = 0
    [bool] $rollbackOnly = $false

    SailorDb([string]$path) {
        $this.DbPath = $path
        $this.db = [DataBaseManager]::new($path, $false)
    }

    static [SailorDb] GetInstance() {
        if ($null -eq $global:sailor_db) {
            $dir = Join-Path $global:persistent_data "database"
            if (-not (Test-Path -LiteralPath $dir)) {
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
            }
            $i = [SailorDb]::new((Join-Path $dir "sailor.sqlite"))
            $i.Migrate()
            $global:sailor_db = $i
        }
        return $global:sailor_db
    }

    hidden [void] Open() {
        if (-not $this.db.IsConnected()) {
            $this.db.Connect()
            $this.db.Query("PRAGMA foreign_keys = ON;") | Out-Null
            $this.db.Query("PRAGMA busy_timeout = 3000;") | Out-Null
        }
        if (-not $this.db.IsConnected()) {
            throw "[SailorDb] connexion impossible"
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
        if ($null -eq $prop) { return $null }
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
                    $this.db.Query("COMMIT;") | Out-Null
                }
            } finally {
                $this.db.ThrowOnError = $false
                $this.db.Disconnect()
            }
            if ($wasRollbackOnly) {
                throw "[SailorDb] transaction annulee (rollback imbrique)"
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

    # [object] et non [string] : un retour [string] convertirait $null en '' (clé absente indétectable)
    [object] GetMeta([string]$key) {
        $v = $this.Scalar("SELECT value FROM sailor_meta WHERE key=@k;", @{ k = $key })
        if ($null -eq $v) { return $null }
        return [string]$v
    }

    [void] SetMeta([string]$key, [string]$value) {
        $this.Query("INSERT INTO sailor_meta (key,value) VALUES (@k,@v) ON CONFLICT(key) DO UPDATE SET value=excluded.value;", @{ k = $key; v = $value }) | Out-Null
    }

    static [string] ToJson($v) {
        return (ConvertTo-Json -InputObject $v -Compress -Depth 10)
    }

    static [object] FromJson([string]$s) {
        if ([string]::IsNullOrWhiteSpace($s)) { return @{} }
        $r = ConvertFrom-Json -InputObject $s -AsHashtable
        return $r
    }

    static [string] Now() {
        return (Get-Date -AsUTC).ToString("o")
    }

    static [int] SeedItems([SailorDb]$db, [object[]]$items, [int]$sortStart) {
        $g = {
            param($it, $n, $d)
            if ($it -is [hashtable]) {
                if ($it.ContainsKey($n)) { return $it[$n] }
                return $d
            }
            $pp = $it.PSObject.Properties[$n]
            if ($pp -and $null -ne $pp.Value) { return $pp.Value }
            return $d
        }
        $n = 0
        $i = 0
        foreach ($it in $items) {
            $desc = & $g $it 'Description' $null
            $cat = & $g $it 'Category' $null
            $meta = & $g $it 'Metadata' $null
            if ($null -eq $meta) { $meta = @{} }
            $db.Query("INSERT OR IGNORE INTO item (name, description, price, category, metadata, seed_quantity, sort_order) VALUES (@name,@description,@price,@category,@metadata,@qty,@sort)", @{
                name        = [string](& $g $it 'Name' '')
                description = $(if ($null -eq $desc) { [DBNull]::Value } else { [string]$desc })
                price       = [int](& $g $it 'Price' 0)
                category    = $(if ($null -eq $cat) { [DBNull]::Value } else { [string]$cat })
                metadata    = [SailorDb]::ToJson($meta)
                qty         = [int](& $g $it 'Quantity' 1)
                sort        = $sortStart + $i
            }) | Out-Null
            $i++
            $n++
        }
        return $n
    }

    static [void] RenameLegacy([string]$path) {
        if (-not (Test-Path -LiteralPath $path)) { return }
        $target = "$path.migrated"
        if (Test-Path -LiteralPath $target) {
            $target = "$path.migrated-$(Get-Date -Format yyyyMMddHHmmss)"
        }
        try {
            Move-Item -LiteralPath $path -Destination $target -Force -ErrorAction Stop
        } catch {
            Write-Host "[SailorDb] renommage impossible : $path" -ForegroundColor Yellow
        }
    }

    [void] Migrate() {
        $cur = [int]($this.Scalar("PRAGMA user_version;"))

        $dir = Join-Path $global:sailor_db_module_path "migrations"
        $all = @()
        if (Test-Path -LiteralPath $dir) {
            foreach ($f in (Get-ChildItem -LiteralPath $dir -Filter *.ps1 | Sort-Object Name)) {
                $out = & $f.FullName
                $m = $out | Where-Object { $_ -is [hashtable] } | Select-Object -Last 1
                if ($null -ne $m) { $all += $m }
            }
        }
        $pending = @($all | Where-Object { [int]$_.Version -gt $cur } | Sort-Object { [int]$_.Version })

        if ($pending.Count -gt 0 -and $cur -gt 0) {
            $this.db.Disconnect()
            Copy-Item -LiteralPath $this.DbPath -Destination "$($this.DbPath).bak-v$cur" -Force
        }

        foreach ($m in $pending) {
            $this.BeginTx()
            $ok = $false
            try {
                $res = @(& $m.Up $this)
                $ok = ($res.Count -gt 0 -and $res[-1] -eq $true)
            } catch {
                Write-Host $_ -ForegroundColor Red
                $ok = $false
            }
            if (-not $ok) {
                $this.RollbackTx()
                $msg = "[SailorDb] migration $($m.Version) $($m.Name) échouée"
                Write-Host $msg -ForegroundColor Red
                throw $msg
            }
            $this.db.Query("PRAGMA user_version = $([int]$m.Version);") | Out-Null
            $this.CommitTx()
            if ($m.PostCommit) {
                try {
                    & $m.PostCommit $this | Out-Null
                } catch {
                    Write-Host "[SailorDb] PostCommit $($m.Name) en erreur : $_" -ForegroundColor Yellow
                }
            }
        }

        # Rattrapage : renomme les anciennes bases deja migrees.
        # Shortcut : ancienne base database/shortcut.sqlite (pool de connexions vide avant renommage).
        $legacy = @( @{ Store='shortcut'; Path=(Join-Path $global:persistent_data 'database/shortcut.sqlite') } )
        foreach ($e in $legacy) {
            if ($null -ne $this.GetMeta("legacy.$($e.Store)") -and (Test-Path -LiteralPath $e.Path)) {
                try { $t = 'System.Data.SQLite.SQLiteConnection' -as [type]; if ($t) { $t::ClearAllPools() } } catch {}
                [SailorDb]::RenameLegacy($e.Path)
            }
        }
    }
}
