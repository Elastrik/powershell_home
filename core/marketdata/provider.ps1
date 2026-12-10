# Fournisseur de cours : classe de base
class MarketProvider {
    # Clotures terminees depuis $sinceUtcDay : objets { Day = 'yyyy-MM-dd'; Close = [long] centimes }
    [object[]] GetDailyCloses([string]$ref, [datetime]$sinceUtcDay) {
        throw "GetDailyCloses non implementee"
    }
}
