# REPORT-j4

## 1. Coûts : avant / après estimé (partie A, mois type)
Date de relevé des prix : 2026-12-04, région AWS eu-west-3 (Europe Paris), prix à la demande en USD hors taxes, offres gratuites ignorées.
Sources : pages de tarifs AWS (captures de Lambda, SQS, DynamoDB, Kinesis, ELB) et Price List API publique d'AWS pour CloudWatch Logs, EC2, RDS et le transfert sortant. Chaque prix, son URL et sa date sont dans [`data/cost-model.csv`](data/cost-model.csv). Correction : le prix t4g.medium d'abord relevé (0,0336 USD/h) était celui de US East, affiché par défaut sur la page EC2. Le prix de Paris est 0,0376 USD/h.

**Scénario de charge (mois type)** : 1 événement par mois, 10 min de pic à 5 000 commandes/min, soit 50 000 commandes ; trafic quasi nul le reste du temps.

| Architecture | Coût mensuel | Par commande |
|---|---|---|
| Toujours allumée (3 serveurs + base relationnelle répliquée dimensionnés pour le pic, 24 h/24) | **995,79 USD** | 0,0199 USD |
| FlashTicket (serverless + ticketpdf), avant leviers | **93,61 USD** (−91 %) | 0,0019 USD |
| FlashTicket après 3 leviers | **40,97 USD** (−56 % de plus, −96 % au total) | 0,0008 USD |

L'architecture toujours allumée paie 720 h de capacité de pic pour 10 minutes d'utilisation réelle : 94 % de sa facture vient des serveurs (370,87 USD) et de la base (561,60 USD). Chez FlashTicket, il ne reste que trois postes allumés en permanence : le flux Kinesis et les deux VM, qui pèsent 95 % de la facture. Les leviers visent donc ces postes.

Détail FlashTicket, poste par poste (`python3 scripts/cout.py data/cost-model.csv` puis `data/cost-model-leviers.csv`) :

| Poste | Avant (USD/mois) | Après (USD/mois) | Levier | Hypothèse |
|---|---|---|---|---|
| Flux de ventes : heures de flux | 34,56 | 1,15 | **Échelle à zéro** : flux créé pour l'événement seulement | 720 h → 24 h (jour de l'événement) ; 0,048 USD/h (mode à la demande) |
| Environnement de dev (t4g.medium) | 27,07 | 8,27 | **Planification** : allumé aux heures ouvrées | 720 h → 22 j × 10 h = 220 h ; 0,0376 USD/h |
| Journaux stockés | 0,47 | 0,04 | **Rétention** 90 j → 7 j | 5 Go/mois × 7/30 = 1,17 Go-mois ; 0,0315 USD/Go-mois |
| ticketpdf (t4g.medium) | 27,07 | 27,07 | – (spot écarté : voir arbitrages) | 720 h ; 0,0376 USD/h |
| Journaux ingérés | 2,99 | 2,99 | – | 5 Go × 0,5985 USD/Go |
| Sortie réseau | 0,90 | 0,90 | – | 10 Go × 0,09 USD/Go (100 Go gratuits ignorés) |
| Stockage tables DynamoDB | 0,30 | 0,30 | – | 1 Go-mois × 0,29715 |
| Écritures + lectures DynamoDB | 0,12 | 0,12 | – | 150 000 WRU + 50 000 RRU, à la demande |
| File SQS | 0,06 | 0,06 | – | 0,15 M de requêtes × 0,40 USD |
| Fonctions (requêtes + Go-s, 512 Mo) | 0,06 | 0,06 | Right-sizing : 512 Mo confirmé optimal (ci-dessous) | 3 163 Go-s × 0,0000166667 + 55 000 requêtes |
| Kinesis : données ingérées | 0,005 | 0,005 | – | 50 000 événements × 1 Ko |
| **Total** | **93,61** | **40,97** | **−52,64 USD/mois (−56 %)** | |

![Coût du mois type, avant leviers](captures/partie-a/cout-avant.svg)

![Coût du mois type, après leviers](captures/partie-a/cout-apres-leviers.svg)


### Mémoire des fonctions : coût par invocation à chaque taille
Formule : coût = prix_requête + durée_facturée (s) x mémoire (Go) x prix_Go-seconde, avec 0,20 USD/million de requêtes et 0,0000166667 USD/Go-s (Lambda x86, eu-west-3, relevé 2026-12-04). Durée = moyenne des 100 durées facturées de `data/mesures-fonctions.csv` (2 démarrages à froid inclus). Calcul : `python3 scripts/cout-memoire.py`.

