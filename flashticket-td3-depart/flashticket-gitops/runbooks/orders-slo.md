# Runbook : OrdersBudgetBurnFast (SLO création de commande)

**SLO** : 99,9 % des appels à `create-order` réussissent sur 30 jours glissants.
**Budget d'erreur** : 0,1 % des requêtes, soit 43,2 min d'indisponibilité totale par mois.
**Alerte** : `OrdersBudgetBurnFast` (severity `page`), quand le taux d'erreur dépasse 1,44 % (14,4 x le budget) à la fois sur 1 h et sur 5 min, pendant 2 min. À ce rythme, le budget du mois est épuisé en environ 2 jours.

## Symptômes

- Alerte `OrdersBudgetBurnFast` en *firing* dans Alertmanager / Grafana.
- Panneau « Taux d'erreur » du tableau *FlashTicket · orders (RED)* au-dessus de la ligne rouge.
- Journaux de la sonde avec `"result":"error"` (code HTTP 0, 429, 5xx ou délai dépassé).
- Côté utilisateurs : commandes refusées ou en échec à la création.

## Vérifications (dans cet ordre)

1. **Ampleur** : dans Prometheus, `orders:error_ratio:rate5m` et `orders:error_ratio:rate1h`. Erreur totale (100 %) ou partielle ?
2. **Type d'erreur** : journaux de la sonde dans Grafana (Explore, Loki) :
   `{namespace="flashticket", app="orders-probe"} |= "error"`
   - `status: 429` ou `TooManyRequestsException` : fonction bridée (concurrence réservée).
   - `status: 5xx` : erreur dans la fonction.
   - `status: 0` / délai dépassé : LocalStack ou le réseau.
3. **La fonction** :
   ```bash
   aws --endpoint-url http://localhost:4566 lambda get-function-concurrency --function-name create-order
   aws --endpoint-url http://localhost:4566 lambda get-function --function-name create-order --query 'Configuration.State'
   ```
4. **Les dépendances** : la file existe et reçoit des messages.
   ```bash
   aws --endpoint-url http://localhost:4566 sqs get-queue-url --queue-name flashticket-orders
   ```
5. **Un changement récent ?** Dernier `terraform apply`, dernier commit du dépôt GitOps (historique Argo CD).
6. **Faux positif ?** La sonde elle-même : `kubectl -n flashticket get pods`, et un appel manuel à l'URL de `create-order`.

## Actions

| Cause | Action |
|---|---|
| Concurrence réservée à 0 (fonction coupée) | `aws --endpoint-url http://localhost:4566 lambda delete-function-concurrency --function-name create-order` |
| Ressource supprimée ou modifiée à la main (dérive) | `terraform plan` puis `terraform apply` dans `infra/envs/dev` |
| Mauvais déploiement (image, configuration) | `git revert` du commit fautif dans le dépôt GitOps, Argo CD resynchronise |
| LocalStack arrêté | `make up` dans le dépôt du jour 2, puis `terraform apply` |

Après l'action : vérifier que `orders:error_ratio:rate5m` redescend à 0 et que l'alerte passe à *resolved*. Noter le temps d'incident pour le calcul du budget consommé.

## Personne à prévenir

1. **Astreinte FlashTicket** (équipe plateforme), immédiatement : l'alerte est de sévérité `page`.
2. **Responsable produit billetterie** si l'incident dure plus de 15 min ou si plus de 25 % du budget mensuel est consommé.
3. Après résolution : courte note d'incident (cause, durée, budget consommé) dans `REPORT` / le canal de l'équipe.
