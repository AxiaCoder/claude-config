#!/usr/bin/env python3
"""Hook Stop : bloque l'arrêt une fois quand la session laisse, hors de son dépôt, des fichiers
non commités d'un autre dépôt git qu'elle a écrits.

Lit la transcription de la session et celles de ses sous-agents, relève les fichiers écrits par
`Write`, `Edit` et `MultiEdit`, et ne garde que ceux d'un autre dépôt git encore non commités.
Chaque fichier est dit « commitable » si toutes ses lignes ajoutées viennent de la session
(voir `etat_du_fichier`), « partagé » sinon. Le hook ne commite ni ne pousse rien.

Sortie toujours 0 ; toute erreur laisse passer l'arrêt sans rien écrire.
"""

from __future__ import annotations

import json
import os
import pathlib
import re
import subprocess
import sys

OUTILS_D_ECRITURE = {"Write", "Edit", "MultiEdit"}
DELAI_GIT = 10


def lancer_git(dossier: str, *arguments: str) -> subprocess.CompletedProcess:
    """Lance `git` dans `dossier` et rend le résultat ; lève sur git absent ou délai dépassé."""
    return subprocess.run(
        ["git", *arguments], cwd=dossier, capture_output=True,
        encoding="utf-8", errors="replace", timeout=DELAI_GIT,
    )


def cle(chemin: str) -> str:
    """Rend la forme comparable d'un chemin : résolu (liens suivis), casse normalisée sous Windows."""
    return os.path.normcase(os.path.realpath(chemin))


def identite_du_depot(dossier: str) -> str | None:
    """Rend la forme comparable (voir `cle`) du dossier git commun au dépôt qui contient `dossier`,
    identique pour le dépôt et tous ses worktrees, ou None hors de tout dépôt.
    """
    if not os.path.isdir(dossier):
        return None
    resultat = lancer_git(dossier, "rev-parse", "--git-common-dir")
    if resultat.returncode != 0 or not resultat.stdout.strip():
        return None
    return cle(os.path.join(dossier, resultat.stdout.strip()))


def racine_du_depot(dossier: str) -> str | None:
    """Rend la racine résolue du dépôt git qui contient `dossier`, ou None hors de tout dépôt."""
    if not os.path.isdir(dossier):
        return None
    resultat = lancer_git(dossier, "rev-parse", "--show-toplevel")
    if resultat.returncode != 0 or not resultat.stdout.strip():
        return None
    return os.path.realpath(resultat.stdout.strip())


def transcriptions(chemin: str) -> list[pathlib.Path]:
    """Rend la transcription de la session suivie de celles de ses sous-agents."""
    principale = pathlib.Path(chemin)
    sous_agents = principale.with_suffix("") / "subagents"
    return [principale, *sorted(sous_agents.glob("*.jsonl"))]


def textes_ecrits(entree: dict) -> list[str]:
    """Rend les textes qu'un appel `Write`, `Edit` ou `MultiEdit` écrit dans son fichier."""
    if "content" in entree:
        return [str(entree["content"])]
    if "new_string" in entree:
        return [str(entree["new_string"])]
    return [str(edit.get("new_string", "")) for edit in entree.get("edits", []) if isinstance(edit, dict)]


def remplacements(entree: dict) -> list[tuple[str, str]]:
    """Rend les paires (fragment remplacé, fragment écrit) ligne à ligne d'un appel `Edit` ou
    `MultiEdit` ; vide pour un `Write`.

    `old_string` et `new_string` de même nombre de lignes s'apparient ligne à ligne. Sinon seules
    leurs premières lignes s'apparient, et leurs dernières si chacun en a au moins deux : ce sont
    les seules qui peuvent être des fragments de ligne.
    """
    if "content" in entree:
        return []
    edits = [entree] if "new_string" in entree else [e for e in entree.get("edits", []) if isinstance(e, dict)]
    paires: list[tuple[str, str]] = []
    for edit in edits:
        anciennes = str(edit.get("old_string", "")).split("\n")
        nouvelles = str(edit.get("new_string", "")).split("\n")
        if len(anciennes) == len(nouvelles):
            paires += zip(anciennes, nouvelles)
            continue
        paires.append((anciennes[0], nouvelles[0]))
        if len(anciennes) > 1 and len(nouvelles) > 1:
            paires.append((anciennes[-1], nouvelles[-1]))
    return paires


