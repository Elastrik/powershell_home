# MarketDataDb : base SQLite du core marketdata (persistent_data/database/marketdata.sqlite)
# Table meta : marketdata_meta. AfterMigrate : semis des catalogues d'actifs enregistres (SeedAssets).
# Regles d'ecriture des migrations : en-tete de core/database/sqlitestore.ps1.

class MarketDataDb : SqliteStore {
    MarketDataDb([string]$path) : base($path, 'MarketDataDb', @('PRAGMA busy_timeout = 3000;'), $global:marketdata_migrations_path) {}

    static [MarketDataDb] GetInstance() {
        if ($null -eq $global:marketdata_db) {
            $i = [MarketDataDb]::new($global:marketdata_db_path)
            $i.Migrate()
            $global:marketdata_db = $i
        }
        return $global:marketdata_db
    }

    # [object] et non [string] : un retour [string] convertirait $null en '' (cle absente indetectable)
    [object] GetMeta([string]$key) {
        $v = $this.Scalar("SELECT value FROM marketdata_meta WHERE key=@k;", @{ k = $key })
        if ($null -eq $v) { return $null }
        return [string]$v
    }

    [void] SetMeta([string]$key, [string]$value) {
        $this.Query("INSERT INTO marketdata_meta (key,value) VALUES (@k,@v) ON CONFLICT(key) DO UPDATE SET value=excluded.value;", @{ k = $key; v = $value }) | Out-Null
    }

    static [string] Now() {
        return (Get-Date -AsUTC).ToString("o")
    }

    # Seme les catalogues d'actifs enregistres (Register-MarketAssets) ; idempotent (empreinte SHA256 en meta).
    # Un actif retire de son catalogue est desactive, son historique reste.
    [void] SeedAssets() {
        foreach ($src in @($global:marketdata_asset_sources)) {
            if ($null -eq $src) { continue }
            if (-not (Test-Path -LiteralPath $src.Path -PathType Leaf)) {
                Write-Warning "[MarketDataDb] catalogue d'actifs '$($src.Source)' introuvable : $($src.Path)"
                continue
            }
            $key = "assets.$($src.Source)"
            $hash = (Get-FileHash -LiteralPath $src.Path -Algorithm SHA256).Hash
            if ($this.GetMeta($key) -eq $hash) { continue }

            $assets = @(Get-Content -LiteralPath $src.Path -Raw -Encoding utf8 | ConvertFrom-Json)
            $self = $this
            $source = [string]$src.Source
            $this.InTx({
                    $self.Query('UPDATE asset SET enabled=0 WHERE source=@s', @{ s = $source }) | Out-Null
                    foreach ($a in $assets) {
                        $self.Query('INSERT INTO asset (symbol,name,provider,provider_ref,color,source,enabled) VALUES (@sym,@n,@p,@r,@c,@s,1) ON CONFLICT(symbol) DO UPDATE SET name=excluded.name, provider=excluded.provider, provider_ref=excluded.provider_ref, color=excluded.color, source=excluded.source, enabled=1', @{
                                sym = [string]$a.symbol; n = [string]$a.name; p = [string]$a.provider
                                r = [string]$a.ref; c = [string]$a.color; s = $source
                            }) | Out-Null
                        # actif sans historique : le prochain Update ne doit pas attendre demain
                        if ([int]$self.Scalar('SELECT COUNT(*) FROM price_daily WHERE symbol=@sym', @{ sym = [string]$a.symbol }) -eq 0) {
                            $self.Query("DELETE FROM marketdata_meta WHERE key='last_success_day'") | Out-Null
                        }
                    }
                    $self.SetMeta($key, $hash)
                }.GetNewClosure())
        }
    }

    hidden [void] AfterMigrate() {
        # semis des catalogues enregistres (apres migrations)
        $this.SeedAssets()
    }
}