| Fonction | Mémoire | Durée facturée moy. | Go-s / invocation | Coût / invocation (USD) | Coût mois type (USD) |
|---|---|---|---|---|---|
| create-order | 128 Mo | 508.1 ms | 0.063506 | 0.0000012584 | 0.0629 |
| create-order | 256 Mo | 257.8 ms | 0.064437 | 0.0000012740 | 0.0637 |
| create-order | **512 Mo** | **104.8 ms** | **0.052415** | **0.0000010736** | **0.0537** |
| create-order | 1024 Mo | 90.0 ms | 0.090000 | 0.0000017000 | 0.0850 |
| create-order | 2048 Mo | 82.3 ms | 0.164520 | 0.0000029420 | 0.1471 |
| process-order | 128 Mo | 1138.7 ms | 0.142334 | 0.0000025722 | 0.0129 |
| process-order | 256 Mo | 569.4 ms | 0.142360 | 0.0000025727 | 0.0129 |
| process-order | **512 Mo** | **216.9 ms** | **0.108445** | **0.0000020074** | **0.0100** |
| process-order | 1024 Mo | 175.9 ms | 0.175890 | 0.0000031315 | 0.0157 |
| process-order | 2048 Mo | 165.2 ms | 0.330400 | 0.0000057067 | 0.0285 |

Conclusion : 512 Mo est à la fois le moins cher et, parmi les tailles économiques, le plus rapide (la durée est divisée par ~5 entre 128 et 512 Mo, donc le coût baisse alors que la mémoire augmente). Au-delà de 512 Mo, la durée ne baisse presque plus et le coût double à chaque palier. Le right-sizing confirme la valeur de départ supposée par le CSV (512 Mo) : pas de gain estimé sur ce levier. En partie C, on découvre que le déployé était en fait à 128 Mo (voir section 5). Le coût des fonctions (~0,06 USD/mois) est négligeable devant les postes allumés en permanence (flux, VM).

![Durée facturée moyenne et Go-s par invocation, par taille de mémoire](captures/partie-a/memoire-fonctions.png)

![Coût par invocation selon la mémoire](captures/partie-a/cout-memoire.svg)

## 2. Empreinte carbone (SCI par commande)
SCI = ((E × I) + M) / R, avec **R = une commande traitée** (50 000 par mois type). Calcul : `python3 scripts/sci.py`.

**I, l'intensité carbone : 58,9 gCO₂e/kWh.** France, moyenne des 96 mesures quart-horaires de RTE éCO2mix (jeu de données « eco2mix-national-tr », champ `taux_co2`, odre.opendatasoft.com), du **2026-12-03 15:15 au 2026-12-04 15:00 UTC** (min 54, max 65). Région eu-west-3 = Paris, d'où le réseau français. Limite : `taux_co2` ne compte que les émissions directes de la production, pas le cycle de vie. Une valeur en analyse de cycle de vie (Electricity Maps, par exemple) serait plus élevée.

![Intensité carbone RTE éCO2mix](captures/partie-a/intensite-carbone-rte.svg)

**E, l'énergie** (méthode Cloud Carbon Footprint, CCF) : E = Σ (vCPU × W par vCPU + Go × 0,392 W/Go) × heures × PUE 1,135. W par vCPU = 0,74 + u × (3,5 − 0,74), en moyenne AWS selon CCF, avec u le taux d'utilisation CPU. Hypothèses : u = 10 % pour les machines allumées en permanence (inactives hors des 10 min de pic), u = 50 % pour Lambda (facturée seulement quand elle travaille). Lambda : 3 163 Go-s convertis à raison d'un vCPU par 1 769 Mo alloués, soit 0,51 vCPU-h.

**M, les émissions incorporées** : 1 000 kgCO₂e par serveur (valeur de base de CCF), 48 vCPU par hôte, amortis sur 4 ans, soit **0,595 gCO₂e par vCPU-heure** réservée.

**Non comptés** : les services gérés (DynamoDB, SQS, Kinesis, répartiteur, stockage), faute de coefficient publié par service, et le réseau. Ils sont faibles à ce volume, mais le SCI calculé est donc une borne basse.

