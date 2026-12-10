$global:core_database = Join-Path $global:powershell_core "database"

$global:database_settings     = Join-Path $global:persistent_data 'database/settings.json'
$global:database_menu_dir     = Join-Path $global:persistent_data 'database'
$global:database_menu_preview = 10
$global:database_menu_verbose = $false
# attente maximale sur base verrouillée (CommandTimeout System.Data.SQLite), en secondes
$global:database_query_timeout = 10
if (Test-Path -LiteralPath $global:database_settings -PathType Leaf) {
    try {
        $s = Get-Content $global:database_settings -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable
        if ($s.dir)               { $global:database_menu_dir     = $s.dir }
        if ($s.previewRows)       { $global:database_menu_preview = $s.previewRows }
        if ($null -ne $s.verbose) { $global:database_menu_verbose = [bool]$s.verbose }
        $q = $s.queryTimeout -as [int]
        if ($q -ge 1 -and $q -le 600) { $global:database_query_timeout = $q }
    } catch {}
}

