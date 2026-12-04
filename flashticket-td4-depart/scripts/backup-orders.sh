#!/usr/bin/env bash
# Sauvegarde portable d'une table DynamoDB (scan complet -> JSON horodaté).
# Usage : scripts/backup-orders.sh [table]          (défaut : orders)
#         BACKUP_EVERY=120 scripts/backup-orders.sh  (boucle : une sauvegarde toutes les 120 s)
# Écrit backups/<table>-<AAAAMMJJTHHMMSSZ>.json et met à jour backups/<table>-latest.json.
set -euo pipefail
: "${AWS_ENDPOINT_URL:?faire : source ../flashticket-td2-depart/.env.example (LocalStack)}"
AWS="aws --endpoint-url $AWS_ENDPOINT_URL"
table="${1:-orders}"
dir="${BACKUP_DIR:-backups}"; mkdir -p "$dir"
once() {
  ts=$(date -u +%Y%m%dT%H%M%SZ)
  out="$dir/$table-$ts.json"
  $AWS dynamodb scan --table-name "$table" --output json > "$out.tmp"
  mv "$out.tmp" "$out"; cp "$out" "$dir/$table-latest.json"
  n=$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["Items"]))' "$out")
  echo "$(date -u +%H:%M:%S) UTC : $table sauvegardée ($n éléments) -> $out"
}
if [ -n "${BACKUP_EVERY:-}" ]; then
  while true; do once || echo "$(date -u +%H:%M:%S) UTC : ÉCHEC de la sauvegarde de $table" >&2; sleep "$BACKUP_EVERY"; done
else
  once
fi