| Architecture | E (kWh/mois) | E × I (kgCO₂e) | M (kgCO₂e) | **SCI (gCO₂e/commande)** |
|---|---|---|---|---|
| Toujours allumée | 37,49 | 2,21 | 9,42 | **0,233** |
| FlashTicket | 5,89 | 0,35 | 1,71 | **0,041** (−82 %) |
| FlashTicket + leviers (dev en heures ouvrées) | 3,84 | 0,23 | 1,12 | **0,027** (−88 %) |

![SCI par commande](captures/partie-a/sci.svg)

Lecture : en France, l'électricité est très peu carbonée. **Les émissions incorporées (M) pèsent 4 à 5 fois plus que l'énergie.** Le levier carbone qui compte est donc de réserver moins de matériel (moins de vCPU-heures), pas d'en consommer moins quand il tourne. C'est exactement ce que font l'échelle à zéro et la planification du dev. Les fonctions serverless ne comptent presque plus : ce sont les deux VM allumées en permanence qui portent l'empreinte restante.

## 3. Game day

### 3.1 Préparation (avant T0)
Plan de reprise : [`dr/PLAN.md`](dr/PLAN.md). Objectifs : **RPO 5 min, RTO 30 min**, critère de fin : `make smoke` au vert.

**Choix de la sauvegarde de `orders`.**
| Méthode | Résultat le 2026-12-04 | Décision |
|---|---|---|
| A. Sauvegarde native `aws dynamodb create-backup` | `UnknownOperationException` : non disponible dans LocalStack Community 3.8 | Gardée dans le plan pour un vrai compte AWS (avec PITR, RPO ≈ 5 s) |
| B. Export portable : `scan` → JSON horodaté (`scripts/backup-orders.sh`), réimport par lots de 25 (`scripts/restore-orders.sh`) | Fonctionne : 62 commandes exportées, réimport testé en 7 s | **Protection retenue** |

**Fréquence : une sauvegarde toutes les 120 s** (`BACKUP_EVERY=120`), alors que le RPO autorise 5 min. Dans le pire cas, la panne survient juste avant la sauvegarde suivante : on perd un intervalle complet plus la durée du scan. Intervalle mesuré : ≈ 125 s, donc une perte maximale théorique de ≈ 2 min 05 s, avec une marge de près de 3 min sur l'objectif. Les tables `orders` et `idempotency` sont toutes les deux sauvegardées. Restaurer `idempotency` évite de créer un doublon si un client renvoie une clé déjà traitée après la reprise.

**Réplication ≠ sauvegarde** : une suppression de table se réplique. Seule une copie datée, stockée hors de LocalStack (`backups/`, sur le disque du poste), permet de revenir en arrière.

**Rôles** : projet réalisé seul, donc Quentin est responsable d'incident, opérateur et scribe (voir `dr/PLAN.md` §4). Conséquence : pas de contrôle croisé pendant la reprise. Le plan écrit pas à pas sert de garde-fou, et le temps passé à noter la chronologie est compté dans le RTO.

**Preuves.**

État initial : l'environnement est recréé par `terraform apply` (38 ressources) et `make smoke` est au vert.
![make smoke au vert avant le game day](captures/partie-b/01-smoke-initial.svg)

Méthode A refusée par LocalStack Community :
![create-backup : UnknownOperationException](captures/partie-b/02-create-backup-natif.svg)

Méthode B : export des deux tables avant T0 (62 commandes). Les heures de `ls` sont en heure locale (UTC+1), celles du script en UTC.
![Export JSON des tables orders et idempotency](captures/partie-b/03-export-json.svg)

Sauvegarde continue : trois exports à 13:47:51, 13:49:56 et 13:52:00 UTC, soit un intervalle d'environ 125 s :
![Boucle de sauvegarde toutes les 120 s](captures/partie-b/04-boucle-sauvegarde.svg)

Répétition de la restauration dans une table de test (62/62 éléments en 7 s, table de test supprimée ensuite) :
![Réimport de la sauvegarde dans orders-repetition](captures/partie-b/05-repetition-restauration.svg)

**Étape 2 : commandes de la slide, exécutées telles quelles avant le game day.** Ces commandes sont la procédure de secours si les scripts ne sont pas disponibles (voir `dr/PLAN.md`, « Équivalent manuel »).

Sauvegarde `aws dynamodb scan --table-name orders > backups/orders.json` : 62 commandes, la plus récente créée à 13:47:25 UTC. Si la panne survenait sans nouvelle sauvegarde, c'est le point jusqu'auquel on pourrait revenir.
![scan de orders vers backups/orders.json](captures/partie-b/06-scan-orders-json.svg)