def ecritures(fichiers: list[pathlib.Path], cwd: str) -> dict[str, tuple[list[str], list[tuple[str, str]]]]:
    """Rend, par chemin résolu, les textes écrits par la session dans les transcriptions données
    et ses paires de remplacement (voir `remplacements`).

    Une ligne JSON illisible est sautée ; une transcription illisible lève.
    """
    trouvees: dict[str, tuple[list[str], list[tuple[str, str]]]] = {}
    for fichier in fichiers:
        for ligne in fichier.read_text(encoding="utf-8", errors="replace").splitlines():
            try:
                objet = json.loads(ligne)
            except json.JSONDecodeError:
                continue
            if not isinstance(objet, dict) or objet.get("type") != "assistant":
                continue
            contenu = (objet.get("message") or {}).get("content")
            if not isinstance(contenu, list):
                continue
            for bloc in contenu:
                if not isinstance(bloc, dict) or bloc.get("type") != "tool_use" or bloc.get("name") not in OUTILS_D_ECRITURE:
                    continue
                entree = bloc.get("input") or {}
                chemin = entree.get("file_path")
                if not chemin:
                    continue
                reel = os.path.realpath(os.path.join(cwd, chemin))
                textes, paires = trouvees.setdefault(reel, ([], []))
                textes.extend(textes_ecrits(entree))
                paires.extend(remplacements(entree))
    return trouvees


def normaliser(ligne: str) -> str:
    """Rend une ligne sans ses blancs de fin (retour chariot compris)."""
    return ligne.rstrip()


def longueur_de_l_entete(lignes: list[str]) -> int:
    """Rend le nombre de lignes de l'en-tête YAML en tête de `lignes`, bornes `---` comprises,
    ou 0 si la première ligne n'est pas `---` ou si l'en-tête n'est pas refermé.
    """
    if not lignes or normaliser(lignes[0]) != "---":
        return 0
    for index, ligne in enumerate(lignes[1:], start=1):
        if normaliser(ligne) == "---":
            return index + 1
    return 0


def lignes_modifiees(chemin: str) -> tuple[list[str], list[str]] | None:
    """Rend les lignes non commitées ajoutées au fichier et celles qui en sont retirées, ou None
    s'il n'a rien de non commité.

    Un fichier non suivi compte en entier, sans ligne retirée ; un fichier suivi, par les `+` et
    les `-` de `git diff HEAD`. Les lignes ajoutées dans l'en-tête YAML du fichier sur disque
    (voir `longueur_de_l_entete`) sont exclues.
    """
    dossier, nom = os.path.split(chemin)
    etat = lancer_git(dossier, "status", "--porcelain", "--untracked-files=all", "--", nom)
    if etat.returncode != 0 or not etat.stdout.strip():
        return None
    contenu = pathlib.Path(chemin).read_text(encoding="utf-8", errors="replace").splitlines()
    entete = longueur_de_l_entete(contenu)
    if etat.stdout.startswith("??"):
        return contenu[entete:], []
    diff = lancer_git(dossier, "diff", "HEAD", "--no-color", "--no-ext-diff", "-U0", "--", nom)
    if diff.returncode != 0:
        return contenu[entete:], []
    ajoutees = []
    retirees = []
    numero = 0
    for ligne in diff.stdout.splitlines():
        if ligne.startswith("@@"):
            numero = int(re.match(r"@@ -\S+ \+(\d+)", ligne).group(1))
        elif ligne.startswith("+") and not ligne.startswith("+++"):
            if numero > entete:
                ajoutees.append(ligne[1:])
            numero += 1
        elif ligne.startswith("-") and not ligne.startswith("---"):
            retirees.append(ligne[1:])
    return ajoutees, retirees


