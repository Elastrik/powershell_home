$global:core_menu = Join-Path $global:powershell_core "menu"
# mode des menus sans "mode" dans leur JSON : "text" (saisie) ou "select" (flèches)
$global:menu_mode = "text"
# menu principal

$global:main_menu = Join-path $global:profile_path "config\main.menu.json"