Réimport par lots de 25 avec `batch-write-item --request-items file://lot.json`, répété sur une table de test : 3 lots, `UnprocessedItems` vide pour chacun, 62/62 éléments.
![Réimport manuel par lots de 25](captures/partie-b/07-reimport-lots-25.svg)

### 3.2 Déroulé du game day
Chronologie (voir chronologie.csv) : T0, détection, décision, ressources, données, vérification.
| Mesure | Objectif | Mesuré |
|---|---|---|
| MTTD | | |
| RTO | 30 min | |
| RPO | 5 min | |

Trois améliorations :
1.
2.
3.

## 4. Leviers appliqués (partie C)
Deux leviers chiffrés en partie A, écrits dans Terraform (`flashticket-td3-depart/infra`), relus avec `terraform plan`, appliqués puis commités.

| Levier | Ressource Terraform | Avant | Après | Commit |
|---|---|---|---|---|
| 1. Right-sizing de la mémoire des fonctions | `aws_lambda_function.create_order` et `.process_order` : `memory_size = var.memory_size` (défaut 512) | 128 Mo (valeur par défaut, non fixée dans le code) | 512 Mo | `712a89b` |
| 2. Rétention des journaux | `aws_cloudwatch_log_group.create_order` et `.process_order` : `retention_in_days = var.log_retention_days` (défaut 7) | illimitée (groupes créés implicitement par Lambda) | 7 jours | `712a89b` |

Points techniques :
- Les deux groupes de journaux existaient déjà, créés automatiquement par Lambda à la première invocation. Ils ont été repris dans l'état Terraform par `terraform import module.functions.aws_cloudwatch_log_group.<nom> /aws/lambda/<fonction>`. Dans un environnement neuf, le `depends_on` ajouté aux fonctions garantit que Terraform crée le groupe (avec sa rétention) **avant** la fonction, ce qui évite le conflit.
- L'endpoint `logs` a été ajouté au provider LocalStack (`providers.tf`).
- Le plan relu ne contient que **4 modifications sur place, 0 création, 0 destruction** : aucun risque de perte de données.

Les leviers dans le code :
![Diff Terraform des deux leviers](captures/partie-c/01-diff-leviers.svg)

`terraform plan -out=leviers.tfplan`, relu avant l'apply :
![terraform plan : 4 to change](captures/partie-c/02-terraform-plan.svg)

`terraform apply leviers.tfplan` :
![terraform apply : 0 added, 4 changed, 0 destroyed](captures/partie-c/03-terraform-apply.svg)

### Vérification (`scripts/verif-leviers.sh`)
Fichiers bruts : [`mesures/verif-avant.txt`](mesures/verif-avant.txt) et [`mesures/verif-apres-leviers.txt`](mesures/verif-apres-leviers.txt). Les captures ci-dessous en sont le résumé (`scripts/resume-verif.sh` retire les centaines de lignes d'avertissement k6, une par requête en échec).

| SLO (jour 3) | Avant leviers (128 Mo, rétention illimitée) | Après leviers (512 Mo, 7 jours) |
|---|---|---|
| Latence : p95 < 500 ms | ❌ p95 = 59,99 s (161 requêtes en délai dépassé à 60 s ; médiane 55 ms) | ✅ p95 = 113 ms (médiane 42 ms) |
| Disponibilité : erreurs < 0,1 % | ❌ 15,37 % (161 / 1 047) | ✅ 0,00 % (0 / 1 801) |
| Fraîcheur : file vidée en moins de 60 s | ❌ 545 messages restants | ❌ 797 messages restants |
| `make smoke` | ❌ idempotence KO (API et DLQ OK) | ❌ idempotence KO pendant la vérification (API et DLQ OK) ; ✅ **tout vert** une fois la file vidée |

![verif-leviers.sh avant](captures/partie-c/04-verif-avant.svg)

![verif-leviers.sh apres-leviers](captures/partie-c/05-verif-apres-leviers.svg)

**Analyse : les leviers ne cassent aucun SLO.** L'unique SLO non tenu après les leviers, la fraîcheur, était déjà en échec avant.
- **Fraîcheur.** `process-order` traite un lot de 10 messages en ≈ 2,2 s sous LocalStack, avec une seule instance consommatrice : environ 4,5 messages/s traités pour 10/s envoyés par k6. La file grossit donc pendant les 3 min 30 de charge, quelle que soit la mémoire. Le README du kit le rappelle : sous LocalStack, la mémoire ne change pas la durée d'exécution. Il y a d'ailleurs plus de messages en retard après (797) qu'avant (545) parce que **davantage de commandes ont été acceptées** (1 801 au lieu de 886 réussies), pas parce que le traitement est plus lent.
- **`make smoke`.** Le test d'idempotence attend au plus 35 s que sa commande soit écrite. Il passe derrière les ~800 messages en retard et échoue par délai, pas par doublon. Preuve : relancé une fois la file vidée, avec la même configuration (512 Mo, 7 jours), `make smoke` est entièrement vert.
- **Latence et disponibilité.** Le passage de 15 % d'erreurs à 0 % n'est **pas** imputable au levier mémoire, pour la même raison (LocalStack). La mesure « avant » a subi des démarrages à froid simultanés de `create-order` (délai de 60 s dépassé), le cas décrit dans `loadtest/k6-leviers.js`. On retient seulement que les leviers ne dégradent rien. Sur un vrai compte AWS, 512 Mo réduirait aussi la durée d'exécution (÷ 5 d'après `mesures-fonctions.csv`), donc la latence.

