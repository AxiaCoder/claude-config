#!/usr/bin/env python3
"""Vérifie que les hooks de `settings.macos.json` et ceux du plugin (`hooks/hooks.json`) restent
d'accord. Sortie 0 si oui.

Chaque déclaration se réduit à des triplets (événement, outil, script) : le matcher se découpe sur
`|` (absent vaut `*`), le script est le nom du fichier sous `hooks/`, quel que soit l'interpréteur
ou la variable de chemin. Les hooks propres au poste (`PROPRES_AU_POSTE`) sont écartés.

Se lance après toute déclaration de hook : `python3 hooks/hooks-parite.test.py`
"""

from __future__ import annotations

import copy
import json
import pathlib
import re
import sys

RACINE = pathlib.Path(__file__).resolve().parent.parent
INSTALLATION = RACINE / "settings.macos.json"
PLUGIN = RACINE / "hooks" / "hooks.json"
PROPRES_AU_POSTE = {"collecteur-agents.py"}
SCRIPT = re.compile(r"hooks/([\w.-]+)")


def triplets(hooks: dict) -> set[tuple[str, str, str]]:
    """Rend les triplets (événement, outil, script) d'un bloc `hooks`, hors hooks propres au poste.

    Lève ValueError sur une commande qui n'appelle aucun script de `hooks/`.
    """
    resultat: set[tuple[str, str, str]] = set()
    for evenement, groupes in hooks.items():
        for groupe in groupes:
            outils = (groupe.get("matcher") or "*").split("|")
            for hook in groupe["hooks"]:
                commande = hook.get("command", "")
                trouve = SCRIPT.search(commande)
                if not trouve:
                    raise ValueError(f"hook sans script de hooks/ : {hook}")
                script = trouve.group(1)
                if script in PROPRES_AU_POSTE:
                    continue
                resultat.update((evenement, outil, script) for outil in outils)
    return resultat


def ecarts(installation: dict, plugin: dict) -> list[str]:
    """Rend les triplets présents d'un seul côté, une ligne lisible par écart ; liste vide si d'accord."""
    cote_installation = triplets(installation)
    cote_plugin = triplets(plugin)
    lignes = [f"absent du plugin : {t}" for t in sorted(cote_installation - cote_plugin)]
    lignes += [f"absent de settings.macos.json : {t}" for t in sorted(cote_plugin - cote_installation)]
    return lignes


def retirer_script(hooks: dict, script: str) -> dict:
    """Rend une copie de `hooks` sans aucune commande qui appelle `script`."""
    copie = copy.deepcopy(hooks)
    for groupes in copie.values():
        for groupe in groupes:
            groupe["hooks"] = [h for h in groupe["hooks"] if script not in h["command"]]
    return copie


def main() -> int:
    """Compare les deux déclarations, puis vérifie que la comparaison voit un hook retiré d'un côté."""
    sys.stdout.reconfigure(encoding="utf-8")
    installation = json.loads(INSTALLATION.read_text(encoding="utf-8"))["hooks"]
    plugin = json.loads(PLUGIN.read_text(encoding="utf-8"))["hooks"]
    echec = False

    for ligne in ecarts(installation, plugin):
        print(f"ÉCART {ligne}")
        echec = True

    if not triplets(plugin):
        print("ÉCHEC aucun hook lu dans hooks/hooks.json")
        echec = True

    for nom, a, b in (("plugin", installation, retirer_script(plugin, "garde-push.py")),
                      ("installation", retirer_script(installation, "garde-push.py"), plugin)):
        if not ecarts(a, b):
            print(f"ÉCHEC garde-push.py retiré côté {nom} : aucun écart relevé")
            echec = True

    commandes = json.dumps(installation)
    for exclu in sorted(PROPRES_AU_POSTE):
        if exclu not in commandes:
            print(f"ÉCHEC {exclu} est écarté mais n'est plus déclaré dans settings.macos.json")
            echec = True
        if exclu in json.dumps(plugin):
            print(f"ÉCHEC {exclu} est propre au poste et ne doit pas être déclaré dans hooks/hooks.json")
            echec = True

    if echec:
        return 1
    print("OK parité settings.macos.json ↔ hooks/hooks.json")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
