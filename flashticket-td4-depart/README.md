# flashticket-infra : dépôt de départ du TD4

Fil rouge FlashTicket, jour 4 : optimiser coûts et empreinte, prouver la reprise, appliquer et vérifier les leviers.

## Contenu

| Chemin | Rôle |
|---|---|
| `data/cost-model.csv` | Inventaire des postes de coût du mois type (**sans prix**) pour deux architectures : `flashticket` et `toujours-allumee`. Colonnes à remplir : `prix_unitaire`, `devise`, `source_prix`, `date_releve`. |
| `data/mesures-fonctions.csv` | Durées de create-order et process-order à 128, 256, 512, 1024 et 2048 Mo (100 essais chacune, dont 2 démarrages à froid). **Jeu simulé pour l'exercice** : ne pas l'utiliser pour dimensionner de vraies fonctions. |
| `dr/PLAN.md` | Squelette du plan de reprise |
| `REPORT-j4.md` | Squelette du rapport |
| `scripts/chrono.sh` | Le scribe note les instants du game day (`chronologie.csv`) |
| `scripts/rpo.sh` | Calcule MTTD, RTO et RPO |
| `loadtest/k6-gameday.js` | Charge continue (10 requêtes/s, 30 min) pendant le game day |
| `loadtest/k6-leviers.js` | Partie C : charge de 3 min avec les seuils des SLO du jour 3 (p95 < 500 ms, erreurs < 0,1 %) |
| `scripts/verif-leviers.sh` | Partie C : affiche la configuration appliquée, lance la charge, vérifie la file et `make smoke`, écrit `mesures/verif-<libellé>.txt` |

Le scénario du game day est secret : il est révélé par le formateur au lancement.
Votre dépôt `infra/` du jour 3 (Terraform) et le dépôt `flashticket-gitops` restent la base de travail (branche `solution-j3` en secours).

## Poste de travail
**Poste Windows (WSL2) ou outil manquant** : voir `poste/README.md`. Vérification : `bash poste/check-poste.sh --td 4`.

## Calcul du coût d'une fonction

coût = invocations x prix_requête + invocations x durée_facturée (s) x mémoire (Go) x prix_Go-seconde

Tableur ou script au choix : une ligne par poste, les hypothèses écrites à côté de chaque chiffre.

## Partie C : vérifier un levier appliqué

```bash
export URL=<Function URL de create-order>
scripts/verif-leviers.sh avant            # avant de toucher à Terraform
# ... appliquer les deux leviers (terraform plan, puis apply), committer
scripts/verif-leviers.sh apres-leviers
```

Le script se termine en erreur si un SLO n'est pas tenu. Un levier qui casse un SLO est ajusté ou annulé, et c'est écrit dans `REPORT-j4.md`.
Sous LocalStack, la mémoire ne change pas réellement la durée d'exécution : la vérification prouve que rien n'est cassé, pas la performance du cloud.