![make smoke vert après leviers, file vidée](captures/partie-c/06-smoke-file-vide.svg)

**Levier ajusté ou annulé, et pourquoi : aucun.** Aucun des deux leviers ne fait passer un SLO de vert à rouge. Ils sont conservés. Le défaut de fraîcheur est préexistant et indépendant des leviers. Il se corrige ailleurs : concurrence de l'event source mapping (`scaling_config { maximum_concurrency }`), taille de lot, ou exécution sur un vrai AWS où plusieurs instances de `process-order` consomment en parallèle. C'est noté comme suite à donner, hors du périmètre « réduire les coûts ».

## 5. Coûts : avant / après recalculé (configuration appliquée)
Prix : Lambda 0,20 USD/million de requêtes et 0,0000166667 USD/Go-s ; CloudWatch Logs 0,5985 USD/Go ingéré et 0,0315 USD/Go-mois stocké (eu-west-3, relevés le 2026-12-04, Price List API AWS pour CloudWatch). Mois type : 50 000 invocations de `create-order`, 5 000 de `process-order`, 5 Go de journaux ingérés par mois. Calcul : `python3 scripts/cout-applique.py`.

| Poste | Avant (déployé) | Après (appliqué) | Estimation partie A | Écart expliqué |
|---|---|---|---|---|
| `create-order` (requêtes + Go-s) | 0,0629 USD (128 Mo, 3 175 Go-s) | 0,0537 USD (512 Mo, 2 621 Go-s) | gain 0 : 512 Mo supposés déjà en place | La partie A partait de « 512 Mo de départ » (hypothèse du CSV). En réalité, Terraform ne fixait pas `memory_size`, donc la fonction tournait à 128 Mo. Le levier rapporte −15 % sur ce poste au lieu de 0. |
| `process-order` (requêtes + Go-s) | 0,0129 USD (128 Mo, 712 Go-s) | 0,0100 USD (512 Mo, 542 Go-s) | gain 0 | Même cause : −22 % au lieu de 0. |
| Journaux stockés | 1,89 USD (rétention illimitée : 60 Go-mois au bout de 12 mois, et le chiffre continue de croître) | 0,037 USD (7 jours : 5 × 7/30 = 1,17 Go-mois) | 0,47 → 0,037 USD (90 j → 7 j) | La partie A supposait une rétention de 90 jours (15 Go-mois). La configuration réelle n'avait aucune rétention : le stock grossit de 5 Go chaque mois, sans limite. Le gain réel est 4 fois plus grand au bout d'un an, et il augmente encore ensuite. |
| Journaux ingérés | 2,99 USD | 2,99 USD | 2,99 USD | Inchangé : réduire la rétention ne réduit pas le volume écrit. Le levier suivant serait le niveau de journalisation (moins de logs « info »). |
| **Total des postes touchés** | **4,96 USD/mois** | **3,09 USD/mois** | gain estimé ≈ 0,44 USD/mois | **Gain réel 1,87 USD/mois (−38 %)**, soit 4 fois l'estimation, car la configuration réelle était moins bonne que les hypothèses de la partie A. |

![Coût recalculé sur la configuration appliquée](captures/partie-c/07-cout-applique.svg)

