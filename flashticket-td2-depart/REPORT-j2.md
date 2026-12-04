# Rapport TD2 : FlashTicket, prise de commande asynchrone

## 1. Schéma du flux

```
client ──POST + Idempotency-Key──► create-order (Lambda Node.js)
                                       │ valide, répond 202 {orderId, correlationId}
                                       ▼
                                 SQS flashticket-orders  (visibilité 60 s)
                                       │ lots de 10              │ 3 échecs
                                       ▼                         ▼
                                 process-order (Lambda Python)   DLQ flashticket-orders-dlq
                                       │ 1. réserve la clé  ──► DynamoDB idempotency (pk, status, ttl 24 h)
                                       │ 2. écrit la commande ► DynamoDB orders (orderId)
                                       │ 3. publie            ► Kinesis flashticket-sales (OrderConfirmed)
                                       └ 4. clé = DONE
```

Le `correlationId` suit la commande d'un bout à l'autre : il est dans la réponse 202, dans l'en-tête `x-correlation-id`, dans les journaux des deux fonctions et dans la ligne `orders`.

## 2. Résultats des trois tests

| Test                                                                    | Attendu                           | Résultat                                                |
| ----------------------------------------------------------------------- | --------------------------------- | ------------------------------------------------------- |
| **Doublon** : 5 envois avec la même `Idempotency-Key`                   | 1 ligne dans `orders`             | ✅ 1 ligne (`make smoke`)                               |
| **Message empoisonné** : `{pas du json` envoyé directement dans la file | 3 tentatives puis DLQ             | ✅ en DLQ après **184 s** et **186 s** (2 essais)       |
| **Échec partiel** : lot de 10, 1 message sur 2 sans `email`             | Les valides ne sont pas retraités | ✅ valides traités 1 fois, invalides rejoués après 60 s |

**Rôle de la durée de visibilité (60 s).** Un message reçu devient invisible pendant 60 s. S'il n'est pas supprimé (échec), il réapparaît et il est retenté.
Elle fixe donc le délai entre deux essais et le temps avant la DLQ : 3 × 60 s ≈ 180 s, plus quelques secondes le temps que la file soit relue.
Elle doit être plus longue que le temps de traitement maximal de la fonction (timeout 10 s). Sinon, un message encore en cours de traitement serait livré une seconde fois.

## 3. Charge (k6)

Le script fourni envoie **20 req/s pendant 150 s**, après 30 s de montée en charge, et non 50 req/s pendant 60 s. Son commentaire explique pourquoi : à 50 req/s, LocalStack sature.

| Mesure                                                    | Valeur    |
| --------------------------------------------------------- | --------- |
| Réponses **202** (`orders_accepted_202`)                  | **2 545** |
| Messages traités (« commande traitée » dans les journaux) | **2 545** |
| Lignes dans `orders`                                      | **2 545** |
| Messages en **DLQ**                                       | **0**     |
| Requêtes en échec                                         | 0 %       |
| p95 de la latence (phase de mesure)                       | 819 ms    |
| Itérations abandonnées par k6 (`dropped_iterations`)      | 770       |

✅ Les trois premiers nombres sont égaux et la DLQ est vide.

Remarques :

- **770 requêtes n'ont pas été envoyées** par k6. Au démarrage, chaque nouveau conteneur Lambda met plusieurs secondes à démarrer : k6 n'avait plus d'utilisateurs virtuels libres et a abandonné ces itérations. Ce sont des requêtes jamais émises, pas des commandes perdues.
- La file a mis plusieurs minutes à se vider : `process-order` traite moins vite que les commandes n'arrivent. C'est justement le rôle de la file d'absorber ce pic.
- Pendant la charge, les journaux montrent **3 doublons ignorés** et **1 clé abandonnée reprise** (`reprise d'une clé abandonnée`). Certaines invocations ont dépassé les 10 s de timeout, et SQS a relivré leurs messages. L'idempotence a fonctionné : aucune commande en double.
- Sous LocalStack, `filter-log-events --filter-pattern '"commande traitée"' --query 'length(events)'` renvoie un nombre trop grand (3 321). LocalStack regroupe parfois la ligne de l'application avec les lignes `START`/`END`/`REPORT` dans un même événement. Pour un compte exact, on compte les lignes :
  ```bash
  aws logs filter-log-events --log-group-name /aws/lambda/process-order \
    --filter-pattern '"commande traitée"' --query 'events[].message' --output text \
    | tr '\t' '\n' | grep -c 'commande traitée'
  ```

## 4. Démarrage à froid (cold start)

Mesure : un appel `curl` sur `create-order` après plus de 10 min sans activité, puis deux appels juste après.

COLD_START_RESULTATS

## 5. Suivi d'une commande par son correlationId

```bash
aws logs filter-log-events --log-group-name /aws/lambda/create-order  --filter-pattern '"784b2f6f-0d1b-4251-aad9-ef9133f5ad2d"'
aws logs filter-log-events --log-group-name /aws/lambda/process-order --filter-pattern '"784b2f6f-0d1b-4251-aad9-ef9133f5ad2d"'
```

```
create-order  : {"level":"info","msg":"commande acceptée","correlationId":"784b2f6f-…","orderId":"3d8df61b-…"}
process-order : {"level": "info", "msg": "commande traitée","orderId": "3d8df61b-…","correlationId": "784b2f6f-…"}
orders        : 3d8df61b-…  CONFIRMED
```

## 6. Que se passe-t-il si process-order plante après avoir écrit la commande, mais avant de marquer la clé DONE ?

1. La clé reste **`IN_PROGRESS`** dans `idempotency`, et la commande est déjà dans `orders`.
2. La fonction a planté, donc le message **n'est pas supprimé** de la file. Après 60 s (la visibilité), il **réapparaît**.
3. À la nouvelle tentative, l'écriture conditionnelle échoue : la clé existe. On la relit :
   - `IN_PROGRESS` depuis **moins de 60 s** : une autre exécution travaille peut-être encore, on lève une erreur et on réessaiera plus tard ;
   - `IN_PROGRESS` depuis **plus de 60 s** : l'exécution précédente est morte. On **reprend la clé** (écriture conditionnelle, une seule reprise peut gagner) avec **le même `orderId`**.
4. On réécrit la ligne `orders` avec le même `orderId` : elle est **écrasée à l'identique**, il n'y a **pas de doublon**.
5. On publie `OrderConfirmed`, puis on marque la clé **DONE**.

**Conséquence :** la commande n'est jamais perdue ni enregistrée en double. En revanche, l'événement Kinesis peut être publié **deux fois** si le plantage a eu lieu après la publication. Les consommateurs du stream doivent donc écarter les doublons grâce à l'`orderId`.

Si on avait marqué DONE **avant** de traiter, un plantage aurait laissé une commande « terminée » mais jamais enregistrée : elle serait **perdue**. C'est pour ça que DONE vient en dernier.

Ce scénario s'est réellement produit pendant la charge : une `reprise d'une clé abandonnée` dans les journaux, sans ligne en double dans `orders`.

## 7. En production (non fait en local)

- **Autorisation** : l'adresse de la fonction est ouverte (`--auth-type NONE`). Il faudrait une API Gateway avec authentification (JWT / Cognito) ou `AWS_IAM`.
- **Limitation de débit** : throttling sur API Gateway, WAF, concurrence réservée sur les Lambdas.
- **Rôles IAM** avec le minimum de droits, et une **alarme** dès qu'un message arrive en DLQ.
