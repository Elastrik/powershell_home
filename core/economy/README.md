# 🎒 Core economy - Sac et Bank

Core conomy : sac d'items du profil (stocker, afficher, gérer les items collectés) et comptes Bank (section Bank plus bas).

## Utilisation

```powershell
Bag       # Affiche le contenu du sac
# (alias bd désactivé : commenté dans bag.ps1)

# Ajouter des items (en PowerShell direct)
$item = [Item]::new("Médaille d'or", "Premier prix d'une compétition", "dock", 50, @{})   # (name, description, category, price[, quantity], metadata)
[Bag]::GetInstance().AddItem($item)

# Retirer des items
[Bag]::GetInstance().RemoveItem("Poisson séché", 1)

# Consulter un item
$item = [Bag]::GetInstance().GetItem("Renfort de filet")
$item | Format-List

# Voir la capacité
[Bag]::GetInstance().GetItemCount()   # Total d'items
[Bag]::GetInstance().IsFull()         # true/false selon capacité
```

## Architecture

### Classe Item
Classe générique représentant tout item collectible.

**Propriétés:**
- `name` (string) - Nom de l'item
- `description` (string) - Description courte
- `category` (string) - Catégorie / rayon marchand (dock, bigfish, cargo, shortcut…)
- `price` (int) - Valeur monétaire
- `quantity` (int) - Quantité en stock
- `metadata` (Hashtable) - Données custom (effets d'item)
- `rarity` (int) - Rareté : 0 aucune, 1 peu commun (`Green`), 2 rare (`Blue`), 3 épique (`Magenta`), 4 légendaire (`DarkYellow`) ; couleurs dans `economy_rarity_colors`, champ facultatif `rarity` du catalogue JSON

**Méthodes:**
- `IsAvailable()` - Retourne true si quantity > 0
- `[Item]::RarityColor(level, fallback)` - Couleur d'un niveau, `fallback` pour 0 ou niveau inconnu

### Classe Bag
Gère l'inventaire du joueur (ajout, suppression ; persisté en base SQLite).

**Propriétés:**
- `items` (Item[]) - Liste des items
- `maxCapacity` (int) - Limite de capacité (0 = illimité)
- `stats` (Hashtable) - Statistiques (totalAcquired, lastModified)

**Méthodes:**
- `AddItem(Item)` - Ajoute un item (groupe les doublons) ; écrit directement en base, en transaction
- `RemoveItem(string $name, int $qty)` - Retire des items ; écrit directement en base, en transaction
- `GetItem(string $name)` - Retourne un item par nom
- `ListItems()` - Retourne tous les items
- `GetItemCount()` - Total d'items en inventaire
- `IsFull()` - Vérifie si sac plein
- `Load()` - Recharge le cache depuis les tables `bag_item` / `bag_state`

### Classe EconomyLines
Contenus en lignes `body` de menu (`lines.ps1`) : `Wallet()`, `Bag(bag)`, `Equipment(app)`. Affichage console : `Show-Wallet`, `Show-Bag`, `Show-Equipment -App` ; lignes pour une app : `Get-EconomyWalletLines`, `Get-EconomyBagLines`, `Get-EconomyEquipmentLines -App`.

## Persistance

Base `home/profile/<Profil>/persistent/database/economy.sqlite` :
- `bag_item(item_name PK -> item.name, quantity > 0, acquired_at)`
- `bag_state(id=1, max_capacity, total_acquired, last_modified)`

La définition de l'item (description, prix, catégorie, metadata) vient de la jointure sur `item`.
L'ancien `bag.json` est importé par la migration sailor `004_bag.ps1` vers la base sailor, pas par `core/economy`.

## Intégration avec Merchant

Quand un item est acheté au Merchant:
1. Item retiré du Merchant (quantity--)
2. Item ajouté au Bag (quantity++)
3. Wallet décrémenté (balance -= price)

## Futur

- [ ] Capacité maximale et gestion d'espace
- [ ] Catégories d'items (upgrades, consumables, collectibles)
- [ ] Système de tri/filtrage
- [ ] Équipement actif (différence entre inventaire et équipé)
- [ ] Échange/trade entre joueurs (multiplayer future)

---

**Alias:** `bd` → `Bag` (désactivé, commenté dans bag.ps1)

**Fichiers:**
- `core/economy/bag.ps1` - Implémentation
- `persistent/database/economy.sqlite` (tables `bag_item`, `bag_state`) - État persistant
- `core/economy/economydb.ps1` et `core/economy/migrations/` - Schéma et migrations

---

# 🏦 Bank - Comptes

`bank` : liste des comptes, ouvrir, transférer, journal, renommer, fermer. Le compte `wallet` (défaut) ne se ferme pas ; `Wallet` en est la façade.

```powershell
$b = Get-Bank
$b.Open('epargne', 'Épargne')
$b.Transfer('wallet', 'epargne', 1000, 'virement')   # montants en centimes
Get-EconomyAccount -Key monapp                        # compte lié à la clé, sinon wallet
```

**Unités** : montants en centimes (`$global:economy_minor_units`), quantités d'actifs en 1e-8 (`$global:economy_asset_scale`).

**Échanges** : `RecordTrade(@{ Account; Asset; Side; Quantity; Price; Fee; Cash; CostDelta; Realized; App; Ref; Label })` met à jour solde, position et historique en une transaction.

**Extensions** (enregistrement au chargement, sans accès base) :
- `Register-AccountValuer -Name -Value { param($asset, $quantity) ... }` : valeur en centimes, `$null` si l'actif n'est pas géré.
- `Register-AccountCloseHook -Name -Preview { param($code) } -Execute { param($code) }` : liquidation des positions à la fermeture. La fermeture échoue s'il en reste.
