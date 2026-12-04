import csv, sys
f = sys.argv[1] if len(sys.argv) > 1 else 'data/cost-model.csv'
tot = {}
for r in csv.DictReader(open(f, encoding='utf-8')):
    q = float(r['quantite_mois_type'] or 0); p = float(r['prix_unitaire'] or 0)
    c = q * p; tot[r['architecture']] = tot.get(r['architecture'], 0) + c
    print(f"{r['architecture']:17} {r['composant']:24} {r['unite_de_facturation'][:30]:30} {q:>10g} x {p:<12g} = {c:9.2f}")
print()
for a, c in tot.items(): print(f"TOTAL {a:17} {c:9.2f} {r['devise'] or 'USD'}/mois")
