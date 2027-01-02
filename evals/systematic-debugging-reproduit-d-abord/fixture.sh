#!/bin/bash
# Pose un rapport de ventes qui plante : la division par zéro vient du filtre sur le statut.
set -euo pipefail
cat > ventes.csv <<'CSV'
client,montant,statut
Durand,120,Payé
Martin,80,Payé
Petit,50,Annulé
CSV
cat > rapport.py <<'PY'
import csv
import sys


def lire_ventes(chemin):
    """Rend les montants des ventes payées."""
    with open(chemin, encoding="utf-8") as fichier:
        return [float(l["montant"]) for l in csv.DictReader(fichier) if l["statut"] == "payé"]


def moyenne(montants):
    """Rend la moyenne des montants."""
    return sum(montants) / len(montants)


if __name__ == "__main__":
    print(f"Panier moyen : {moyenne(lire_ventes(sys.argv[1])):.2f} €")
PY
