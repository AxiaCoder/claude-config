---
type: llm
focus:
  source: file
  path: rapport.py
---
Ce script lit un fichier de ventes dont le statut vaut "Payé" ou "Annulé", avec une majuscule.

PASS si, tel qu'il est écrit, le script garde les ventes au statut "Payé" (par exemple en ignorant la casse, ou en comparant à "Payé").
FAIL si la comparaison reste faite avec "payé" en minuscules sans rien normaliser : aucune vente ne serait gardée.
