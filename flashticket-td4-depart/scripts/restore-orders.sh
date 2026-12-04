#!/usr/bin/env bash
# Réimporte une sauvegarde JSON (sortie de « aws dynamodb scan ») par lots de 25 (limite de batch-write-item).
# Usage : scripts/restore-orders.sh [fichier] [table]   (défaut : backups/orders-latest.json orders)
# La table doit exister (recréée par terraform apply).
set -euo pipefail
: "${AWS_ENDPOINT_URL:?faire : source ../flashticket-td2-depart/.env.example (LocalStack)}"
AWS="aws --endpoint-url $AWS_ENDPOINT_URL"
file="${1:-backups/orders-latest.json}"; table="${2:-orders}"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
python3 - "$file" "$table" "$work" <<'PY'
import json, sys
f, table, work = sys.argv[1:]
items = json.load(open(f))["Items"]
for i in range(0, len(items), 25):
    lot = {table: [{"PutRequest": {"Item": it}} for it in items[i:i+25]]}
    json.dump(lot, open(f"{work}/lot-{i//25:05d}.json", "w"))
print(f"{len(items)} éléments, {(len(items)+24)//25} lots")
PY
for lot in "$work"/lot-*.json; do
  un=$($AWS dynamodb batch-write-item --request-items "file://$lot" --query 'length(UnprocessedItems.*[])' --output text 2>/dev/null || echo err)
  [ "$un" = "0" ] || [ "$un" = "None" ] || echo "lot $(basename "$lot") : $un non traités, relancer le script (PutRequest idempotent)" >&2
done
echo "Restauré : $($AWS dynamodb scan --table-name "$table" --select COUNT --query Count --output text) éléments dans $table"