def rend_une_ligne_retiree(ligne: str, paires: list[tuple[str, str]], retirees: set[str]) -> bool:
    """Dit si remplacer dans `ligne` une occurrence d'un fragment écrit non vide par son fragment
    remplacé, pour l'une des `paires`, redonne l'une des lignes `retirees` (déjà normalisées).
    """
    for ancien, nouveau in paires:
        if not nouveau:
            continue
        debut = ligne.find(nouveau)
        while debut != -1:
            if normaliser(ligne[:debut] + ancien + ligne[debut + len(nouveau):]) in retirees:
                return True
            debut = ligne.find(nouveau, debut + 1)
    return False


def etat_du_fichier(ajoutees: list[str], retirees: list[str], textes: list[str],
                    paires: list[tuple[str, str]]) -> str:
    """Rend « commitable » si chaque ligne ajoutée non vide vient de la session, « partagé » sinon.

    Une ligne vient de la session si elle figure entière dans ses textes, ou si elle redonne une
    ligne retirée en y défaisant un remplacement de la session (voir `rend_une_ligne_retiree`).
    Les lignes se comparent sans leurs blancs de fin.
    """
    de_la_session = {normaliser(l) for texte in textes for l in texte.splitlines()}
    retirees_normalisees = set(map(normaliser, retirees))
    etrangeres = [
        l for l in map(normaliser, ajoutees)
        if l and l not in de_la_session and not rend_une_ligne_retiree(l, paires, retirees_normalisees)
    ]
    return "partagé" if etrangeres else "commitable"


def a_commiter(entree: dict) -> dict[str, list[tuple[str, str]]]:
    """Rend, par racine de worktree, les fichiers écrits hors du dépôt de la session et non
    commités, chacun avec son état. Un worktree du dépôt de la session compte comme ce dépôt.
    """
    cwd = entree.get("cwd") or os.getcwd()
    identite_session = identite_du_depot(cwd)
    par_depot: dict[str, list[tuple[str, str]]] = {}
    for chemin, (textes, paires) in ecritures(transcriptions(entree["transcript_path"]), cwd).items():
        if not os.path.isfile(chemin):
            continue
        dossier = os.path.dirname(chemin)
        identite = identite_du_depot(dossier)
        if identite is None or identite == identite_session:
            continue
        depot = racine_du_depot(dossier)
        modifiees = lignes_modifiees(chemin)
        if depot is None or modifiees is None:
            continue
        ajoutees, retirees = modifiees
        par_depot.setdefault(depot, []).append((chemin, etat_du_fichier(ajoutees, retirees, textes, paires)))
    return par_depot


def raison(par_depot: dict[str, list[tuple[str, str]]]) -> str:
    """Rend le message de blocage : les fichiers par dépôt, puis la consigne."""
    lignes = ["Cette session a écrit, hors de son dépôt, des fichiers encore non commités :"]
    for depot, fichiers in sorted(par_depot.items()):
        lignes.append(f"- dépôt {depot}")
        for chemin, etat in sorted(fichiers):
            lignes.append(f"  - {chemin} : {etat}")
    lignes += [
        "",
        "« commitable » : toutes les lignes ajoutées viennent de cette session. "
        "« partagé » : d'autres lignes viennent d'ailleurs — seules celles de la session se "
        "commitent, jamais le fichier entier.",
        "Propose ce commit à l'utilisateur et ne fais rien sans son accord. Si tu commites, suis "
        "les conventions de commit du dépôt cible, lues dans son `git log`. Ne pousse rien.",
    ]
    return "\n".join(lignes)


def main() -> int:
    """Lit l'entrée du hook sur stdin et bloque l'arrêt si des fichiers restent à commiter."""
    try:
        entree = json.loads(sys.stdin.read())
        if entree.get("stop_hook_active"):
            return 0
        par_depot = a_commiter(entree)
        if par_depot:
            sys.stdout.reconfigure(encoding="utf-8")
            print(json.dumps({"decision": "block", "reason": raison(par_depot)}, ensure_ascii=False))
    except Exception:
        return 0
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
