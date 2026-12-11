$global:dunge_path             = Join-Path $global:powershell_app "dunge"
$global:dunge_modules          = Join-Path $global:dunge_path "modules"
$global:dunge_seed_path        = Join-Path $global:dunge_path "seed"
$global:dunge_monsters_catalog = Join-Path $global:dunge_seed_path "monsters.json"
$global:dunge_items_catalog    = Join-Path $global:dunge_seed_path "items.json"
$global:dunge_events_catalog   = Join-Path $global:dunge_seed_path "events.json"
$global:dunge_classes_catalog  = Join-Path $global:dunge_seed_path "classes.json"
$global:dunge_meta_catalog     =Join-Path $global:dunge_seed_path "meta.json"
$global:dunge_migrations_path  = Join-Path $global:dunge_modules "core/dungedb/migrations"
$global:dunge_db_path          = Join-Path $global:persistent_data "database/dunge.sqlite"

# defauts des reglages (surcharges par la table setting)
$global:dunge_default_start_dir       = $HOME
$global:dunge_default_floors_target   = 20       # N etages a franchir
$global:dunge_default_page_size       = 10       # monstres par page d'etage
$global:dunge_default_show_hidden     = 'false'  # fichiers/dossiers caches ou systeme
$global:dunge_default_merchant_chance = 0.15
$global:dunge_default_event_chance    = 0.20
$global:dunge_default_combat_engine   = 'turn'
$global:dunge_default_victory_reward  = 500
$global:dunge_default_player_base     = '{"hp":50,"atk":5,"def":2,"crit":5,"dodge":5,"spd":10}'
$global:dunge_default_seed            = ''       # vide = aleatoire

# moteurs de combat : cle -> classe derivee de CombatEngine
$global:dunge_combat_engines = @{ turn = 'TurnCombatEngine' }

# equilibrage (surchargeable par la table setting, meme nom sans le prefixe dunge_)
$global:dunge_flee_base       = 0.5
$global:dunge_flee_per_spd    = 0.03
$global:dunge_flee_min        = 0.1
$global:dunge_flee_max        = 0.9
$global:dunge_defend_mult     = 0.5
$global:dunge_crit_mult       = 1.5
$global:dunge_damage_spread   = 0.1
$global:dunge_door_count_cap  = 500      # entrees comptees au maximum pour un gardien
$global:dunge_shop_min        = 4
$global:dunge_shop_max        = 6
$global:dunge_shop_always     = 'potion'
$global:dunge_log_lines       = 5        # lignes de journal affichees en combat
$global:dunge_log_keep_runs   = 10       # runs dont le journal survit a la purge

# touches des portes (M est reservee au marchand)
$global:dunge_page_keys = 'ABCDEFGHIJKLNOPQRSTUVWXYZ'

# instances
$global:dunge_db      = $null
$global:dunge_catalog = $null
$global:dunge_run     = $null
