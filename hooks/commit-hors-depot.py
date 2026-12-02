#!/usr/bin/env python3
"""Hook Stop : bloque l'arrêt une fois quand la session laisse, hors de son dépôt, des fichiers
non commités d'un autre dépôt git qu'elle a écrits.

Lit la transcription de la session et celles de ses sous-agents, relève les fichiers écrits par
des appels réussis de `Write`, `Edit` et `MultiEdit`, et ne garde que ceux d'un autre dépôt git
encore non commités où la session a écrit après le dernier commit du fichier (toutes ses
écritures comptent s'il n'a jamais été commité). Il ne cherche pas qui a écrit quelle ligne : le
message demande de lire le `git diff` de chaque fichier et de ne proposer que les lignes de la
session. Le hook ne commite ni ne pousse rien.

Sortie toujours 0 ; toute erreur laisse passer l'arrêt sans rien écrire.
"""

from __future__ import annotations

import datetime
import json
import os
import pathlib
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


def ecritures(fichiers: list[pathlib.Path], cwd: str) -> dict[str, list[tuple[str | None, dict]]]:
    """Rend, par chemin résolu, les appels réussis `Write`, `Edit` et `MultiEdit` de la session
    dans les transcriptions données, chacun en (horodatage `timestamp` de sa ligne ou None,
    entrée), dans l'ordre où ils ont eu lieu.

    Un appel dont le résultat (`tool_result` de même `tool_use_id`) porte `is_error` est écarté.
    Si chaque appel porte un horodatage, l'ordre est celui des horodatages ; sinon celui des
    transcriptions données, chacune lue de haut en bas. Une ligne JSON illisible est sautée ; une
    transcription illisible lève.
    """
    appels: list[tuple[str | None, str | None, str, dict]] = []
    en_erreur: set[str] = set()
    for fichier in fichiers:
        for ligne in fichier.read_text(encoding="utf-8", errors="replace").splitlines():
            try:
                objet = json.loads(ligne)
            except json.JSONDecodeError:
                continue
            if not isinstance(objet, dict) or objet.get("type") not in ("assistant", "user"):
                continue
            contenu = (objet.get("message") or {}).get("content")
            if not isinstance(contenu, list):
                continue
            horodatage = objet.get("timestamp")
            for bloc in contenu:
                if not isinstance(bloc, dict):
                    continue
                if bloc.get("type") == "tool_result" and bloc.get("is_error") is True:
                    en_erreur.add(str(bloc.get("tool_use_id")))
                    continue
                if objet.get("type") != "assistant" or bloc.get("type") != "tool_use" or bloc.get("name") not in OUTILS_D_ECRITURE:
                    continue
                entree = bloc.get("input") or {}
                chemin = entree.get("file_path")
                if not chemin:
                    continue
                reel = os.path.realpath(os.path.join(cwd, chemin))
                identifiant = bloc.get("id")
                appels.append((horodatage if isinstance(horodatage, str) else None,
                               str(identifiant) if identifiant is not None else None, reel, entree))
    appels = [appel for appel in appels if appel[1] is None or appel[1] not in en_erreur]
    if appels and all(horodatage is not None for horodatage, _, _, _ in appels):
        appels.sort(key=lambda appel: appel[0])
    trouvees: dict[str, list[tuple[str | None, dict]]] = {}
    for horodatage, _, reel, entree in appels:
        trouvees.setdefault(reel, []).append((horodatage, entree))
    return trouvees


def en_secondes(horodatage: str | None) -> float | None:
    """Rend l'horodatage ISO 8601 donné (ex. `2026-11-29T14:35:12.345Z`) en secondes depuis
    l'époque Unix, ou None s'il est absent ou illisible. Sans fuseau, il est lu en UTC.
    """
    if not horodatage:
        return None
    try:
        moment = datetime.datetime.fromisoformat(horodatage.replace("Z", "+00:00"))
    except ValueError:
        return None
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=datetime.timezone.utc)
    return moment.timestamp()


def date_du_dernier_commit(chemin: str) -> int | None:
    """Rend la date de commit (secondes Unix) du dernier commit de son dépôt qui touche `chemin`,
    ou None s'il n'y en a aucun.
    """
    dossier, nom = os.path.split(chemin)
    resultat = lancer_git(dossier, "log", "-1", "--format=%ct", "--", nom)
    sortie = resultat.stdout.strip()
    if resultat.returncode != 0 or not sortie.isdigit():
        return None
    return int(sortie)


def apres_le_dernier_commit(chemin: str, appels: list[tuple[str | None, dict]]) -> list[dict]:
    """Rend les entrées des appels donnés postérieurs au dernier commit de `chemin` (voir
    `date_du_dernier_commit`) : horodatage ≥ date du commit + 1 s, une écriture de la même seconde
    comptant comme commitée. Un appel sans horodatage lisible est gardé ; sans commit, tous le sont.
    """
    date_commit = date_du_dernier_commit(chemin)
    gardees = []
    for horodatage, entree in appels:
        secondes = en_secondes(horodatage)
        if date_commit is None or secondes is None or secondes >= date_commit + 1:
            gardees.append(entree)
    return gardees


def dans_head(chemin: str) -> bool | None:
    """Rend True si `chemin` figure dans `HEAD` de son dépôt, False s'il est non suivi ou absent
    de `HEAD`, ou None s'il n'a rien de non commité.
    """
    dossier, nom = os.path.split(chemin)
    etat = lancer_git(dossier, "status", "--porcelain", "--untracked-files=all", "--", nom)
    if etat.returncode != 0 or not etat.stdout.strip():
        return None
    if etat.stdout.startswith("??"):
        return False
    return lancer_git(dossier, "cat-file", "-e", f"HEAD:./{nom}").returncode == 0


def a_commiter(entree: dict) -> dict[str, list[str]]:
    """Rend, par racine de worktree, les fichiers écrits hors du dépôt de la session, non commités,
    où la session a écrit après leur dernier commit (voir `apres_le_dernier_commit`) ; pour un
    fichier absent de `HEAD`, toutes ses écritures comptent. Un worktree du dépôt de la session
    compte comme ce dépôt.
    """
    cwd = entree.get("cwd") or os.getcwd()
    identite_session = identite_du_depot(cwd)
    par_depot: dict[str, list[str]] = {}
    for chemin, appels in ecritures(transcriptions(entree["transcript_path"]), cwd).items():
        if not os.path.isfile(chemin):
            continue
        dossier = os.path.dirname(chemin)
        identite = identite_du_depot(dossier)
        if identite is None or identite == identite_session:
            continue
        depot = racine_du_depot(dossier)
        suivi = dans_head(chemin)
        if depot is None or suivi is None:
            continue
        if not suivi or apres_le_dernier_commit(chemin, appels):
            par_depot.setdefault(depot, []).append(chemin)
    return par_depot


def raison(par_depot: dict[str, list[str]]) -> str:
    """Rend le message de blocage : les fichiers par dépôt, puis la consigne."""
    lignes = ["Cette session a écrit, hors de son dépôt, des fichiers encore non commités :"]
    for depot, fichiers in sorted(par_depot.items()):
        lignes.append(f"- dépôt {depot}")
        lignes += [f"  - {chemin}" for chemin in sorted(fichiers)]
    lignes += [
        "",
        "Lis le `git diff` de chaque fichier : il peut porter des lignes écrites par un autre. "
        "Propose à l'utilisateur de commiter les seules lignes de cette session, jamais le fichier "
        "entier sans les avoir vérifiées, et ne fais rien sans son accord. Si tu commites, suis "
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
