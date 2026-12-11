# DungeDb : base SQLite de l'app (persistent_data/database/dunge.sqlite), pattern EconomyDb
# Regles d'ecriture des migrations : en-tete de core/database/sqlitestore.ps1.

class DungeDb : SqliteStore {
    DungeDb([string]$path) : base($path, 'DungeDb', @('PRAGMA foreign_keys = ON;', 'PRAGMA busy_timeout = 3000;'), $global:dunge_migrations_path) {}

    static [DungeDb] GetInstance() {
        if ($null -eq $global:dunge_db) {
            $i = [DungeDb]::new($global:dunge_db_path)
            $i.Migrate()
            $global:dunge_db = $i
        }
        return $global:dunge_db
    }

    # INSERT puis id genere (meme connexion obligatoire)
    [long] Insert([string] $sql, [hashtable] $p) {
        $this.BeginTx()
        try {
            $this.Query($sql, $p) | Out-Null
            $id = [long]$this.Scalar('SELECT last_insert_rowid()')
            $this.CommitTx()
            return $id
        } catch {
            $this.RollbackTx()
            throw
        }
    }

    static [string] ToJson($v) {
        return (ConvertTo-Json -InputObject $v -Compress -Depth 10)
    }

    static [hashtable] FromJson([object] $s) {
        if ($null -eq $s -or $s -is [DBNull] -or [string]::IsNullOrWhiteSpace([string]$s)) { return @{} }
        return (ConvertFrom-Json -InputObject ([string]$s) -AsHashtable)
    }

    static [string] Now() {
        return (Get-Date -AsUTC).ToString("o")
    }
}
