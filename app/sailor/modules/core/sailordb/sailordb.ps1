# SailorDb : base SQLite unique de Sailor (persistent_data/database/sailor.sqlite)
# Table meta : sailor_meta. AfterMigrate : renommage de l'ancienne base shortcut.sqlite deja reprise.
# Regles d'ecriture des migrations : en-tete de core/database/sqlitestore.ps1.

class SailorDb : SqliteStore {
    SailorDb([string]$path) : base($path, 'SailorDb', @('PRAGMA foreign_keys = ON;', 'PRAGMA busy_timeout = 3000;'), (Join-Path $global:sailor_db_module_path 'migrations')) {}

    static [SailorDb] GetInstance() {
        if ($null -eq $global:sailor_db) {
            $i = [SailorDb]::new((Join-Path $global:persistent_data 'database/sailor.sqlite'))
            $i.Migrate()
            $global:sailor_db = $i
        }
        return $global:sailor_db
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

    hidden [void] AfterMigrate() {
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
