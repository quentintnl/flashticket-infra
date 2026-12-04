#!/usr/bin/env bash
# Partie C : prouver qu'un levier appliqué ne casse pas les SLO du jour 3.
# Usage : scripts/verif-leviers.sh [libellé]      (à lancer à la racine du dépôt)
#   URL      Function URL de create-order (obligatoire)
#   AWS_CMD  commande AWS (défaut : aws ; AWS_ENDPOINT_URL vient de .env.example)
#   DUREE    durée de la charge k6 (défaut : 3m)
# Écrit mesures/verif-<libellé>.txt : à citer dans REPORT-j4.md.
set -uo pipefail
# --endpoint-url explicite : la CLI v1 (pipx install awscli) ignore AWS_ENDPOINT_URL pour SQS.
AWS="${AWS_CMD:-aws --endpoint-url ${AWS_ENDPOINT_URL:-}}"
: "${AWS_ENDPOINT_URL:?AWS_ENDPOINT_URL absent : source .env.example (LocalStack, ex. http://localhost:4566)}"
: "${URL:?URL absente : export URL=<Function URL de create-order>}"
label="${1:-apres-leviers}"
mkdir -p mesures
out="mesures/verif-$label.txt"
exec > >(tee "$out") 2>&1

echo "== Vérification « $label » : $(date -u +%Y-%m-%dT%H:%M:%SZ)"

echo; echo "== 1. Configuration appliquée"
for fn in create-order process-order; do
  mem=$($AWS lambda get-function-configuration --function-name "$fn" --query MemorySize --output text 2>/dev/null || echo "?")
  echo "fonction $fn : mémoire $mem Mo"
done
$AWS logs describe-log-groups --log-group-name-prefix /aws/lambda/ \
  --query 'logGroups[].[logGroupName,retentionInDays]' --output text 2>/dev/null \
  | awk '{ printf "journaux %s : rétention %s\n", $1, ($2=="None" || $2=="" ? "illimitée" : $2 " jours") }'
for t in $($AWS dynamodb list-tables --query TableNames --output text 2>/dev/null); do
  ttl=$($AWS dynamodb describe-time-to-live --table-name "$t" \
    --query 'TimeToLiveDescription.[TimeToLiveStatus,AttributeName]' --output text 2>/dev/null || echo "?")
  echo "table $t : TTL $ttl"
done

echo; echo "== 2. Charge de ${DUREE:-3m} face aux SLO (p95 < 500 ms, erreurs < 0,1 %)"
k6 run --quiet -e URL="$URL" -e DUREE="${DUREE:-3m}" loadtest/k6-leviers.js
k6_rc=$?

echo; echo "== 3. Fraîcheur du traitement : file vidée 60 s après la charge ?"
sleep 60
qurl=$($AWS sqs get-queue-url --queue-name flashticket-orders --query QueueUrl --output text 2>/dev/null || true)
if [ -n "$qurl" ]; then
  n=$($AWS sqs get-queue-attributes --queue-url "$qurl" --attribute-names ApproximateNumberOfMessages \
    --query Attributes.ApproximateNumberOfMessages --output text)
  echo "messages encore en file : $n"
  fresh_ok=$([ "${n:-1}" -eq 0 ] && echo 1 || echo 0)
else
  echo "file flashticket-orders introuvable"; fresh_ok=0
fi

echo; echo "== 4. make smoke"
make smoke
smoke_rc=$?

echo; echo "== Verdict"
[ "$k6_rc" -eq 0 ] && echo "[OK] latence et disponibilité dans les SLO" || echo "[KO] un seuil k6 est franchi (code $k6_rc)"
[ "$fresh_ok" -eq 1 ] && echo "[OK] file vidée en moins de 60 s" || echo "[KO] la file n'est pas vidée en 60 s"
[ "$smoke_rc" -eq 0 ] && echo "[OK] make smoke au vert" || echo "[KO] make smoke en échec"
echo "Résultat enregistré dans $out"
[ "$k6_rc" -eq 0 ] && [ "$fresh_ok" -eq 1 ] && [ "$smoke_rc" -eq 0 ]
