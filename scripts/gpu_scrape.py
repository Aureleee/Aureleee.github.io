"""Relevé quotidien des prix RTX 5070 / 5070 Ti / 5080 (Nvidia only).

Sources :
  - LDLC : pages catégorie, plus bas prix affiché
  - LaBonneConfig : offres par marchand (Amazon, Fnac, Cdiscount, Materiel.net, Alternate...)
  - racingtech.fr : cote occasion Leboncoin (médiane 30 j)

Ajoute un point par source et par jour dans gpu/data.json, sans toucher à l'historique.
Usage : python scripts/gpu_scrape.py [chemin/data.json]
"""
import json, re, sys, html, datetime, urllib.request

UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131 Safari/537.36"

MODELS = {
    "5070":    {"ldlc": "126521", "lbc": "rtx-5070",    "rt": "RTX 5070"},
    "5070ti":  {"ldlc": "126567", "lbc": "rtx-5070-ti", "rt": "RTX 5070 Ti"},
    "5080":    {"ldlc": "126519", "lbc": "rtx-5080",    "rt": "RTX 5080"},
}

# Logo LaBonneConfig -> clé de série
MERCHANTS = {
    "amazon": "amazon", "fnac": "fnac", "cdiscount": "cdiscount", "materiel.net": "materiel",
    "alternate": "alternate", "grosbill": "grosbill", "joybuy": "joybuy", "pc componentes": "pccomponentes",
    "pixmania": "pixmania", "cybertek": "cybertek", "topachat": "topachat", "rue du commerce": "rdc",
}


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Language": "fr-FR,fr;q=0.9"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8", "replace")


def eur(s):
    s = html.unescape(s).replace("\xa0", "").replace(" ", "").replace(" ", "")
    m = re.search(r"(\d+)(?:[€,.](\d{2}))?", s)
    return float(f"{m.group(1)}.{m.group(2) or '00'}") if m else None


def ldlc(code):
    h = get(f"https://www.ldlc.com/informatique/pieces-informatique/carte-graphique-interne/c4684/+fv121-{code}.html")
    # La liste principale charge ses prix en JS ; le bloc « Meilleures ventes » les a en dur.
    seen = {}
    for m in re.finditer(r'<div class="txt"><span>(.*?)</span><div class="price">(.*?)</div>', h, re.S):
        name = html.unescape(m.group(1)).strip()
        p = eur(re.sub(r"<[^>]+>", ",", m.group(2)).replace("€", ""))
        if p and name not in seen:
            seen[name] = {"site": "LDLC", "model": name, "price": p}
    return list(seen.values())


def labonneconfig(slug):
    h = get(f"https://labonneconfig.fr/cartes-graphiques/{slug}")
    items = []
    for card in re.split(r'<a class="card pcard"', h)[1:]:
        brand = re.search(r'pcard-brand">(.*?)<', card)
        name = re.search(r'pcard-name">(.*?)<', card)
        price = re.search(r'<span class="price">(.*?)</span>', card)
        shop = re.search(r'pcard-mlogo"[^>]*alt="([^"]+)"', card)
        if not (name and price and shop):
            continue
        p = eur(price.group(1))
        ship = re.search(r'ship-l">\+ ([\d ,]+) €', card)
        if p:
            items.append({
                "site": html.unescape(shop.group(1)).strip(),
                "model": f"{brand.group(1).strip() + ' ' if brand else ''}{html.unescape(name.group(1)).strip()}",
                "price": p,
                "ship": eur(ship.group(1) + "€") if ship else 0.0,
            })
    return items


def racingtech():
    h = get("https://www.racingtech.fr/fr/gpu")
    out = {}
    for m in re.finditer(r'aria-label="(RTX 50\d0(?: Ti)?), Cote occasion ([\d \xa0 ]+?)[\xa0 ]*€', h):
        out[m.group(1)] = eur(m.group(2) + "€")
    return out


def add(series, key, day, value):
    if value is None:
        return
    pts = series.setdefault(key, [])
    pts[:] = [p for p in pts if p[0] != day]
    pts.append([day, round(value, 2)])
    pts.sort(key=lambda p: p[0])


def main(path):
    data = json.load(open(path, encoding="utf-8"))
    day = datetime.date.today().isoformat()
    try:
        used = racingtech()
    except Exception as e:
        print("racingtech KO", e); used = {}

    for key, src in MODELS.items():
        m = data["models"][key]
        s = m["series"]
        offers = []
        try:
            offers += ldlc(src["ldlc"])
        except Exception as e:
            print(key, "LDLC KO", e)
        try:
            offers += labonneconfig(src["lbc"])
        except Exception as e:
            print(key, "LaBonneConfig KO", e)
        if not offers:
            continue
        # plus bas par site
        best = {}
        for o in offers:
            k = o["site"]
            if k not in best or o["price"] < best[k]["price"]:
                best[k] = o
        for site, o in best.items():
            if site == "LDLC":
                add(s, "ldlc", day, o["price"])
            elif site.lower() == "amazon":
                add(s, "amazon", day, o["price"])
        add(s, "best_new_fr", day, min(o["price"] for o in offers))
        add(s, "used_lbc", day, used.get(src["rt"]))
        m["offers"] = sorted(best.values(), key=lambda o: o["price"])
        m["offers_date"] = day
        print(key, {k: v["price"] for k, v in best.items()})

    data["updated"] = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%MZ")
    json.dump(data, open(path, "w", encoding="utf-8"), ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "gpu/data.json")