Leçon : l'estimation de la partie A reposait sur les hypothèses du fichier fourni (512 Mo, 90 jours), pas sur ce qui était réellement déployé. Lire la configuration réelle (`verif-leviers.sh`, section 1) a fait apparaître deux écarts, tous les deux favorables. En valeur absolue, ces gains restent faibles devant les postes allumés en permanence (flux Kinesis 34,56 USD/mois, VM ticketpdf et VM de dev 27,07 USD/mois chacune). Les leviers suivants à appliquer sont l'échelle à zéro du flux et la planification du dev.

## 6. Arbitrages
**1. Mémoire : 512 Mo plutôt que 128 Mo, alors que « plus de mémoire » semble coûter plus.** Lambda facture en Go-s, c'est-à-dire mémoire × durée. Entre 128 et 512 Mo, la durée facturée est divisée par 5 (508 → 105 ms pour `create-order`), et le coût par invocation baisse de 15 à 22 %. Au-delà de 512 Mo, la durée ne baisse presque plus et le coût double à chaque palier. 512 Mo est donc l'optimum coût **et** latence. Limite : sous LocalStack, ce gain de durée n'est pas observable, il repose sur `mesures-fonctions.csv` (jeu simulé). À revérifier sur un vrai compte avant production.

**2. Rétention des journaux : 7 jours plutôt que 30 ou 90.** Pour : l'incident type se diagnostique en minutes (MTTD et RTO du game day), et 7 jours couvrent un week-end plus le temps d'analyse post-mortem. Contre : impossible de remonter au-delà d'une semaine (litige client tardif, enquête de sécurité). Compensation : la donnée de preuve d'une commande n'est pas dans les journaux mais dans la table `orders`, sauvegardée (partie B). Si un besoin d'audit apparaît, il vaut mieux exporter les journaux vers S3 avec une classe d’archivage (Glacier), facturée bien moins cher au Go-mois que d'allonger la rétention dans CloudWatch.

**3. TTL sur `orders` : refusé.** Le slide le propose comme levier, mais un TTL efface des commandes payées. Le gain (1 Go-mois, soit 0,30 USD/mois) est sans commune mesure avec le risque : obligations comptables (conservation des pièces sur 10 ans), litiges, remboursements, et un RPO qui deviendrait « tout » pour les commandes expirées. Le TTL reste en place uniquement sur `idempotency`, dont les clés n'ont pas de valeur après 24 h.

**4. Aucun levier annulé malgré un `verif-leviers.sh` en échec.** La règle « un levier qui casse un SLO est annulé » s'applique à un SLO qui passe du vert au rouge à cause du levier. Ici, la fraîcheur était déjà rouge avant, avec la même cause (débit de `process-order` sous LocalStack). Les autres SLO sont verts après, et `make smoke` est vert une fois la file vidée. Annuler les leviers n'aurait rien réparé et aurait remis 1,87 USD/mois de dépense. Le défaut de fraîcheur est tracé comme suite à donner (concurrence du consommateur SQS).

**5. Spot pour ticketpdf : écarté.** Une instance spot coûte nettement moins cher que la même instance à la demande, mais AWS peut la reprendre avec un préavis de 2 minutes. ticketpdf génère les billets PDF juste après l'achat, pendant les 10 minutes de pic : c'est précisément le moment où une interruption fait le plus de dégâts (billets non livrés, file de rattrapage), et où la demande spot est la plus incertaine. Le gain possible serait de l'ordre de 15 à 20 USD/mois, en supposant la remise spot habituelle de 60 à 70 % (prix spot non relevé). Il vaut mieux arrêter la VM hors événement, comme pour le dev (même gain, sans risque pendant le pic), ou passer la génération de PDF en fonction serverless.

**6. Gain modeste, mais au bon endroit.** Les deux leviers appliqués économisent environ 2 USD/mois sur une facture FlashTicket de 93,61 USD/mois. Les vrais postes sont le flux Kinesis allumé toute l'année et les deux VM. Ils ont été choisis pour la partie C parce qu'ils sont **sans risque** (modifications sur place, rien de détruit) et vérifiables en 15 minutes. L'échelle à zéro du flux rapporterait environ 33 USD/mois, mais `process-order` écrit dans ce flux : le supprimer hors événement demande de rendre l'écriture optionnelle dans le code, donc un changement applicatif à tester. C'est la prochaine étape.

## 7. Retour de fin de module
- La décision d'architecture que nous prendrions différemment :
- La compétence du module que nous jugeons la moins acquise :
