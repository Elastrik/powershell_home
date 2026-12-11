# Classes metier du scheduler : JobSchedule (recurrence), SchedulerStore (SQLite), SchedulerTask (tache Windows)
# Pre-requis : DataBaseManager charge (core/database).

class JobSchedule {
    [string] $Type = ''
    [int]    $IntervalMinutes = 0
    [string] $AtTime = ''
    [string] $DaysOfWeek = ''    # "1,3,5" (1 = lundi ... 7 = dimanche)
    [string] $RunAt = ''         # ISO 's'

    # --- normalisation ---

    static [string] Str([object] $v) {
        if ($null -eq $v -or $v -is [System.DBNull]) { return '' }
        return [string]$v
    }

    static [string] NormDays([object] $v) {
        $set = [System.Collections.Generic.SortedSet[int]]::new()
        foreach ($item in @($v)) {
            if ($null -eq $item -or $item -is [System.DBNull]) { continue }
            foreach ($piece in ([string]$item -split ',')) {
                $t = $piece.Trim()
                if ($t -eq '') { continue }
                $n = 0
                if ([int]::TryParse($t, [ref]$n)) { [void]$set.Add($n) } else { [void]$set.Add(-1) }
            }
        }
        return ($set -join ',')
    }

    static [string] NormTime([string] $t) {
        $d = [datetime]::MinValue
        if ([datetime]::TryParseExact($t.Trim(), 'H:mm', [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$d)) {
            return $d.ToString('HH:mm', [cultureinfo]::InvariantCulture)
        }
        return $t
    }

    static [string] NormRunAt([object] $v) {
        if ($null -eq $v -or $v -is [System.DBNull]) { return '' }
        if ($v -is [datetime]) { return $v.ToString('s', [cultureinfo]::InvariantCulture) }
        $d = [datetime]::MinValue
        if ([datetime]::TryParse([string]$v, [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$d)) {
            return $d.ToString('s', [cultureinfo]::InvariantCulture)
        }
        return [string]$v
    }

    # depuis une ligne SQL (colonnes snake_case)
    static [JobSchedule] FromRow([object] $row) {
        $s = [JobSchedule]::new()
        $s.Type = ([JobSchedule]::Str($row.schedule_type)).ToLower()
        $im = [JobSchedule]::Str($row.interval_minutes)
        if ($im -ne '') { $s.IntervalMinutes = [int]$im }
        $s.AtTime = [JobSchedule]::Str($row.at_time)
        $s.DaysOfWeek = [JobSchedule]::Str($row.days_of_week)
        $s.RunAt = [JobSchedule]::Str($row.run_at)
        return $s
    }

    # depuis un objet/hashtable de saisie (ScheduleType, IntervalMinutes, AtTime, DaysOfWeek, RunAt)
    static [JobSchedule] FromInput([object] $job) {
        $s = [JobSchedule]::new()
        $s.Type = ([JobSchedule]::Str($job.ScheduleType)).Trim().ToLower()
        $im = [JobSchedule]::Str($job.IntervalMinutes).Trim()
        if ($im -ne '') {
            $n = 0
            if ([int]::TryParse($im, [ref]$n)) { $s.IntervalMinutes = $n } else { $s.IntervalMinutes = -1 }
        }
        $s.AtTime = [JobSchedule]::NormTime([JobSchedule]::Str($job.AtTime))
        $s.DaysOfWeek = [JobSchedule]::NormDays($job.DaysOfWeek)
        $s.RunAt = [JobSchedule]::NormRunAt($job.RunAt)
        return $s
    }

    # --- validation ---

    hidden [timespan] Tod() {
        $d = [datetime]::ParseExact($this.AtTime, 'H:mm', [cultureinfo]::InvariantCulture)
        return $d.TimeOfDay
    }

    hidden [void] CheckTime() {
        $d = [datetime]::MinValue
        if ([string]::IsNullOrWhiteSpace($this.AtTime)) {
            throw "Planification '$($this.Type)' : l'heure (HH:mm) est requise."
        }
        if (-not [datetime]::TryParseExact($this.AtTime, 'H:mm', [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$d)) {
            throw "Heure invalide '$($this.AtTime)' : format attendu HH:mm (00:00 a 23:59)."
        }
    }

    hidden [int[]] DayList() {
        $list = [System.Collections.Generic.List[int]]::new()
        foreach ($p in ($this.DaysOfWeek -split ',')) {
            if ($p.Trim() -ne '') { $list.Add([int]$p.Trim()) }
        }
        return $list.ToArray()
    }

    [void] Validate() {
        if (@('interval', 'daily', 'weekly', 'once') -notcontains $this.Type) {
            throw "Type de planification inconnu : '$($this.Type)' (attendu : interval, daily, weekly, once)."
        }
        if ($this.Type -eq 'interval') {
            if ($this.IntervalMinutes -lt 1) {
                throw "Planification 'interval' : l'intervalle doit etre un entier >= 1 (minutes)."
            }
        }
        elseif ($this.Type -eq 'daily') {
            $this.CheckTime()
        }
        elseif ($this.Type -eq 'weekly') {
            $this.CheckTime()
            if ([string]::IsNullOrWhiteSpace($this.DaysOfWeek)) {
                throw "Planification 'weekly' : les jours sont requis (1 = lundi ... 7 = dimanche, ex. 1,3,5)."
            }
            foreach ($p in ($this.DaysOfWeek -split ',')) {
                $n = 0
                if (-not [int]::TryParse($p.Trim(), [ref]$n) -or $n -lt 1 -or $n -gt 7) {
                    throw "Jour invalide '$($p.Trim())' : les jours doivent etre compris entre 1 (lundi) et 7 (dimanche)."
                }
            }
        }
        else {
            if ([string]::IsNullOrWhiteSpace($this.RunAt)) {
                throw "Planification 'once' : la date et l'heure d'execution sont requises."
            }
            $d = [datetime]::MinValue
            if (-not [datetime]::TryParse($this.RunAt, [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$d)) {
                throw "Date d'execution invalide '$($this.RunAt)' (ex. 2026-12-31 14:30)."
            }
        }
    }

    # --- calcul de l'echeance ---

    # premiere echeance STRICTEMENT apres $from, arrondie a la minute ; $null si aucune
    [Nullable[datetime]] GetNextRun([datetime] $from) {
        if ($this.Type -eq 'interval') {
            $d = $from.AddMinutes($this.IntervalMinutes)
            return [datetime]::new($d.Year, $d.Month, $d.Day, $d.Hour, $d.Minute, 0)
        }
        if ($this.Type -eq 'daily') {
            $cand = $from.Date.Add($this.Tod())
            if ($cand -gt $from) { return $cand }
            return $cand.AddDays(1)
        }
        if ($this.Type -eq 'weekly') {
            $days = $this.DayList()
            $tod = $this.Tod()
            for ($i = 0; $i -le 7; $i++) {
                $cand = $from.Date.AddDays($i).Add($tod)
                $iso = (([int]$cand.DayOfWeek + 6) % 7) + 1
                if ($cand -gt $from -and $days -contains $iso) { return $cand }
            }
            return $null
        }
        if ($this.Type -eq 'once') {
            $d = [datetime]::Parse($this.RunAt, [cultureinfo]::InvariantCulture)
            if ($d -gt $from) { return $d }
            return $null
        }
        return $null
    }

    [string] ToText() {
        $names = @('', 'lun', 'mar', 'mer', 'jeu', 'ven', 'sam', 'dim')
        if ($this.Type -eq 'interval') { return "toutes les $($this.IntervalMinutes) min" }
        if ($this.Type -eq 'daily') { return "chaque jour a $($this.AtTime)" }
        if ($this.Type -eq 'weekly') {
            $txt = @()
            foreach ($n in $this.DayList()) {
                if ($n -ge 1 -and $n -le 7) { $txt += $names[$n] } else { $txt += "?$n" }
            }
            return "$($txt -join ',') a $($this.AtTime)"
        }
        if ($this.Type -eq 'once') {
            return "une fois le $($this.RunAt.Replace('T', ' '))"
        }
        return "inconnu ($($this.Type))"
    }
}

class SchedulerStore {
    [DataBaseManager] $Db

    SchedulerStore([string] $dbPath) {
        $this.Db = [DataBaseManager]::New($dbPath)
        $this.Db.Connect()
        if (-not $this.Db.IsConnected()) {
            throw "scheduler : connexion SQLite impossible ($dbPath) : $($this.Db.LastError)"
        }
        $this.Db.Query("PRAGMA foreign_keys = ON;") | Out-Null
        $this.EnsureSchema()
        if ($global:scheduler_logs) {
            New-Item -ItemType Directory -Force -Path $global:scheduler_logs | Out-Null
        }
    }

    # --- helpers internes ---

    static [string] Iso([datetime] $d) {
        return $d.ToString('s', [cultureinfo]::InvariantCulture)
    }

    static [object] IsoOrNull([object] $d) {
        if ($null -eq $d -or $d -is [System.DBNull]) { return [System.DBNull]::Value }
        return [SchedulerStore]::Iso([datetime]$d)
    }

    static [object] OrNull([object] $v) {
        if ($null -eq $v -or $v -is [System.DBNull]) { return [System.DBNull]::Value }
        return $v
    }

    # execute une requete parametree ; leve en cas d'erreur ; renvoie toujours un tableau
    hidden [object[]] Q([string] $sql, [hashtable] $p) {
        $old = $this.Db.ThrowOnError
        $this.Db.ThrowOnError = $true
        $r = $null
        try {
            $r = $this.Db.Query($sql, $p)
        }
        finally {
            $this.Db.ThrowOnError = $old
        }
        if ($null -eq $r) { return @() }
        return @($r)
    }

    hidden [int] Changes() {
        $r = $this.Q("SELECT changes() AS c;", $null)
        return [int]$r[0].c
    }

    hidden [hashtable] SchedParams([JobSchedule] $s) {
        $interval = [System.DBNull]::Value
        $at = [System.DBNull]::Value
        $days = [System.DBNull]::Value
        $runAt = [System.DBNull]::Value
        if ($s.Type -eq 'interval') { $interval = $s.IntervalMinutes }
        if ($s.Type -eq 'daily' -or $s.Type -eq 'weekly') { $at = $s.AtTime }
        if ($s.Type -eq 'weekly') { $days = $s.DaysOfWeek }
        if ($s.Type -eq 'once') { $runAt = $s.RunAt }
        return @{ type = $s.Type; interval = $interval; at = $at; days = $days; runat = $runAt }
    }

    hidden [int] MaxOf([object] $job) {
        $max = 0
        if ($null -ne $job.MaxMinutes) { $max = [int]$job.MaxMinutes }
        if ($max -lt 1) {
            if ($global:scheduler_default_max_minutes) { $max = [int]$global:scheduler_default_max_minutes } else { $max = 360 }
        }
        return $max
    }

    # --- schema ---

    [void] EnsureSchema() {
        if ($this.Db.TableExists('jobs') -and $this.Db.TableExists('job_runs')) { return }
        $this.Q(@"
CREATE TABLE IF NOT EXISTS jobs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    script_path TEXT NOT NULL,
    arguments TEXT,
    schedule_type TEXT NOT NULL,
    interval_minutes INTEGER,
    at_time TEXT,
    days_of_week TEXT,
    run_at TEXT,
    enabled INTEGER NOT NULL DEFAULT 1,
    max_minutes INTEGER NOT NULL DEFAULT 360,
    next_run TEXT,
    last_run TEXT,
    last_status TEXT,
    last_exit_code INTEGER,
    running INTEGER NOT NULL DEFAULT 0,
    running_since TEXT,
    created_at TEXT NOT NULL
);
"@, $null) | Out-Null
        $this.Q(@"
CREATE TABLE IF NOT EXISTS job_runs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    job_id INTEGER NOT NULL REFERENCES jobs(id) ON DELETE CASCADE,
    started_at TEXT NOT NULL,
    ended_at TEXT,
    exit_code INTEGER,
    status TEXT,
    log_path TEXT
);
"@, $null) | Out-Null
    }

    # --- CRUD ---

    # $job : ScriptPath, Name, Arguments, ScheduleType, IntervalMinutes, AtTime, DaysOfWeek, RunAt, MaxMinutes, Enabled
    [int] AddJob([object] $job) {
        if ([string]::IsNullOrWhiteSpace([string]$job.Name)) { throw "Job : le nom est requis." }
        if ([string]::IsNullOrWhiteSpace([string]$job.ScriptPath)) { throw "Job : le chemin du script est requis." }
        $s = [JobSchedule]::FromInput($job)
        $s.Validate()

        $now = Get-Date
        $enabled = 1
        if ($null -ne $job.Enabled -and -not [bool]$job.Enabled) { $enabled = 0 }
        $next = [System.DBNull]::Value
        if ($enabled -eq 1) { $next = [SchedulerStore]::IsoOrNull($s.GetNextRun($now)) }

        $p = $this.SchedParams($s)
        $p['name'] = [string]$job.Name
        $p['script'] = [string]$job.ScriptPath
        $p['args'] = [JobSchedule]::Str($job.Arguments)
        $p['enabled'] = $enabled
        $p['max'] = $this.MaxOf($job)
        $p['next'] = $next
        $p['created'] = [SchedulerStore]::Iso($now)

        $this.Q(@"
INSERT INTO jobs (name, script_path, arguments, schedule_type, interval_minutes, at_time, days_of_week, run_at, enabled, max_minutes, next_run, created_at)
VALUES (@name, @script, @args, @type, @interval, @at, @days, @runat, @enabled, @max, @next, @created);
"@, $p) | Out-Null
        $r = $this.Q("SELECT last_insert_rowid() AS id;", $null)
        return [int]$r[0].id
    }

    [object] GetJob([int] $id) {
        $r = $this.Q("SELECT * FROM jobs WHERE id = @id;", @{ id = $id })
        if ($r.Count -eq 0) { return $null }
        return $r[0]
    }

    [object] GetJobByName([string] $name) {
        $r = $this.Q("SELECT * FROM jobs WHERE name = @name;", @{ name = $name })
        if ($r.Count -eq 0) { return $null }
        return $r[0]
    }

    [object[]] GetJobs() {
        return $this.Q("SELECT * FROM jobs ORDER BY id;", $null)
    }

    # $job : memes proprietes que AddJob + Id. next_run recalcule si la planification change.
    [void] UpdateJob([object] $job) {
        $cur = $this.GetJob([int]$job.Id)
        if ($null -eq $cur) { throw "Job introuvable : id $($job.Id)." }
        if ([string]::IsNullOrWhiteSpace([string]$job.Name)) { throw "Job : le nom est requis." }
        if ([string]::IsNullOrWhiteSpace([string]$job.ScriptPath)) { throw "Job : le chemin du script est requis." }
        $s = [JobSchedule]::FromInput($job)
        $s.Validate()

        $p = $this.SchedParams($s)
        $old = [JobSchedule]::FromRow($cur)
        $newKey = "$($s.Type)|$($p['interval'])|$($p['at'])|$($p['days'])|$($p['runat'])"
        $curKey = "$($old.Type)|$(if ($old.Type -eq 'interval') { $old.IntervalMinutes })|$(if ($old.Type -in @('daily','weekly')) { $old.AtTime })|$(if ($old.Type -eq 'weekly') { $old.DaysOfWeek })|$(if ($old.Type -eq 'once') { $old.RunAt })"
        $changed = ($curKey -ne $newKey)

        $next = [SchedulerStore]::OrNull($cur.next_run)
        if ($changed -and [int]$cur.enabled -eq 1) {
            $next = [SchedulerStore]::IsoOrNull($s.GetNextRun((Get-Date)))
        }

        $p['id'] = [int]$job.Id
        $p['name'] = [string]$job.Name
        $p['script'] = [string]$job.ScriptPath
        $p['args'] = [JobSchedule]::Str($job.Arguments)
        $p['max'] = $this.MaxOf($job)
        $p['next'] = $next
        $this.Q(@"
UPDATE jobs SET name = @name, script_path = @script, arguments = @args, schedule_type = @type,
    interval_minutes = @interval, at_time = @at, days_of_week = @days, run_at = @runat,
    max_minutes = @max, next_run = @next
WHERE id = @id;
"@, $p) | Out-Null
    }

    # a la reactivation, next_run est recalcule
    [void] SetEnabled([int] $id, [bool] $enabled) {
        $cur = $this.GetJob($id)
        if ($null -eq $cur) { throw "Job introuvable : id $id." }
        if ($enabled) {
            $s = [JobSchedule]::FromRow($cur)
            $next = [SchedulerStore]::IsoOrNull($s.GetNextRun((Get-Date)))
            $this.Q("UPDATE jobs SET enabled = 1, next_run = @next WHERE id = @id;", @{ id = $id; next = $next }) | Out-Null
        }
        else {
            $this.Q("UPDATE jobs SET enabled = 0 WHERE id = @id;", @{ id = $id }) | Out-Null
        }
    }

    [bool] RemoveJob([int] $id) {
        $this.Q("DELETE FROM jobs WHERE id = @id;", @{ id = $id }) | Out-Null
        return ($this.Changes() -gt 0)
    }

    # --- execution ---

    # jobs actifs, echus, non verrouilles (ou verrou perime)
    [object[]] GetDueJobs([datetime] $now) {
        $rows = $this.Q("SELECT * FROM jobs WHERE enabled = 1 AND next_run IS NOT NULL AND next_run <= @now ORDER BY next_run;", @{ now = [SchedulerStore]::Iso($now) })
        $due = [System.Collections.Generic.List[object]]::new()
        foreach ($r in $rows) {
            if ([int]$r.running -eq 0) { $due.Add($r); continue }
            $since = [datetime]::MinValue
            $txt = [JobSchedule]::Str($r.running_since)
            if ($txt -eq '' -or -not [datetime]::TryParse($txt, [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$since) -or $since.AddMinutes([int]$r.max_minutes) -lt $now) {
                $due.Add($r)
            }
        }
        return $due.ToArray()
    }

    # pose le verrou et ecrit next_run (transaction) ; $false si deja pris par un autre
    [bool] LockJob([int] $id, [datetime] $now, [object] $nextRun) {
        $job = $this.GetJob($id)
        if ($null -eq $job) { return $false }
        $once = ([string]$job.schedule_type -eq 'once') -or ($null -eq $nextRun)
        $nextVal = [System.DBNull]::Value
        if (-not $once) { $nextVal = [SchedulerStore]::IsoOrNull($nextRun) }
        $stale = [SchedulerStore]::Iso($now.AddMinutes(-[int]$job.max_minutes))
        $p = @{
            id    = $id
            now   = [SchedulerStore]::Iso($now)
            next  = $nextVal
            once  = [int]$once
            stale = $stale
        }

        $oldThrow = $this.Db.ThrowOnError
        $this.Db.ThrowOnError = $true
        $began = $false
        $locked = $false
        try {
            $this.Db.BeginTransaction()
            $began = $true
            $this.Db.Query(@"
UPDATE jobs SET running = 1, running_since = @now, next_run = @next,
    enabled = CASE WHEN @once = 1 THEN 0 ELSE enabled END
WHERE id = @id AND (running = 0 OR running_since IS NULL OR running_since < @stale);
"@, $p) | Out-Null
            $locked = ($this.Changes() -gt 0)
            $this.Db.Commit()
            $began = $false
        }
        catch {
            if ($began) {
                try { $this.Db.Rollback() } catch { }
            }
            throw
        }
        finally {
            $this.Db.ThrowOnError = $oldThrow
        }
        return $locked
    }

    # verrou pour une execution manuelle : next_run inchange ; $false si deja en cours
    [bool] LockJobManual([int] $id, [datetime] $now) {
        $job = $this.GetJob($id)
        if ($null -eq $job) { return $false }
        $stale = [SchedulerStore]::Iso($now.AddMinutes(-[int]$job.max_minutes))
        $this.Q("UPDATE jobs SET running = 1, running_since = @now WHERE id = @id AND (running = 0 OR running_since IS NULL OR running_since < @stale);",
            @{ id = $id; now = [SchedulerStore]::Iso($now); stale = $stale }) | Out-Null
        return ($this.Changes() -gt 0)
    }

    [void] ReleaseJob([int] $id, [object] $status, [object] $exitCode) {
        $this.Q("UPDATE jobs SET running = 0, running_since = NULL, last_status = @status, last_exit_code = @code WHERE id = @id;",
            @{ id = $id; status = [SchedulerStore]::OrNull($status); code = [SchedulerStore]::OrNull($exitCode) }) | Out-Null
    }

    # ajoute une ligne d'historique et met a jour last_run
    [int] StartRun([int] $jobId) {
        $now = [SchedulerStore]::Iso((Get-Date))
        $oldThrow = $this.Db.ThrowOnError
        $this.Db.ThrowOnError = $true
        $began = $false
        $runId = 0
        try {
            $this.Db.BeginTransaction()
            $began = $true
            $this.Db.Query("INSERT INTO job_runs (job_id, started_at) VALUES (@j, @s);", @{ j = $jobId; s = $now }) | Out-Null
            $r = $this.Db.Query("SELECT last_insert_rowid() AS id;")
            $runId = [int]@($r)[0].id
            $this.Db.Query("UPDATE jobs SET last_run = @s WHERE id = @j;", @{ j = $jobId; s = $now }) | Out-Null
            $this.Db.Commit()
            $began = $false
        }
        catch {
            if ($began) {
                try { $this.Db.Rollback() } catch { }
            }
            throw
        }
        finally {
            $this.Db.ThrowOnError = $oldThrow
        }
        return $runId
    }

    [void] EndRun([int] $runId, [object] $exitCode, [string] $status, [string] $logPath) {
        $this.Q("UPDATE job_runs SET ended_at = @e, exit_code = @c, status = @s, log_path = @l WHERE id = @id;",
            @{ id = $runId; e = [SchedulerStore]::Iso((Get-Date)); c = [SchedulerStore]::OrNull($exitCode); s = $status; l = $logPath }) | Out-Null
    }

    [object[]] GetRuns([int] $jobId, [int] $limit) {
        return $this.Q("SELECT * FROM job_runs WHERE job_id = @j ORDER BY id DESC LIMIT @l;", @{ j = $jobId; l = $limit })
    }

    [void] Close() {
        if ($null -ne $this.Db) { $this.Db.Disconnect() }
    }
}

class SchedulerTask {
    [string] $Name
    [string] $RunnerPath
    [string] $ProfileName

    SchedulerTask() {
        $this.Init($global:scheduler_task_name)
    }

    SchedulerTask([string] $name) {
        $this.Init($name)
    }

    hidden [void] Init([string] $name) {
        $this.Name = $name
        $this.RunnerPath = Join-Path $global:core_scheduler 'runner.ps1'
        $this.ProfileName = $global:profile_name
    }

    hidden [object] GetTask() {
        return Get-ScheduledTask -TaskName $this.Name -ErrorAction SilentlyContinue
    }

    # comparaison de chemins insensible a la casse ; $false si l'un est vide ou invalide
    static [bool] SamePath([string] $a, [string] $b) {
        if ([string]::IsNullOrWhiteSpace($a) -or [string]::IsNullOrWhiteSpace($b)) { return $false }
        try {
            return [string]::Equals([System.IO.Path]::GetFullPath($a), [System.IO.Path]::GetFullPath($b), [System.StringComparison]::OrdinalIgnoreCase)
        }
        catch { return $false }
    }

    # lit le runner / profil enregistres dans l'action de la tache Windows
    static [pscustomobject] ReadAction([object] $task) {
        $runner = $null
        $taskProfile = $null
        $actionArgs = $task.Actions[0].Arguments
        if ($actionArgs) {
            $m = [regex]::Match($actionArgs, '-File\s+"([^"]+)"')
            if ($m.Success) { $runner = $m.Groups[1].Value }
            $m = [regex]::Match($actionArgs, '-ProfileName\s+"([^"]+)"')
            if ($m.Success) { $taskProfile = $m.Groups[1].Value }
        }
        return [pscustomobject]@{ RunnerPath = $runner; TaskProfile = $taskProfile }
    }

    # tache etrangere : runner different (casse ignoree) ou profil different, ou action illisible
    hidden [bool] IsForeign([object] $task) {
        $a = [SchedulerTask]::ReadAction($task)
        return ((-not [SchedulerTask]::SamePath($a.RunnerPath, $this.RunnerPath)) -or ($a.TaskProfile -ne $this.ProfileName))
    }

    # enregistre la tache si absente, sinon l'active
    [void] Enable() {
        $t = $this.GetTask()
        if ($null -ne $t) {
            if ($this.IsForeign($t)) {
                $a = [SchedulerTask]::ReadAction($t)
                throw "Tache $($this.Name) : runner enregistre $($a.RunnerPath) (profil $($a.TaskProfile)), attendu $($this.RunnerPath) (profil $($this.ProfileName)). Desinscrire la tache ou changer son nom."
            }
            Enable-ScheduledTask -TaskName $this.Name -ErrorAction Stop | Out-Null
            return
        }
        $pwsh = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        $argLine = "-NoProfile -NonInteractive -WindowStyle Hidden -File `"$($this.RunnerPath)`" -ProfileName `"$($this.ProfileName)`""
        $action = New-ScheduledTaskAction -Execute $pwsh -Argument $argLine
        $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 1)
        $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
        $user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive
        Register-ScheduledTask -TaskName $this.Name -Action $action -Trigger $trigger -Settings $settings -Principal $principal -ErrorAction Stop | Out-Null
    }

    [void] Disable() {
        $t = $this.GetTask()
        if ($null -ne $t) {
            if ($this.IsForeign($t)) {
                $a = [SchedulerTask]::ReadAction($t)
                throw "Tache $($this.Name) : runner enregistre $($a.RunnerPath) (profil $($a.TaskProfile)), attendu $($this.RunnerPath) (profil $($this.ProfileName)). Desinscrire la tache ou changer son nom."
            }
            Disable-ScheduledTask -TaskName $this.Name -ErrorAction Stop | Out-Null
        }
    }

    [void] Remove() {
        if ($null -ne $this.GetTask()) {
            Unregister-ScheduledTask -TaskName $this.Name -Confirm:$false -ErrorAction Stop
        }
    }

    [bool] IsActive() {
        $t = $this.GetTask()
        if ($null -eq $t) { return $false }
        return ([string]$t.State -ne 'Disabled')
    }

    [pscustomobject] GetInfo() {
        $t = $this.GetTask()
        if ($null -eq $t) {
            return [pscustomobject]@{
                TaskName = $this.Name; Exists = $false; Active = $false; State = 'Absent'
                LastRunTime = $null; NextRunTime = $null; LastTaskResult = $null
                RunnerPath = $null; TaskProfile = $null; Foreign = $false
            }
        }
        $i = Get-ScheduledTaskInfo -TaskName $this.Name -ErrorAction SilentlyContinue
        $a = [SchedulerTask]::ReadAction($t)
        return [pscustomobject]@{
            TaskName       = $this.Name
            Exists         = $true
            Active         = ([string]$t.State -ne 'Disabled')
            State          = [string]$t.State
            LastRunTime    = $i.LastRunTime
            NextRunTime    = $i.NextRunTime
            LastTaskResult = $i.LastTaskResult
            RunnerPath     = $a.RunnerPath
            TaskProfile    = $a.TaskProfile
            Foreign        = $this.IsForeign($t)
        }
    }

    # autres taches PSH-Scheduler-* (hors tache courante), classees par rapport a l'installation courante
    static [object[]] ListOthers() {
        $ref = [SchedulerTask]::New()
        $tasks = @(Get-ScheduledTask -TaskName 'PSH-Scheduler-*' -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -ne $global:scheduler_task_name } | Sort-Object TaskName)
        $result = @()
        foreach ($t in $tasks) {
            $a = [SchedulerTask]::ReadAction($t)
            $sameRunner = [SchedulerTask]::SamePath($a.RunnerPath, $ref.RunnerPath)
            $class = 'autre installation'
            if ($sameRunner -and $a.TaskProfile -eq $ref.ProfileName) { $class = 'orpheline' }
            elseif ($sameRunner) { $class = 'autre profil' }
            $result += [pscustomobject]@{
                Name        = $t.TaskName
                Class       = $class
                RunnerPath  = $a.RunnerPath
                TaskProfile = $a.TaskProfile
                Active      = ([string]$t.State -ne 'Disabled')
            }
        }
        return $result
    }
}
