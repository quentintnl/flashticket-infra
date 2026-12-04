#!/usr/bin/env bash
# Résumé lisible d'un fichier mesures/verif-<libellé>.txt : retire les avertissements k6
# (une ligne par requête en échec), la barre de progression et les métriques de bas niveau.
# Usage : scripts/resume-verif.sh mesures/verif-avant.txt
grep -vE 'level=warning|^\s*$|running \(|default \[|^ *(data_|http_req_(blocked|connecting|receiving|sending|tls|waiting)|iteration|vus)|execution:|script:|output:|scenarios:|\* (chauffe|leviers)|^ +[█▄▀]|/ \\|\\/|Grafana|k6\.io|Entering directory|Leaving directory' "$1"
