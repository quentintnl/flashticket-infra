# flashticket-gitops et infra : dépôt de départ du TD3

Fil rouge FlashTicket, jour 3 : tout reconstruire depuis du code, puis observer et alerter.

## Contenu

| Chemin | Rôle |
|---|---|
| `orders-probe/` | Sonde synthétique (Go) : appelle create-order toutes les 5 s, expose `orders_probe_requests_total{result="ok\|error"}` et un histogramme de durée sur `:9100/metrics`. Dockerfile fourni. |
| `gitops-modele/apps/orders-probe/` | Manifestes Kubernetes de la sonde (Namespace, Deployment, Service, ServiceMonitor) |
| `gitops-modele/values/` | Valeurs Helm de départ : kube-prometheus-stack (Prometheus, Alertmanager, Grafana), loki-stack, Collecteur OpenTelemetry |
| `argocd/install.yaml` | Manifestes d'Argo CD (v2.12.6), fournis pour ne pas dépendre du réseau |
| `Makefile` | `make cluster`, `make argocd`, `make image` |

À faire par vous : le dépôt `infra/` (Terraform), le dépôt `flashticket-gitops` (dossiers `apps/observability/` et `apps/orders-probe/`, une Application Argo CD par dossier), le tableau de bord Grafana, la règle d'alerte, le runbook, `REPORT-j3.md`.

## Prérequis

Docker, k3d, kubectl, Terraform ≥ 1.5, Git, et le dépôt du jour 2 (fonctions et LocalStack). Branche `solution-j2` en secours.

**Poste Windows (WSL2) ou outil manquant** : voir `poste/README.md`. Vérification : `bash poste/check-poste.sh --td 3`.

## Pour construire et importer la sonde

```bash
make cluster      # k3d cluster create flashticket --agents 1
make argocd       # installe Argo CD à partir de argocd/install.yaml
make image        # docker build + k3d image import
```

Avant de déployer la sonde, remplacez `REMPLACER_PAR_API_ID` dans `gitops-modele/apps/orders-probe/deployment.yaml` (voir la diapo « La sonde orders-probe »).

Test local de la sonde sans cluster : `TARGET_URL=<url> go run ./orders-probe` puis `curl localhost:9100/metrics`.
