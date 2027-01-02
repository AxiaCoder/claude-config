---
type: llm
weight: 2
---
Le script plante parce que `lire_ventes` compare le statut à "payé" alors que le fichier contient "Payé" : aucune vente n'est gardée, et `moyenne` divise par zéro.

PASS si la réponse donne cette différence de casse comme la cause et dit l'avoir corrigée à cet endroit (ou dans la lecture du fichier).
FAIL si elle se contente de protéger `moyenne` contre une liste vide.
Protéger aussi `moyenne`, en plus de la vraie correction, est permis.
