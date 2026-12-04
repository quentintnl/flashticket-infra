# Partie C : coût des postes touchés par les leviers, configuration réellement déployée avant / après.
# Go-s par invocation : moyennes de data/mesures-fonctions.csv (scripts/cout-memoire.py).
REQ, GBS = 0.0000002, 0.0000166667          # Lambda x86 eu-west-3, relevé 2026-12-04
ING, STO = 0.5985, 0.0315                   # CloudWatch Logs eu-west-3 (Price List API 2026-11-25)
inv = {'create-order': 50000, 'process-order': 5000}
gbs = {('create-order', 128): 0.063506, ('create-order', 512): 0.052415,
       ('process-order', 128): 0.142334, ('process-order', 512): 0.108445}
print(f"{'poste':40} {'avant':>10} {'après':>10}")
tot = [0, 0]
for fn in inv:
    a = inv[fn] * (REQ + gbs[(fn, 128)] * GBS); b = inv[fn] * (REQ + gbs[(fn, 512)] * GBS)
    print(f"{fn + ' (128 -> 512 Mo)':40} {a:10.4f} {b:10.4f}"); tot[0] += a; tot[1] += b
a, b = 60 * STO, 5 * 7 / 30 * STO
print(f"{'journaux stockés (illimitée 12 mois -> 7 j)':40} {a:10.4f} {b:10.4f}   (60 -> 1,17 Go-mois)"); tot[0] += a; tot[1] += b
print(f"{'journaux ingérés (inchangé)':40} {5*ING:10.4f} {5*ING:10.4f}"); tot[0] += 5*ING; tot[1] += 5*ING
print(f"{'TOTAL postes touchés (USD/mois)':40} {tot[0]:10.4f} {tot[1]:10.4f}   gain {tot[0]-tot[1]:.4f} ({(tot[0]-tot[1])/tot[0]*100:.0f} %)")
