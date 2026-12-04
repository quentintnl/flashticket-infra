# Plan de reprise après sinistre : FlashTicket

> Ce plan doit pouvoir être exécuté par quelqu'un qui ne l'a pas écrit. Toutes les commandes se lancent depuis `flashticket-td4-depart/`, dans un terminal bash où `source ../flashticket-td2-depart/.env.example` a été fait (LocalStack, région eu-west-3).

## 1. Objectifs
- **RPO : 5 minutes** (perte de données maximale acceptée)
- **RTO : 30 minutes** (durée d'indisponibilité maximale acceptée, de T0 à `make smoke` au vert)

## 2. Composants et protection
| Composant | Donnée critique ? | Protection (sauvegarde, réplication, code) | Fréquence | Où est la copie |
|---|---|---|---|---|
| Table orders | **Oui** : les commandes payées, irremplaçables | Export JSON par scan (`scripts/backup-orders.sh`) ; en complément, sauvegarde native `create-backup` si disponible. Le schéma de la table est dans Terraform. | **Toutes les 2 min** (boucle) + une sauvegarde manuelle juste avant le game day | `backups/orders-<horodatage>.json` et `backups/orders-latest.json` (hors de LocalStack, sur le disque du poste) |
| Table idempotency | Non : clés à durée de vie de 24 h | Schéma dans Terraform. Données sauvegardées avec la même boucle, pour éviter des doublons si un client renvoie sa clé après la reprise. | Toutes les 2 min | `backups/idempotency-*.json` |
| File et DLQ | Non : messages en transit, rejoués par les clients | Code Terraform (module messaging) | À chaque commit | Dépôt Git |
| Fonctions | Non : sans état | Code source + Terraform (module functions) | À chaque commit | Dépôt Git |
| Flux de ventes (Kinesis) | Non : rétention de 24 h, alimenté à nouveau par process-order | Code Terraform | À chaque commit | Dépôt Git |
| VM ticketpdf | Non : sans état, les PDF peuvent être régénérés | Terraform (création) + Ansible (configuration) | À chaque commit | Dépôt Git |

**Pourquoi une sauvegarde toutes les 2 minutes ?** Dans le pire cas, la panne arrive juste avant la sauvegarde suivante : on perd au plus un intervalle complet, plus la durée du scan. Avec 5 minutes, on serait pile à la limite du RPO. Avec 2 minutes, il reste de la marge. Un scan de la table prend quelques secondes au volume du mois type.
**Mesuré le 2026-12-04** : intervalle réel entre deux sauvegardes ≈ 125 s (120 s d'attente + 2 à 4 s de scan) → perte maximale théorique ≈ 2 min 05 s, sous l'objectif de 5 min.
**Restauration répétée le 2026-12-04** : 62 commandes réimportées dans une table de test `orders-repetition` en 7 s (`scripts/restore-orders.sh`), puis la table de test a été supprimée.
**La réplication ne suffit pas** : une suppression ou une corruption est répliquée aussi. Seule une copie datée permet de revenir à l'état d'avant.
**En production réelle**, la solution serait la *Point-in-Time Recovery* (PITR) de DynamoDB : RPO d'environ 5 secondes, restauration à la seconde près. Elle n'est pas disponible dans LocalStack Community.

### Sauvegardes à lancer avant le game day (et pas pendant)
```bash
source ../flashticket-td2-depart/.env.example
# A. Sauvegarde native (peut être refusée sous LocalStack Community : passer alors à B)
aws dynamodb create-backup --table-name orders --backup-name orders-j4 \
  --query BackupDetails.BackupArn --output text
# Résultat le 2026-12-04 : UnknownOperationException, l'opération n'existe pas dans LocalStack Community 3.8
# -> la méthode B (export JSON) est la protection effective ; la méthode A reste la procédure sur un vrai compte AWS.
# B. Export portable, immédiat puis en continu (un terminal dédié, laissé ouvert)
scripts/backup-orders.sh orders
scripts/backup-orders.sh idempotency
BACKUP_EVERY=120 scripts/backup-orders.sh orders          # terminal 1
BACKUP_EVERY=120 scripts/backup-orders.sh idempotency     # terminal 2
ls -l backups/                                            # vérifier que les fichiers arrivent
```

**Équivalent manuel, sans les scripts** (commandes de base, testées le 2026-12-04) :
```bash
# Sauvegarde : tout le contenu de la table en JSON
mkdir -p backups && aws dynamodb scan --table-name orders > backups/orders.json
# Réimport : découper en lots de 25 éléments (limite de batch-write-item), puis écrire chaque lot
mkdir -p backups/lots
python3 -c "import json; it=json.load(open('backups/orders.json'))['Items']; [json.dump({'orders':[{'PutRequest':{'Item':x}} for x in it[i:i+25]]}, open(f'backups/lots/lot-{i//25}.json','w')) for i in range(0,len(it),25)]"
for lot in backups/lots/lot-*.json; do aws dynamodb batch-write-item --request-items file://$lot; done
# Chaque réponse doit contenir "UnprocessedItems": {} ; sinon relancer le lot concerné
aws dynamodb scan --table-name orders --select COUNT     # doit égaler "Count" de backups/orders.json
```

## 3. Procédure de reprise (pas à pas, avec les commandes exactes)
Le scribe lance `scripts/chrono.sh <étape> "<commentaire>"` à chaque étape (fichier `chronologie.csv`).

0. **T0 (annoncé par le formateur)** : `scripts/chrono.sh T0 "<panne annoncée>"`

1. **Détecter.** Signaux à surveiller :
   - k6 (`k6 run -e URL="$URL" loadtest/k6-gameday.js`) : les erreurs HTTP 5xx s'affichent en direct ;
   - la sonde orders-probe (TD3) et son tableau de bord RED dans Grafana : taux d'erreur et SLO de disponibilité ;
   - les journaux de la fonction : `aws logs tail /aws/lambda/create-order --since 5m`.

   Diagnostic : `aws dynamodb describe-table --table-name orders` renvoie `ResourceNotFoundException` → la table a disparu. Pour vérifier le reste : `aws dynamodb list-tables`, `aws sqs list-queues`, `aws lambda list-functions --query 'Functions[].FunctionName'`.

   → `scripts/chrono.sh detection "<signal observé>"`

2. **Décider.** Critère : une ressource qui porte des données critiques (table orders) est absente ou corrompue, **ou** le taux d'erreur dépasse 0,1 % pendant plus de 2 minutes sans cause transitoire identifiée. Le responsable d'incident décide alors de restaurer. On ne cherche pas à « réparer à la main » : on recrée à partir du code et des sauvegardes.

   → `scripts/chrono.sh decision "restauration depuis backups/orders-latest.json"`

3. **Recréer les ressources.** Arrêter d'abord la boucle de sauvegarde (Ctrl-C dans les terminaux 1 et 2) : sinon, elle écrase `orders-latest.json` par une table vide. La table ayant disparu, Terraform détecte l'écart et la recrée à l'identique (clé `orderId`, à la demande) :
   ```bash
   cd ../flashticket-td3-depart/infra/envs/dev
   terraform plan -out=reprise.tfplan      # relire : seule la ou les ressources manquantes sont à créer
   terraform apply reprise.tfplan
   cd -
   aws dynamodb wait table-exists --table-name orders
   ```
   Si la sauvegarde native (A) existe, alternative : `aws dynamodb restore-table-from-backup --target-table-name orders --backup-arn <arn>` (la table ne doit plus exister), puis `terraform plan` pour vérifier qu'il n'y a aucun écart.

   → `scripts/chrono.sh ressources "terraform apply fini"`

4. **Restaurer les données.**
   ```bash
   ls -lt backups/orders-*.json | head -3          # choisir la dernière sauvegarde antérieure à T0
   scripts/restore-orders.sh backups/orders-latest.json orders
   scripts/restore-orders.sh backups/idempotency-latest.json idempotency   # si la table a aussi été supprimée
   ```
   Le script affiche le nombre d'éléments présents. Il doit être égal au nombre de la dernière sauvegarde. Le réimport est idempotent (PutRequest), on peut donc le relancer sans risque.

   → `scripts/chrono.sh donnees "<N> commandes réimportées"`

5. **Vérifier.**
   ```bash
   (cd ../flashticket-td2-depart && SMOKE_DLQ=0 make smoke)   # rapide : API, idempotence
   (cd ../flashticket-td2-depart && make smoke)               # complet, si le temps le permet
   ```
   Tous les tests doivent être `[OK]`. Le taux d'erreur de k6 et celui de la sonde doivent retomber à 0.

   → `scripts/chrono.sh verification "make smoke vert"`

6. **Mesurer et relancer la protection.**
   ```bash
   scripts/rpo.sh                                         # MTTD, RTO, RPO
   BACKUP_EVERY=120 scripts/backup-orders.sh orders       # relancer la sauvegarde continue
   ```

## 4. Rôles
- **Responsable d'incident** : Quentin (pilote, décide de restaurer, annonce la fin)
- **Opérateur** : Quentin (exécute les étapes 1 à 5 de ce plan, annonce chaque étape à voix haute)
- **Scribe** : Quentin (lance `scripts/chrono.sh` à chaque annonce, note les commandes et les imprévus)

> Projet réalisé seul : Quentin tient les trois rôles. Pour limiter l'effet, le scribe lance `scripts/chrono.sh` **avant** de taper la commande de l'étape suivante (l'horodatage reflète la décision, pas la fin de la frappe), et les décisions sont prises en appliquant les critères écrits du §3, pas à l'intuition.

## 5. Critère de fin
La reprise est terminée quand `make smoke` est au vert. L'absence d'erreur ne suffit pas, il faut que le test passe. RTO = vérification − T0 ; RPO = T0 − `createdAt` de la dernière commande restaurée (`scripts/rpo.sh`).
