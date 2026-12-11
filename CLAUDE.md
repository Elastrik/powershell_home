# PWSH

## Stack
- PowerShell 7 uniquement, Windows. SQLite via module PSSQLite. Aucun test automatisé.
- Chemins des rules, skills, agents et knowledge (`core/…`, `app/…`, `home/…`) : relatifs à `PWSH/`.
- Profils : `home/profile/<P>/` ; versionnement : `CLAUDE.md` racine, section Projet.
- Chargement et architecture : `.claude/knowledge/pwsh/boot.md`.

## Commandes (depuis la racine du dépôt)
- Test de chargement (exécute aussi le welcome du profil) :
  `pwsh -NoProfile -Command ". ./PWSH/launcher.ps1 -ProfileName <P>"`
- Check parseur d'un fichier modifié :
  `pwsh -NoProfile -Command "$e=$null; [void][System.Management.Automation.Language.Parser]::ParseFile('<f>',[ref]$null,[ref]$e); $e"` (sortie vide = OK)
  « Type introuvable » (`TypeNotFound`) sur un fichier isolé : classe définie dans un autre fichier, vérifier après chargement du launcher.

## Invariants
- Core ne dépend jamais d'App ; idem `modules/core` ne dépend jamais de `modules/app`.
- Ordre de chargement : variables, functions, alias. `variables.ps1` toujours au pluriel.
- Aucune opération réseau ou lente synchrone au chargement (profil, `core.ps1`, `app.ps1`, `functions.ps1`, `welcome.ps1`). Exception assumée : `RenderMeteo` du welcome.
- Chemins via `Join-Path` + variables globales ; jamais de chemin absolu en dur dans `core/` ou `app/`.
- Ne jamais lire ni modifier `home/profile/*/persistent/` (sqlite, json, logs) sans demande explicite.
- Ne pas redéfinir une fonction ou un alias déjà défini ailleurs (tout est dot-sourcé en global).

## UI
- Interface console : section `## UI` de `.claude/rules/app.md`.
