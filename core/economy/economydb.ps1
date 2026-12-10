# EconomyDb : base SQLite unique du core economy (persistent_data/database/economy.sqlite)
# Table meta : economy_meta. AfterMigrate : semis des catalogues enregistres (SeedCatalogs).
# Regles d'ecriture des migrations : en-tete de core/database/sqlitestore.ps1.

class EconomyDb : SqliteStore {
    EconomyDb([string]$path) : base($path, 'EconomyDb', @('PRAGMA foreign_keys = ON;', 'PRAGMA busy_timeout = 3000;'), $global:economy_migrations_path) {}

    static [EconomyDb] GetInstance() {
        if ($null -eq $global:economy_db) {
            $i = [EconomyDb]::new($global:economy_db_path)
            $i.Migrate()
            $global:economy_db = $i
        }
        return $global:economy_db
    }

    # [object] et non [string] : un retour [string] convertirait $null en '' (clé absente indétectable)
    [object] GetMeta([string]$key) {
        $v = $this.Scalar("SELECT value FROM economy_meta WHERE key=@k;", @{ k = $key })
        if ($null -eq $v) { return $null }
        return [string]$v
    }

    [void] SetMeta([string]$key, [string]$value) {
        $this.Query("INSERT INTO economy_meta (key,value) VALUES (@k,@v) ON CONFLICT(key) DO UPDATE SET value=excluded.value;", @{ k = $key; v = $value }) | Out-Null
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

    static [int] SeedItems([EconomyDb]$db, [object[]]$items, [int]$sortStart) {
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
            $db.Query("INSERT OR IGNORE INTO item (name, description, price, category, metadata, seed_quantity, sort_order, rarity) VALUES (@name,@description,@price,@category,@metadata,@qty,@sort,@rarity)", @{
                rarity      = [int](& $g $it 'Rarity' 0)
                name        = [string](& $g $it 'Name' '')
                description = $(if ($null -eq $desc) { [DBNull]::Value } else { [string]$desc })
                price       = [int](& $g $it 'Price' 0)
                category    = $(if ($null -eq $cat) { [DBNull]::Value } else { [string]$cat })
                metadata    = [EconomyDb]::ToJson($meta)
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
            Write-Host "[EconomyDb] renommage impossible : $path" -ForegroundColor Yellow
        }
    }

    # Seme les sources de catalogue enregistrees (Add-EconomyCatalog) ; idempotent (empreinte SHA256 tracee en meta)
    [void] SeedCatalogs() {
        foreach ($src in @($global:economy_catalog_sources)) {
            if ($null -eq $src) { continue }
            if (-not (Test-Path -LiteralPath $src.Path -PathType Leaf)) {
                Write-Warning "[EconomyDb] catalogue '$($src.Name)' introuvable : $($src.Path)"
                continue
            }
            $key = "catalog.$($src.Name)"
            $hash = (Get-FileHash -LiteralPath $src.Path -Algorithm SHA256).Hash
            if ($this.GetMeta($key) -eq $hash) { continue }

            $cat = Get-Content -LiteralPath $src.Path -Raw -Encoding utf8 | ConvertFrom-Json
            $self = $this
            $srcName = [string]$src.Name
            $body = {
                if ($cat.PSObject.Properties['Effects'] -and $null -ne $cat.Effects) {
                    foreach ($p in $cat.Effects.PSObject.Properties) {
                        $e = $p.Value
                        $pb = $e.PSObject.Properties['base']
                        $pm = $e.PSObject.Properties['max']
                        $pr = $e.PSObject.Properties['requires']
                        $ps = $e.PSObject.Properties['short']
                        $self.Query("INSERT OR IGNORE INTO item_effect (key,app,label,format,kind,base,max,requires) VALUES (@key,@app,@label,@format,@kind,@base,@max,@requires)", @{
                            key      = [string]$p.Name
                            app      = [string]$e.app
                            label    = [string]$e.label
                            format   = [string]$e.format
                            kind     = [string]$e.kind
                            base     = $(if ($pb -and $null -ne $pb.Value) { [int]$pb.Value } else { [DBNull]::Value })
                            max      = $(if ($pm -and $null -ne $pm.Value) { [int]$pm.Value } else { [DBNull]::Value })
                            requires = $(if ($pr -and $null -ne $pr.Value) { [string]$pr.Value } else { [DBNull]::Value })
                        }) | Out-Null
                        # le catalogue fait foi pour le libelle court des effets deja en base
                        $self.Query("UPDATE item_effect SET short=@short WHERE key=@key", @{
                            key   = [string]$p.Name
                            short = $(if ($ps -and $null -ne $ps.Value) { [string]$ps.Value } else { [DBNull]::Value })
                        }) | Out-Null
                    }
                }
                $items = @($cat.ItemsAvailable | Where-Object { $null -ne $_ })
                $sortStart = [int]$self.Scalar('SELECT COALESCE(MAX(sort_order)+1,0) FROM item WHERE sort_order < 9999')
                [EconomyDb]::SeedItems($self, $items, $sortStart) | Out-Null
                foreach ($it in $items) {
                    # le catalogue fait foi pour la rarete des items deja en base
                    $pr = $it.PSObject.Properties['rarity']
                    $self.Query("UPDATE item SET rarity=@r WHERE name=@n", @{ r = $(if ($pr -and $null -ne $pr.Value) { [int]$pr.Value } else { 0 }); n = [string]$it.name }) | Out-Null
                    $self.Query("INSERT OR IGNORE INTO merchant_stock (item_name, qty_available, qty_sold) SELECT name, seed_quantity, 0 FROM item WHERE name=@n", @{ n = [string]$it.name }) | Out-Null
                    if ([int]$self.Scalar('SELECT COUNT(*) FROM merchant_stock WHERE item_name=@n', @{ n = [string]$it.name }) -ne 1) {
                        throw "[EconomyDb] semis du catalogue '$srcName' : stock manquant pour '$($it.name)'"
                    }
                }
                $self.SetMeta($key, $hash)
            }.GetNewClosure()
            $this.InTx($body)
        }
    }

    hidden [void] AfterMigrate() {
        # semis des catalogues enregistres (apres migrations et reprise de donnees)
        $this.SeedCatalogs()
    }
}
