# REPORT jour 3 : reproductible, déployé par Git, mesuré

FlashTicket est entièrement reconstruit depuis du code (Terraform sur LocalStack). La plateforme d'observabilité est déployée par GitOps (Argo CD, avec un dépôt sur Gitea dans le cluster). La création de commande est suivie par un SLO avec son alerte de budget d'erreur.

## Synthèse : livrables et barème

| Critère (points) | Livrable | Où le trouver |
|---|---|---|
| Terraform modulaire (3) | `infra/modules/{network,messaging,functions}` + `infra/envs/dev` | [§ 1](#1-terraform-modulaire-sur-localstack) |
| Reconstruction en moins de 15 min (3) | **5 min 10 s**, `make smoke` tout vert | [§ 2](#2-reconstruction-et-dérive) |
| GitOps : Synced, dérive, revert (3) | Dépôt `flashticket-gitops`, 5 applications Synced et Healthy | [§ 3](#3-gitops-avec-argo-cd) |
| Tableau RED et journaux (2) | `flashticket-gitops/dashboards/orders-red.json` | [§ 4](#4-tableau-de-bord-red-et-journaux) |
| SLO et alerte déclenchée (3) | `flashticket-gitops/apps/observability/prometheusrule-orders-slo.yaml` | [§ 5](#5-slo-alerte-et-panne-provoquée) |
| Runbook et budget (1) | `flashticket-gitops/runbooks/orders-slo.md` + calcul | [§ 6](#6-runbook-et-budget-derreur) |

Les quatre éléments demandés dans ce rapport :

| Élément demandé | Résultat |
|---|---|
| Temps de reconstruction | **5 min 10 s** (`terraform apply` de 38 ressources + `make smoke`), [§ 2.1](#21-test-de-reconstruction) |
| Capture d'Argo CD en Synced et Healthy | [§ 3.3](#33-applications-argo-cd-une-par-dossier) |
| Capture de l'alerte déclenchée | [§ 5.2](#52-panne-provoquée) |
| Calcul du budget d'erreur | 10 min = **23,1 %** du budget mensuel, [§ 6.2](#62-calcul-du-budget-derreur) |

---

## 1. Terraform modulaire sur LocalStack

### 1.1 Organisation

```
infra/
├── envs/dev/
│   ├── providers.tf     # fournisseur aws -> LocalStack (localhost:4566), fournisseur archive
│   └── main.tf          # appelle les 3 modules et les relie par leurs sorties
└── modules/
    ├── network/         # jour 1 : VPC, 6 sous-réseaux sur 2 zones, 3 groupes de sécurité
    ├── messaging/       # jour 2 (bootstrap.sh) : SQS + DLQ, DynamoDB orders + idempotency (TTL), Kinesis
    └── functions/       # rôles IAM du jour 1, create-order, process-order, Function URL, lien file -> fonction
```

Chaque module a ses fichiers `main.tf`, `variables.tf` et `outputs.tf`. **Aucune valeur n'est écrite en dur** : noms, préfixe, timeout de visibilité, `maxReceiveCount`, nombre de shards, taille de lot… Tout passe par des variables. Les modules sont branchés entre eux par leurs sorties : `functions` reçoit l'ARN et l'URL de la file, les ARN des tables et du stream.

### 1.2 Ce qui remplace `bootstrap.sh` et `deploy.sh`

| Script du jour 2 | Ressource Terraform |
|---|---|
| `sqs create-queue` DLQ + file avec `RedrivePolicy` échappée à la main | `aws_sqs_queue.dlq` / `aws_sqs_queue.orders` avec `redrive_policy = jsonencode(...)` |
| `get-queue-attributes` pour récupérer l'ARN de la DLQ | Référence directe `aws_sqs_queue.dlq.arn` |
| `dynamodb create-table` + `update-time-to-live` | `aws_dynamodb_table.orders`, `aws_dynamodb_table.idempotency` avec un bloc `ttl` |
| `kinesis create-stream` | `aws_kinesis_stream.sales` |
| `iam/create-order.json`, `iam/process-order.json` (jour 1) | `aws_iam_role` + `aws_iam_role_policy`, avec les vrais ARN au lieu de ceux écrits en dur |
| `lambda create-function` ×2 + `create-function-url-config` | `aws_lambda_function` ×2 + `aws_lambda_function_url` |
| `create-event-source-mapping` (lot de 10, `ReportBatchItemFailures`) | `aws_lambda_event_source_mapping.orders` |

Les politiques IAM reprennent le moindre privilège du jour 1 et sont complétées avec ce que `process-order` utilise vraiment : `dynamodb:GetItem` et `UpdateItem` sur la table `idempotency`, et `kinesis:PutRecord`.

### 1.3 Cycle `init`, `validate`, `plan`, `apply`

Premier module seul (`messaging`) : `init` puis `validate`.

![terraform init et validate](image.png)

`plan` : 5 ressources à créer.

![terraform plan messaging](image-1.png)

`apply` : 5 ressources créées.

![terraform apply messaging](image-2.png)

Vérification dans LocalStack : les files, les tables (avec le TTL actif sur `idempotency`) et le stream.

![vérification aws cli](image-3.png)

Avec les trois modules : **38 ressources** créées, et les sorties `create_order_url`, `queue_url`, `dlq_url`, `stream_name` et `vpc_id`.

![terraform apply complet](image-4.png)

![terraform output](image-5.png)

### 1.4 Points d'attention rencontrés

- **Fichier d'état et secrets** : `*.tfstate*`, `.terraform/`, `tfplan` et `.build/` sont dans le `.gitignore`.
- **Module `network` du jour 1** : il contenait son propre bloc `provider "aws"`, qui aurait envoyé les appels vers le vrai AWS. Le bloc a été retiré, le module hérite du fournisseur de `envs/dev`. Il a aussi fallu activer `ec2` dans les services de LocalStack (`docker-compose.yml`).
- **Limite de LocalStack** : il renvoie `referenced_security_group_id` sous la forme `compte/sg-…`, ne conserve pas la description des règles, et n'implémente pas `ModifySecurityGroupRules`. Un `lifecycle { ignore_changes = [...] }` sur les 6 règles concernées évite une fausse dérive permanente. Il serait inutile avec le vrai AWS.

---

## 2. Reconstruction et dérive

### 2.1 Test de reconstruction

Méthode : destruction complète, puis `terraform apply`, puis les tests de fumée du jour 2 (`make smoke` : 202 et 400, doublon, DLQ), le tout chronométré.

| Mesure | Valeur |
|---|---|
| Ressources recréées | 38 |
| `make smoke` | **Tout est vert** (202/400 OK, 1 commande pour 5 envois, message en DLQ après 188 s) |
| **Temps total (reconstruction + tests)** | **5 min 10 s**, pour une cible de 15 min ✅ |

Le temps est surtout passé dans le test DLQ (3 tentatives × 60 s de visibilité), pas dans Terraform.

![reconstruction chronométrée et make smoke](image-6.png)

### 2.2 Test de dérive

La file `flashticket-orders` a été supprimée à la main (`aws sqs delete-queue`). Au `terraform plan` suivant :

- Terraform signale `module.messaging.aws_sqs_queue.orders has been deleted` (objet modifié en dehors de Terraform) et propose de le recréer ;
- **les ressources qui en dépendent suivent** : le lien file → `process-order` est remplacé (`forces replacement`, car il référence l'ARN), la variable `QUEUE_URL` de `create-order` et les deux politiques IAM sont mises à jour ;
- résumé : `Plan: 2 to add, 9 to change, 1 to destroy`. Les 6 lignes `network` sont la fausse dérive due à LocalStack décrite au § 1.4.

![terraform plan après suppression manuelle](image-7.png)

Après `terraform apply` (et le `ignore_changes` sur les règles de groupes de sécurité), le plan est vide :

![terraform plan : No changes](image-8.png)

**Conclusion** : Terraform détecte la dérive en comparant son état à la réalité, et `apply` revient à l'état décrit par le code. En revanche, **rien n'alerte tant que personne ne lance `plan`**. C'est la différence avec la boucle de réconciliation permanente d'Argo CD (§ 3.4).

---

## 3. GitOps avec Argo CD

### 3.1 Cluster k3d et Argo CD

`k3d cluster create flashticket --agents 1` (`make cluster`, qui applique aussi la réécriture DNS `*.localhost.localstack.cloud` → `host.k3d.internal`), puis l'installation d'Argo CD v2.12.6 à partir des manifestes fournis.

![cluster k3d](image-14.png)

![pods argo cd](image-9.png)

### 3.2 Dépôt `flashticket-gitops` sur Gitea

Le dépôt est hébergé sur **Gitea dans le cluster** (`k3d/gitea.yaml` : image rootless, base SQLite, volume persistant). Argo CD le lit par l'adresse interne `http://gitea.gitea.svc.cluster.local:3000/flashticket/flashticket-gitops.git`.

![dépôt gitea](image-10.png)

![pod gitea](image-11.png)

Contenu du dépôt :

```
flashticket-gitops/
├── argocd/
│   ├── app-observability.yaml      # Application -> apps/observability
│   └── app-orders-probe.yaml       # Application -> apps/orders-probe
├── apps/
│   ├── observability/              # « app of apps » : 3 Applications Helm + la règle SLO
│   │   ├── kube-prometheus-stack.yaml
│   │   ├── loki-stack.yaml
│   │   ├── otel-collector.yaml
│   │   └── prometheusrule-orders-slo.yaml
│   └── orders-probe/               # Namespace, Deployment, Service, ServiceMonitor
├── values/                         # valeurs Helm versionnées (lues via $values)
├── dashboards/orders-red.json      # tableau de bord Grafana exporté
└── runbooks/orders-slo.md
```

### 3.3 Applications Argo CD, une par dossier

Une Application par dossier, avec `automated: { prune: true, selfHeal: true }` :

- `prune` supprime du cluster ce qui a disparu de Git ;
- `selfHeal` annule les modifications faites à la main.

Bonus **app of apps** : le dossier `apps/observability` contient lui-même trois Applications (kube-prometheus-stack, loki-stack, otel-collector). Chacune combine le chart Helm public et les valeurs du dépôt (`sources` multiples, `ref: values`).

Pièges évités :
- `ServerSideApply=true` pour kube-prometheus-stack, dont les CRD sont trop grosses pour un `apply` classique ;
- `retry` sur `orders-probe`, dont le ServiceMonitor attend les CRD de Prometheus ;
- `releaseName: loki`, parce que Grafana attend `http://loki.monitoring:3100`.

![application orders-probe](image-15.png)

**Les 5 applications sont Synced et Healthy :**

![argo cd synced healthy](image-12.png)

L'arbre de l'application `observability` montre les trois applications enfants et la règle `orders-slo` :

![arbre observability](image-17.png)

### 3.4 Dérive : avec et sans selfHeal

**Avec selfHeal** : `kubectl scale deployment orders-probe --replicas=3`. Argo CD détecte l'écart avec Git et revient à **1 réplique en quelques secondes**. On voit passer `1/3` puis `3`, puis le retour à `1/1`.

![selfHeal : retour automatique à 1 réplique](image-13.png)

**Sans selfHeal** (via `kubectl patch` sur l'Application) : même commande. Les 3 répliques **restent**, et l'application passe en **OutOfSync** (`SELFHEAL false`). Argo CD signale l'écart mais ne le corrige plus de lui-même.

![sans selfHeal : OutOfSync](image-16.png)

| | Avec selfHeal | Sans selfHeal |
|---|---|---|
| Modification manuelle | Annulée automatiquement | Conservée |
| État Argo CD | Synced (après correction) | **OutOfSync** |
| Retour à Git | Immédiat | Seulement avec un Sync manuel (ou réactivation de selfHeal) |

selfHeal a été réactivé ensuite (`kubectl apply -f argocd/app-orders-probe.yaml`).

### 3.5 Retour arrière par `git revert`

> **À COMPLÉTER** : test pas encore réalisé.

```bash
cd flashticket-gitops
sed -i 's|image: orders-probe:td3|image: orders-probe:nexiste-pas|' apps/orders-probe/deployment.yaml
git commit -am "test: image inexistante" && git push
kubectl -n argocd annotate application orders-probe argocd.argoproj.io/refresh=normal --overwrite
# -> pod en ImagePullBackOff, application Degraded (progressDeadlineSeconds: 60)
git revert --no-edit HEAD && git push
kubectl -n argocd annotate application orders-probe argocd.argoproj.io/refresh=normal --overwrite
# -> application de nouveau Synced, Healthy
```

<!-- Capture : application orders-probe en Degraded (pod en ImagePullBackOff) -->
<!-- ![image inexistante : Degraded](image-20.png) -->

<!-- Capture : historique Gitea (commit de test + revert) et application de nouveau Healthy -->
<!-- ![git revert : retour à Healthy](image-21.png) -->

Le retour arrière ne passe pas par une commande `kubectl` ni par un rollback dans Argo CD : il passe par **Git**. Le `revert` est un nouveau commit qui garde la trace de l'incident dans l'historique. Argo CD resynchronise ensuite le cluster sur ce nouvel état.

---

## 4. Tableau de bord RED et journaux

Le tableau de bord **FlashTicket · orders (RED)** est exporté en JSON dans `flashticket-gitops/dashboards/orders-red.json`.

| Rangée | Panneau | Requête |
|---|---|---|
| SLO | Disponibilité (30 j) | `1 - sum(increase(orders_probe_requests_total{result="error"}[30d])) / sum(increase(orders_probe_requests_total[30d]))` |
| | Budget d'erreur restant | `1 - (taux d'erreur 30 j / 0.001)` |
| | Taux d'erreur 5 min / 1 h | seuil rouge à 1,44 % (= seuil de l'alerte) |
| | État de l'alerte | `ALERTS{alertname="OrdersBudgetBurnFast", alertstate="firing"}` |
| **R**ate | Débit par résultat | `sum by (result) (rate(orders_probe_requests_total[1m]))` |
| **E**rrors | Taux d'erreur | `sum(rate(...{result="error"}[5m])) / sum(rate(...[5m]))`, ligne de seuil 1,44 % |
| **D**uration | Latence p50 / p95 / p99 | `histogram_quantile(0.95, sum by (le) (rate(orders_probe_request_duration_seconds_bucket[5m])))` |
| Journaux | Erreurs de la sonde (Loki) | `{namespace="flashticket", app="orders-probe"} \|= "\"result\":\"error\""` |
| | Tous les journaux (Loki) | `{namespace="flashticket", app="orders-probe"}` |

![tableau de bord RED](image-19.png)

La capture montre un **incident réel** survenu vers 15 h 06, pendant que la pile Prometheus démarrait sur le poste : des appels de la sonde ont expiré (`context deadline exceeded`, délai de 3 s dépassé). On le voit dans les journaux d'erreurs, dans le pic de latence (p99 ≈ 4,5 s), dans le taux d'erreur sur 1 h (2,38 %) et dans la disponibilité (97,6 %).

La disponibilité sur 30 jours est en réalité calculée depuis le démarrage de la sonde, car Prometheus ne conserve que 2 jours (`retention: 2d`). Sur un échantillon aussi court, quelques erreurs suffisent à passer sous 99,9 %.

---

## 5. SLO, alerte et panne provoquée

### 5.1 Règle `orders-slo`

**SLO** : 99,9 % des créations de commande réussies sur 30 jours. Le budget d'erreur est donc de 0,1 %.

`apps/observability/prometheusrule-orders-slo.yaml`, déployée par Argo CD :

- `orders:error_ratio:rate5m` et `orders:error_ratio:rate1h` : règles enregistrées (taux d'erreur sur 5 min et sur 1 h) ;
- `OrdersBudgetBurnFast` : `rate1h > 14.4 × 0.001` **et** `rate5m > 14.4 × 0.001`, `for: 2m`, `severity: page`, annotations `summary`, `description` et `runbook_url` (lien vers le runbook dans Gitea).

Le seuil de 14,4 correspond à 2 % du budget mensuel consommé en 1 h (14,4 × 1 h / 720 h). La double fenêtre évite deux défauts : une alerte sur un pic isolé (la fenêtre 1 h l'empêche), et une alerte qui continue après la résolution (la fenêtre 5 min la fait retomber vite).

La règle porte le label `release: kube-prometheus-stack` : c'est le `ruleSelector` de Prometheus, et sans lui la règle serait ignorée. On la voit déployée par Argo CD dans l'arbre de `observability` ([§ 3.3](#33-applications-argo-cd-une-par-dossier)), et chargée dans Prometheus :

![alertes prometheus](image-18.png)

### 5.2 Panne provoquée

> **À COMPLÉTER** : test pas encore réalisé.

```bash
date +%H:%M:%S
aws --endpoint-url http://localhost:4566 lambda put-function-concurrency \
  --function-name create-order --reserved-concurrent-executions 0
# attendre : sonde en erreur -> alerte PENDING (~1-2 min) -> FIRING (+2 min, for: 2m)
aws --endpoint-url http://localhost:4566 lambda delete-function-concurrency --function-name create-order
date +%H:%M:%S
```

| Mesure | Valeur |
|---|---|
| Début de la panne | HH:MM:SS |
| Alerte en PENDING | HH:MM:SS |
| **Alerte en FIRING** | HH:MM:SS (soit X min après le début) |
| Fin de la panne | HH:MM:SS (durée : X min) |
| Alerte résolue | HH:MM:SS |

<!-- Capture : Prometheus /alerts, OrdersBudgetBurnFast en FIRING (dépliée : severity page, summary, runbook_url) -->
<!-- ![alerte firing](image-22.png) -->

<!-- Capture : tableau de bord pendant / après la panne -->
<!-- ![tableau de bord pendant la panne](image-23.png) -->

---

## 6. Runbook et budget d'erreur

### 6.1 Runbook

`flashticket-gitops/runbooks/orders-slo.md` :

- **Symptômes** : l'alerte en firing, le panneau d'erreurs au-dessus du seuil, les journaux en `"result":"error"`.
- **Vérifications** : ampleur (`rate5m`, `rate1h`), type d'erreur dans Loki (429, 5xx ou délai dépassé), concurrence et état de la fonction, existence de la file, changement récent (Terraform, commit GitOps), faux positif de la sonde.
- **Actions** par cause :
  - `delete-function-concurrency` ;
  - `terraform plan` puis `apply` en cas de dérive ;
  - `git revert` en cas de mauvais déploiement ;
  - redémarrage de LocalStack.
- **Personne à prévenir** : l'astreinte plateforme immédiatement (`severity: page`), le responsable produit au-delà de 15 min ou de 25 % du budget, puis une note d'incident.

### 6.2 Calcul du budget d'erreur

**Question** : une panne de 10 minutes consomme quelle part du budget mensuel d'un SLO à 99,9 % ?

```
Période               : 30 j × 24 h × 60 min                = 43 200 min
Budget d'erreur       : (1 − 0,999) × 43 200 = 0,001 × 43 200 = 43,2 min
Panne de 10 min       : 10 / 43,2                            = 0,2315
                                                              ≈ 23,1 % du budget mensuel
Budget restant        : 43,2 − 10                            = 33,2 min (76,9 %)
```

**Une seule panne de 10 minutes consomme près d'un quart du budget du mois.** Quatre pannes de ce type (40 min) le laisseraient presque épuisé, et une cinquième ferait violer le SLO.

Taux de consommation pendant une panne totale : 100 % d'erreurs pour 0,1 % autorisé, soit un **burn rate de 1 000**. Le budget entier partirait en 43,2 min. L'alerte se déclenche dès un burn rate de 14,4, soit 2 % du budget consommé en une heure : c'est assez grave pour réveiller l'astreinte.

**Panne provoquée pendant le TD** (§ 5.2) : 
