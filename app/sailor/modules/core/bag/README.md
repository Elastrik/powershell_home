# 🎒 Bag App - Inventaire du Profil

Système de gestion d'inventaire pour le profil PowerShell. Le joueur peut stocker, afficher et gérer les items collectés.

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
- `metadata` (Hashtable) - Données custom (type, rareté, etc)

**Méthodes:**
- `IsAvailable()` - Retourne true si quantity > 0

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

### Classe BagRenderer
Affiche le sac avec un rendu ASCII coloré.

**Méthodes:**
- `RenderHeader()` - Titre et décoration
- `RenderItems(Item[])` - Affiche la liste
- `RenderItem(Item)` - Affiche un item individuel
- `RenderFooter(int, int)` - Stats et capacité

## Persistance

Base `home/profile/<Profil>/persistent/database/sailor.sqlite` :
- `bag_item(item_name PK -> item.name, quantity > 0, acquired_at)`
- `bag_state(id=1, max_capacity, total_acquired, last_modified)`

La définition de l'item (description, prix, catégorie, metadata) vient de la jointure sur `item`.
L'ancien `bag.json` est importé au premier lancement puis renommé `.migrated`.

## Intégration avec Merchant

Quand un item est acheté au Merchant:
1. Item retiré du Merchant (quantity--)
2. Item ajouté au Bag (quantity++)
3. Wallet décrémenté (balance -= price)

**À implémenter:** Commande `merchant Buy-Item <name>` qui fait cette intégration.

## Futur

- [ ] Capacité maximale et gestion d'espace
- [ ] Catégories d'items (upgrades, consumables, collectibles)
- [ ] Système de tri/filtrage
- [ ] Équipement actif (différence entre inventaire et équipé)
- [ ] Échange/trade entre joueurs (multiplayer future)

---

**Alias:** `bd` → `Bag` (désactivé, commenté dans bag.ps1)

**Fichiers:**
- `app/sailor/modules/core/bag/bag.ps1` - Implémentation
- `persistent/database/sailor.sqlite` (tables `bag_item`, `bag_state`) - État persistant
- `app/sailor/modules/core/sailordb/` - Schéma et migrations
