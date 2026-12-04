# Coût par invocation selon la mémoire, à partir de la moyenne des durées facturées.
# coût = prix_requête + durée_facturée (s) x mémoire (Go) x prix_Go-seconde
import csv, sys
PRIX_REQ = 0.0000002        # USD/requête, Lambda x86 eu-west-3, relevé 2026-12-04
PRIX_GBS = 0.0000166667     # USD/Go-s, Lambda x86 eu-west-3, relevé 2026-12-04
INVOC = {'create-order': 50000, 'process-order': 5000}   # mois type (cost-model.csv)
f = sys.argv[1] if len(sys.argv) > 1 else 'data/mesures-fonctions.csv'
acc = {}
for r in csv.DictReader(open(f, encoding='utf-8')):
    k = (r['fonction'], int(r['memoire_mb']))
    s = acc.setdefault(k, [0, 0, 0]); s[0] += float(r['duree_facturee_ms']); s[1] += 1
    s[2] += r['demarrage_a_froid'] == 'oui'
print('| Fonction | Mémoire | Durée facturée moy. | Go-s / invocation | Coût / invocation (USD) | Coût mois type (USD) |')
print('|---|---|---|---|---|---|')
for (fn, mb), (tot, n, froid) in sorted(acc.items()):
    d = tot / n; gbs = d / 1000 * mb / 1024; c = PRIX_REQ + gbs * PRIX_GBS
    print(f'| {fn} | {mb} Mo | {d:.1f} ms | {gbs:.6f} | {c:.10f} | {c*INVOC[fn]:.4f} |')
