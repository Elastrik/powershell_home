# marketdata - cours journaliers

Historique de clôtures d'actifs, réutilisable par toute app. Dépend du core `database` seul.
Base : `persistent/database/marketdata.sqlite`. Aucun réseau ni base au chargement.

```powershell
Register-MarketAssets -Source monapp -Path assets.json   # catalogue, sans accès base
Update-MarketData [-Force]      # au plus une mise à jour réussie par jour UTC ; ne lève jamais
Get-MarketStatus                # Status (online/offline/unknown), LastSuccessAt, LastError
Get-MarketAssets                # Symbol, Name, Color
Get-MarketQuote -Symbol BTC     # Day, Close (centimes), Change1d/7d/30d (%)
Get-MarketHistory -Symbol BTC -Days 30
```

Catalogue : `[ { "symbol": "BTC", "name": "Bitcoin", "provider": "binance", "ref": "BTCUSDT", "color": "Yellow" } ]`.

Autre fournisseur : classe dérivée de `MarketProvider` (`GetDailyCloses($ref, $sinceUtcDay)`), puis `Register-MarketProvider -Name <nom> -Type <type>`.
