# Revue croisée · dépôt de Quentin (flashticket-infra)

4 décembre 2026 · Louka Lemonnier

Le dépôt de Quentin se reconstruit en grande partie depuis le code : Terraform crée 38 ressources sur LocalStack. Trois points empêchent pourtant une reconstruction complète sans intervention manuelle :
- le serveur Gitea qui héberge le dépôt GitOps ;
- l'adresse de `create-order` écrite en dur dans la sonde ;
- une étape de construction non automatisée.

Ce document guide la vérification de ces points par des tests, puis répond aux 12 questions.

## Le dépôt en un coup d'œil

Le dépôt [`quentintnl/flashticket-infra`](https://github.com/quentintnl/flashticket-infra) (branche `main`) range chaque jour dans son dossier. Le TD 3 dépend du TD 2 : LocalStack et le code des fonctions viennent de `flashticket-td2-depart`, Terraform et GitOps de `flashticket-td3-depart`.

| Dossier | Contenu utile à la revue | État |
| --- | --- | --- |
| `flashticket-infra-depart/` | TD 1 : `network/network.tf`, `iam/*.json`, durcissement de la VM, preuves (Lynis, nftables) | Complet, `REPORT-j1.md` |
| `flashticket-td2-depart/` | LocalStack (`docker-compose.yml`, avec `ec2`), `Makefile` (`up`, `reset`, `smoke`, `load`), fonctions, `scripts/smoke.sh`, charge k6 | Complet, sauf la mesure de démarrage à froid (`COLD_START_RESULTATS` jamais remplacé dans `REPORT-j2.md`) |
| `flashticket-td3-depart/infra/` | Terraform : modules `network`, `messaging`, `functions` et `envs/dev` (38 ressources), `.terraform.lock.hcl` commité | Complet |
| `flashticket-td3-depart/flashticket-gitops/` | 5 Applications Argo CD (app of apps), règle SLO, runbook, tableau `orders-red.json` | Complet, mais hébergé sur **Gitea dans le cluster** (`k3d/gitea.yaml`), pas sur GitHub |
| `REPORT-j3.md` | Rapport détaillé (reconstruction en 5 min 10 s) | Deux parties marquées **« À COMPLÉTER »** : le `git revert` (3.5) et la panne provoquée (5.2) |

Trois choix à noter dès maintenant, car ils reviennent dans plusieurs questions :

- **Le dépôt GitOps vit dans Gitea, à l'intérieur du cluster.** Si on supprime le cluster, le dépôt suivi par Argo CD disparaît avec lui. Pour reconstruire, il faut :
  - réinstaller Gitea ;
  - créer l'utilisateur et le dépôt `flashticket/flashticket-gitops` ;
  - y pousser le dossier.

  Aucun script ni cible `make` ne le fait.
- **L'adresse de `create-order` est écrite en dur dans la sonde** (`TARGET_URL: http://s7g3k6kotw1v0l7vqs792ewuh70fjdbs…`). Cet identifiant change à chaque reconstruction. Après un `make reset` suivi de `terraform apply`, la sonde appelle une adresse morte, et l'alerte SLO se déclenche à tort.
- **Aucun `README` à la racine** n'indique l'ordre de reconstruction entre les trois dossiers. Le `Makefile` du TD 2 annonce encore `make bootstrap`, qui appelle un `scripts/bootstrap.sh` absent. Le script est dans `poste/`, et Terraform l'a de toute façon remplacé.

## Méthode et déroulé

1. **Préparer le poste.** Libérer les noms et les ports utilisés par l'environnement du relecteur, puis cloner le dépôt côté WSL (étape 1).
2. **Reconstruire depuis zéro** (étape 2) :
   - démarrer LocalStack ;
   - construire `create-order` ;
   - lancer `terraform apply`, chronométré ;
   - lancer `make smoke` ;
   - relancer un `plan`, qui doit afficher « No changes ».
3. **Tests ciblés** (étape 3) : démarrage à froid, dérive Terraform, dépendance lente (pause de LocalStack), message empoisonné, recherche d'une alerte sur la DLQ, droits et secrets.
4. **Répondre aux 12 questions** à partir des constats et des tests.
5. **Restitution** : 3 points forts, 3 risques, une recommandation par risque.

La partie GitOps (Gitea, Argo CD, Prometheus) n'a pas été reconstruite pendant la revue. Les questions qui la concernent s'appuient sur la lecture du code et du rapport.

## Étapes 1 et 2 · Préparer le poste et reconstruire

### Étape 1 : libérer la place et cloner

L'environnement de Quentin utilise **les mêmes noms que celui du relecteur** : conteneur `flashticket-localstack`, port 4566, cluster k3d `flashticket`. Il faut arrêter son propre environnement d'abord, sinon les deux se percutent.

```bash
cd ~/flashticket-infra && docker compose down
k3d cluster stop flashticket
docker ps                                             # aucun conteneur flashticket ne doit rester

git clone https://github.com/quentintnl/flashticket-infra.git ~/revue-quentin
cd ~/revue-quentin && git log --oneline -5
```

### Étape 2 : reconstruire depuis zéro, chronomètre en main

On suit uniquement ce que le dépôt fournit, sans rien corriger. Chaque étape manuelle qu'il faut deviner est un constat pour la question « Peut-on reconstruire avec le seul dépôt ? ».

```bash
cd ~/revue-quentin/flashticket-td2-depart
debut=$(date +%s)
make up && source .env.example                         # LocalStack avec ec2
(cd functions/create-order && npm ci && npm run package) # étape non automatisée

cd ../flashticket-td3-depart/infra/envs/dev
terraform init
terraform apply -auto-approve                          # attendu : 38 added
terraform output

cd ~/revue-quentin/flashticket-td2-depart && make smoke   # attendu : Tout est vert (~4 min)
echo "Reconstruction : $(( $(date +%s) - debut )) s"

cd ../flashticket-td3-depart/infra/envs/dev && terraform plan   # attendu : No changes
```

| Contrôle | Attendu (selon son rapport) | Observé le 4 décembre |
| --- | --- | --- |
| `terraform apply` | 38 ressources créées | ✅ `Apply complete! Resources: 38 added`, sans erreur |
| `make smoke` | 202/400 OK, 1 commande pour 5 envois, DLQ après ~188 s | ✅ Tout est vert, message en DLQ après 185 s |
| Durée totale | 5 min 10 s (cible : moins de 15 min) | ✅ **524 s, soit 8 min 44 s**, dans la cible mais plus long que son chiffre |
| `terraform plan` après coup | No changes (grâce à ses `ignore_changes`) | ✅ `No changes. Your infrastructure matches the configuration.` |
| Étapes devinées | Aucune idéalement | ⚠️ 2 : construire `create-order` avec npm, et l'ordre entre les dossiers TD 2 et TD 3 |

**Observations (étapes 1 et 2)**

- **Version testée** : commit `7bb99ee`, fusion de la PR #1 (`feat/day_three`) sur `main`. Le travail se fait sur une branche par jour, fusionnée par pull request, ce qui donne un historique lisible.
- **L'infrastructure se reconstruit entièrement depuis le code** : 38 ressources sur LocalStack vide, tests de fumée au vert, puis aucun écart au `plan` suivant. Les `ignore_changes` font bien leur travail.
- **8 min 44 s au lieu de 5 min 10 s.** L'écart vient de ce que le chiffre du rapport ne compte pas : `npm ci`, le téléchargement des fournisseurs par `terraform init`, et le temps de taper les commandes. Les ressources lentes sont :
  - les files SQS, environ 25 s chacune ;
  - le flux Kinesis, 25 s ;
  - `process-order`, 29 s.

  Le test DLQ du `make smoke` compte à lui seul pour 185 s.
- **Deux étapes ne sont écrites nulle part** : la construction de `create-order` (`npm ci && npm run package`) avant `terraform apply`, et l'ordre d'exécution, LocalStack dans `flashticket-td2-depart` puis Terraform dans `flashticket-td3-depart`. Sans README à la racine, il faut les deviner. Une cible `make rebuild` les enchaînerait.
- **Avertissements sans gravité** :
  - `npm ci` signale 1 vulnérabilité modérée, et un paquet de 1,1 Mo : le SDK AWS est embarqué alors que le runtime le fournit déjà ;
  - Terraform affiche `AWS account ID not found`, ce qui est normal avec `skip_requesting_account_id` sur LocalStack.
- **Descriptions accentuées acceptées** : les groupes de sécurité « Segment données : n'accepte que l'applicatif… » ont été créés sans erreur. LocalStack les tolère, mais le vrai AWS refuse les apostrophes et les accents dans ces descriptions. Ce code échouerait à la première mise en production.
- **Ce test ne couvre pas la partie GitOps** (Gitea, Argo CD, sonde). La reconstruction complète demanderait en plus les étapes manuelles décrites au test F.

## Étape 3 · Tests ciblés

Les tests se lancent depuis `~/revue-quentin/flashticket-td3-depart/infra/envs/dev`, après `source ../../../../flashticket-td2-depart/.env.example`.

> **Note sur un premier passage invalide (4 décembre, 11h25).** Un premier essai des tests A, B et C a tourné contre l'environnement du relecteur, et non contre celui de Quentin. Ses résultats ont été écartés, et le test A a été refait à 11h45. Ce faux pas révèle quand même un point du code. Les fonctions, tables et rôles ont des noms fixes (`create-order`, `process-order`, `orders`, `idempotency`, `flashticket-create-order`). La variable `prefix` existe, mais elle ne s'applique qu'aux files et au flux. Conséquences :
>
> - deux environnements dans le même compte se marchent dessus ;
> - un état Terraform qui vise le mauvais compte modifie sans prévenir les ressources d'un autre. Ce jour-là, son Terraform a ajouté des politiques aux rôles du relecteur.
>
> À reporter dans les questions Sécurité 1 et Excellence opérationnelle 1.

### Test A · Démarrage à froid (Performance, question 2)

À faire **juste après le `terraform apply`, avant `make smoke`** : le premier appel tombe forcément sur une fonction « froide ». C'est la mesure qui manque au rapport du TD 2.

```bash
URL=$(terraform output -raw create_order_url)
for i in 1 2 3; do
  curl -s -o /dev/null -w "appel $i : %{http_code} en %{time_total}s\n" -X POST "$URL" \
    -H 'content-type: application/json' -H "Idempotency-Key: cold-$i" \
    -d '{"eventId":"revue","seats":1,"email":"revue@test.fr"}'
done
```

**Observé** (11h45, sur son LocalStack, juste après un `apply` neuf de 38 ressources) :

| Appel | Code | Durée |
| --- | --- | --- |
| 1 (à froid) | 202 | **1,56 s** |
| 2 | 202 | 0,077 s |
| 3 | 202 | 0,081 s |

Le démarrage à froid coûte environ **1,5 s**, soit 20 fois un appel « chaud ». Sous LocalStack, ce temps inclut le lancement d'un conteneur Lambda : il ne vaut donc pas mesure AWS.

Il reste sous le délai de 3 s de la sonde, si bien qu'un premier appel à froid ne déclenche pas de fausse erreur. En revanche, plusieurs démarrages en rafale lors d'un pic de ventes s'additionnent, comme l'ont montré les 770 requêtes abandonnées de son test de charge.

C'était la mesure manquante de `REPORT-j2.md` § 4. La question Performance 2 passe de « non mesuré » à « mesuré par la revue ». Le risque sur la concurrence non limitée du consommateur demeure.

### Test B · Dérive Terraform (Excellence opérationnelle, question 1)

```bash
aws sqs delete-queue --queue-url "$(terraform output -raw queue_url)"
terraform plan -no-color | grep -E "has been deleted|will be|must be|Plan:"
terraform apply -auto-approve && terraform plan
(cd ~/revue-quentin/flashticket-td2-depart && SMOKE_DLQ=0 make smoke)
```

Résultat valide : non obtenu pendant la séance (voir la note plus haut).

### Test C · Dépendance lente (Fiabilité, question 1)

On fige LocalStack 20 secondes pendant qu'une commande est en cours. La fonction `create-order` attend alors SQS ; la sonde, elle, abandonne après 3 s.

```bash
curl -s -o /dev/null -w "réponse %{http_code} en %{time_total}s\n" --max-time 40 -X POST "$URL" \
  -H 'content-type: application/json' -H 'Idempotency-Key: lent-1' \
  -d '{"eventId":"revue","seats":1,"email":"revue@test.fr"}' &
sleep 1; docker pause flashticket-localstack; sleep 20; docker unpause flashticket-localstack; wait
```

Dans son code, `new SQSClient({})` n'a pas de délai maximal propre : seul le timeout de 10 s de la fonction limite l'attente. Il n'y a ni circuit breaker, ni réponse de repli. Résultat mesuré : non obtenu pendant la séance.

### Test D · Message qui échoue toujours (Fiabilité, question 2)

`make smoke` a déjà prouvé le passage en DLQ après 3 tentatives. Restait à vérifier **qui est prévenu** et **combien de temps** le message reste en DLQ.

```bash
cd ~/revue-quentin
grep -rniE "dlq|ApproximateNumberOfMessages|alarm" flashticket-td3-depart/infra flashticket-td3-depart/flashticket-gitops
aws sqs get-queue-attributes --queue-url "$(terraform -chdir=flashticket-td3-depart/infra/envs/dev output -raw dlq_url)" \
  --attribute-names MessageRetentionPeriod
```

**Observé** :
- Aucune occurrence de `alarm` ni de `ApproximateNumberOfMessages` dans `infra/` et `flashticket-gitops/`. La DLQ n'apparaît que dans sa propre définition et dans les sorties Terraform.
- `MessageRetentionPeriod` vaut `345600`, soit 4 jours. Le module `messaging` ne fixe pas `message_retention_seconds` : c'est la valeur par défaut.

Verdict confirmé : **Risque**, personne n'est prévenu. Un message non traité sous 4 jours disparaît de la DLQ sans que personne l'ait vu.

### Test E · Droits, secrets et ressources inutiles (Sécurité, Coûts, Durabilité)

```bash
cd ~/revue-quentin
grep -rnE 'Resource *= *"\*"|Action *= *"\*"' flashticket-td3-depart/infra/modules
grep -rniE "password|secret|access_key|token" flashticket-td3-depart --include=*.tf --include=*.yaml --include=*.yml
grep -rn "flashticket-sales\|GetRecords\|get_records" --include=*.py --include=*.ts --include=*.go .
aws logs describe-log-groups --query 'logGroups[].[logGroupName,retentionInDays]' --output table
```

Constats issus de la lecture du code : voir le tableau des 12 questions.

### Test F · Retour arrière GitOps (Excellence opérationnelle, question 2)

Son rapport marque ce test « À COMPLÉTER » (§ 3.5). Le reproduire demande :

1. `make cluster`, `make argocd` et `make image` ;
2. `kubectl apply -f k3d/gitea.yaml` ;
3. créer l'utilisateur `flashticket` et le dépôt dans Gitea (aucun script ne le fait) ;
4. corriger `TARGET_URL` ;
5. pousser le dépôt.

Ces étapes manuelles sont en elles-mêmes la réponse à la question.

## Les 12 questions

Sur 12 questions, la lecture du code et les tests donnent 1 conforme, 7 partiels, 3 risques et 1 à chiffrer.

| Pilier | Question | Constat | Où vérifier | Verdict |
| --- | --- | --- | --- | --- |
| Excellence opérationnelle | Reconstruire avec le seul dépôt ? Où est le runbook ? | Terraform recrée 38 ressources (8 min 44 s mesurées par la revue, tests au vert). Trois étapes restent hors code : construire `create-order` avec npm, installer Gitea et y créer le dépôt à la main, corriger `TARGET_URL` à chaque reconstruction. Il n'y a pas de README à la racine, et les noms fixes empêchent deux environnements de cohabiter. Le runbook est dans `flashticket-gitops/runbooks/orders-slo.md`. Il est lié à l'alerte par une `runbook_url` en `localhost:3000`, joignable seulement avec un port-forward. | Étape 2, test B | Partiel |
| Excellence opérationnelle | Voir qu'un déploiement a échoué, et revenir en arrière ? | Bon réflexe : avec `progressDeadlineSeconds: 60`, Argo CD affiche *Degraded* en 1 min. Le retour arrière est prévu par `git revert`, mais **non testé** (§ 3.5 « À COMPLÉTER »). Il n'y a aucune notification Argo CD, et Alertmanager n'a pas de destinataire. Côté Lambda, un mauvais `apply` n'est vu que par la sonde. | Test F, `REPORT-j3.md` § 3.5 | Partiel |
| Sécurité | Qui peut supprimer des données ? Où sont les secrets ? | Les rôles des fonctions n'ont aucun droit `Delete`, mais `process-order` peut écraser des données avec `PutItem`. Peuvent tout effacer : les identifiants Terraform (`destroy`), l'admin Argo CD (`prune: true`) et l'admin Gitea. Les noms fixes exposent aussi à un état Terraform pointé sur le mauvais compte. Les tables n'ont ni protection contre la suppression ni sauvegarde. Secrets : le mot de passe Grafana `flashticket-td3` est en clair dans `values/` (versionné), et le mot de passe initial d'Argo CD n'a jamais été changé. `.env` est bien ignoré. | Test E | Partiel |
| Sécurité | Un flux entre segments ou une politique IAM avec `*` non justifié ? | Aucun `*` dans l'IAM, mais du coup aucun droit `logs:*` : sur un vrai AWS, les fonctions n'écriraient aucun journal. Le réseau est propre : chaque segment n'accepte que le précédent, SSH est limité à `admin_cidr` (une validation refuse `0.0.0.0/0`), et le groupe par défaut est verrouillé. La sortie 443 vers `0.0.0.0/0` depuis l'applicatif est justifiée « via NAT si ajouté », mais sans NAT elle ne sert à rien. L'URL de la fonction n'a pas d'authentification, ce qui est assumé pour le local. | `modules/network/main.tf`, `modules/functions/main.tf` | Conforme |
| Fiabilité | Dépendance lente ? Plan de reprise testé ? | Le client SQS n'a pas de délai propre, et il n'y a ni circuit breaker ni repli : seul le timeout de 10 s de la fonction borne l'attente. La sonde abandonne à 3 s, ce qui alimente l'alerte. Visibilité de 60 s = 6 × 10 s, ce qui est correct. La reconstruction de l'infra est testée, mais **les données ne sont pas sauvegardées** : après une reprise, toutes les commandes sont perdues. | Test C | Partiel |
| Fiabilité | Message qui échoue toujours ? Qui est prévenu quand la DLQ se remplit ? | 3 tentatives puis DLQ (185 s, testé), échecs partiels gérés. **Personne n'est prévenu** : aucune alarme ni métrique sur la DLQ, alors que son propre `REPORT-j2.md` § 7 la recommande. La DLQ garde les messages 4 jours (valeur par défaut, vérifiée), puis ils disparaissent. | Test D | Risque |
| Performance | Premier goulot à 10 fois la charge ? | Mesuré au TD 2 : LocalStack sature à 50 req/s. La charge a été ramenée à 20 req/s, avec 770 requêtes non émises et un p95 à 819 ms. `process-order` vide la file plus lentement qu'elle ne se remplit. Sur AWS, à 10 fois la charge, le premier goulot serait les démarrages à froid en rafale (1,5 s chacun ici) et le quota de concurrence Lambda. Viendrait ensuite le flux Kinesis à 1 shard (1 000 enregistrements/s en écriture). | `REPORT-j2.md` § 3, test A | Partiel |
| Performance | Cold start mesuré ? Concurrence du consommateur limitée ? | Non mesuré dans son rapport (`COLD_START_RESULTATS` resté tel quel). Mesuré par la revue : **1,56 s à froid contre 0,08 s à chaud**. Le lien SQS → `process-order` n'a ni `maximum_concurrency` ni concurrence réservée : rien ne protège DynamoDB et Kinesis d'une rafale. | Test A, `modules/functions/main.tf` | Risque |
| Coûts | Coût hors événement, et quel poste domine ? | Le chemin de commande est facturé à l'usage (Lambda, SQS, DynamoDB à la demande), donc presque nul au repos. Les postes fixes sont le shard Kinesis, facturé à l'heure, et la VM ticketpdf du TD 1 si elle est déployée. Le poste principal serait la plateforme d'observabilité : un cluster Kubernetes avec Prometheus, Grafana et Loki dominerait sur un vrai cloud. À chiffrer avec la calculatrice AWS. | Lecture du code | À confirmer |
| Coûts | Qu'est-ce qui tourne et se paie entre deux ventes ? | La sonde crée **une vraie commande toutes les 5 s** (`eventId: "probe"`), soit 17 280 commandes par jour écrites dans DynamoDB et Kinesis. S'y ajoutent le shard Kinesis, la pile d'observabilité et le collecteur OpenTelemetry, qui tournent en permanence. | `orders-probe/main.go` | Risque |
| Durabilité | Ressources allouées sans servir ? Dans quelle région ? | Tout est en `eu-west-3` (Paris). Plusieurs ressources sont allouées sans servir : VPC, 6 sous-réseaux, passerelle Internet et 3 groupes de sécurité, alors qu'aucune machine n'y tourne. Le flux Kinesis n'a aucun consommateur dans le code. Le collecteur OpenTelemetry n'exporte que vers `debug` et ne reçoit rien. Alertmanager n'a pas de destinataire. | Test E | Partiel |
| Durabilité | Rétention des journaux et des données justifiée ? | Prometheus garde 2 jours alors que le SLO se calcule sur 30 (incohérence que le rapport signale lui-même). Loki n'a pas de persistance : les journaux sont perdus au redémarrage. Aucun groupe de journaux n'a de `retention_in_days`, donc sur AWS la rétention serait illimitée. La table `orders` n'a pas de TTL, alors que les commandes de la sonde s'y accumulent. La rétention de 24 h pour l'idempotence est justifiée. | Test E | Partiel |

## Restitution

Le message central : **une infrastructure solide et bien documentée, mais trois angles morts opérationnels**. On ne peut pas tout reconstruire sans intervention manuelle, personne n'est prévenu quand des commandes échouent, et la sonde produit de vraies données.

**Trois points forts**

- **Terraform modulaire et rigoureux** : 38 ressources sans aucun ARN écrit en dur, fichier de verrouillage versionné, et des `ignore_changes` commentés pour les seules limites de LocalStack. Reconstruction vérifiée par la revue en 8 min 44 s, tests au vert.
- **Sécurité réseau et IAM soignée** : chaque segment n'accepte que le précédent, SSH est verrouillé par une validation, et l'IAM ne contient aucun `*`.
- **SLO bien construit** : alerte à double fenêtre, label `release` présent, runbook concret. L'idempotence a tenu sous charge : doublons ignorés, clé abandonnée reprise.

**Trois risques, et une recommandation pour chacun**

| Risque | Pourquoi c'est grave | Recommandation |
| --- | --- | --- |
| Reconstruction incomplète : Gitea dans le cluster, `TARGET_URL` en dur, construction npm manuelle, noms de ressources fixes | Après une perte du cluster ou un `make reset`, le dépôt GitOps disparaît et la sonde déclenche une fausse alerte. Deux environnements ne peuvent pas cohabiter. | Héberger le dépôt GitOps hors du cluster (GitHub), ou ajouter un script qui recrée Gitea et pousse le dépôt. Ajouter une cible `make rebuild` (npm, `terraform apply`, `make smoke`) et un README à la racine. Préfixer tous les noms par `var.prefix`. |
| DLQ silencieuse, qui garde ses messages 4 jours | Des commandes payées peuvent échouer et disparaître sans que personne le sache | Alerter dès qu'un message arrive en DLQ, et fixer `message_retention_seconds = 1209600` (14 jours) sur la DLQ |
| La sonde écrit 17 280 vraies commandes par jour, sans sauvegarde des données | Les statistiques de vente sont faussées, le coût croît, et une reprise perd toutes les commandes | Marquer et filtrer les commandes de test (TTL sur `eventId = probe`), activer la sauvegarde DynamoDB et la protection contre la suppression |

**À finir de son côté** : réaliser le `git revert` (§ 3.5) et la panne provoquée (§ 5.2) de `REPORT-j3.md`, et reporter dans `REPORT-j2.md` § 4 la mesure du démarrage à froid.
