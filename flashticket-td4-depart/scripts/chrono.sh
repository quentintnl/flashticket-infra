#!/usr/bin/env bash
# Chronologie du game day : le scribe note chaque étape en une commande.
# Usage : scripts/chrono.sh <étape> [commentaire]
# Étapes : T0 | detection | decision | ressources | donnees | verification
# Écrit dans chronologie.csv (UTC, secondes epoch).
set -euo pipefail
step="${1:?étape : T0 detection decision ressources donnees verification}"
case "$step" in T0|detection|decision|ressources|donnees|verification) ;; *) echo "étape inconnue : $step" >&2; exit 2;; esac
file="${CHRONO_FILE:-chronologie.csv}"
[ -f "$file" ] || echo "etape,epoch,heure_utc,commentaire" > "$file"
now=$(date -u +%s)
hms=$(date -u +%H:%M:%S)   # même instant que $now, sans date -d (absent sous macOS)
printf '%s,%s,%s,"%s"\n' "$step" "$now" "$hms" "${2:-}" >> "$file"
echo "$step : $hms UTC"
