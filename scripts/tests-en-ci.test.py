#!/usr/bin/env python3
"""Vérifie que chaque test du dépôt est lancé par la CI et listé dans le README. Sortie 0 si oui.

Un test, c'est un fichier `*.test.sh` ou `*.test.py`, ou un dossier `mods/<mod>/tests/`, versionné
ou à versionner (non ignoré). Chacun attend une commande : `sh <chemin>`, `python3 <chemin>` ou
`claude plugin test mods/<mod>`. Deux listes sont comparées à l'attendu, dans les deux sens (test
oublié, commande sans test) : les lignes `lancer …` de `.github/workflows/tests.yml`, et les
commandes du README.

⚠️ Se lance après l'ajout, le déplacement ou la suppression d'un test :
`python3 scripts/tests-en-ci.test.py`
"""

from __future__ import annotations

import pathlib
import re
import subprocess
import sys

RACINE = pathlib.Path(__file__).resolve().parent.parent
WORKFLOW = RACINE / ".github" / "workflows" / "tests.yml"
README = RACINE / "README.md"
COMMANDE_DE_TEST = re.compile(r"^(sh \S+\.test\.sh|python3 \S+\.test\.py|claude plugin test mods/[^/\s]+)\b")


def commandes_attendues(racine: pathlib.Path) -> set[str]:
    """Rend la commande attendue pour chaque test trouvé sous `racine` (fichiers suivis ou non ignorés)."""
    sortie = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        cwd=racine, capture_output=True, encoding="utf-8", check=True,
    ).stdout
    attendues: set[str] = set()
    for chemin in filter(None, sortie.split("\0")):
        if chemin.endswith(".test.sh"):
            attendues.add(f"sh {chemin}")
        elif chemin.endswith(".test.py"):
            attendues.add(f"python3 {chemin}")
        else:
            mod = re.match(r"^mods/([^/]+)/tests/", chemin)
            if mod:
                attendues.add(f"claude plugin test mods/{mod.group(1)}")
    return attendues


def commandes_du_workflow(texte: str) -> set[str]:
    """Rend les commandes passées à `lancer` dans le workflow."""
    return {m.group(1).strip() for m in re.finditer(r"^\s*lancer (.+)$", texte, re.MULTILINE)}


def commandes_du_readme(texte: str) -> set[str]:
    """Rend les commandes de test citées en début de ligne dans le README, commentaire de fin retiré."""
    trouvees: set[str] = set()
    for ligne in texte.splitlines():
        m = COMMANDE_DE_TEST.match(ligne.strip())
        if m:
            trouvees.add(m.group(1))
    return trouvees


def comparer(nom: str, attendues: set[str], listees: set[str]) -> int:
    """Affiche les écarts entre attendu et listé ; rend le nombre d'écarts."""
    ecarts = 0
    for commande in sorted(attendues - listees):
        print(f"ROUGE {nom} : test absent de la liste : {commande}")
        ecarts += 1
    for commande in sorted(listees - attendues):
        print(f"ROUGE {nom} : commande sans test dans le dépôt : {commande}")
        ecarts += 1
    if not ecarts:
        print(f"ok {nom} : {len(listees)} tests listés, {len(attendues)} trouvés")
    return ecarts


def main() -> int:
    """Compare le workflow et le README aux tests du dépôt ; sortie 1 s'il y a un écart."""
    attendues = commandes_attendues(RACINE)
    ecarts = 0
    if WORKFLOW.is_file():
        ecarts += comparer("workflow", attendues, commandes_du_workflow(WORKFLOW.read_text(encoding="utf-8")))
    else:
        print(f"ROUGE workflow : {WORKFLOW.relative_to(RACINE)} absent")
        ecarts += 1
    ecarts += comparer("README", attendues, commandes_du_readme(README.read_text(encoding="utf-8")))
    return 1 if ecarts else 0


if __name__ == "__main__":
    sys.exit(main())
