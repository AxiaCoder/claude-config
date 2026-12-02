#!/usr/bin/env python3
"""Hook Stop : bloque l'arrêt une fois quand la session laisse, hors de son dépôt, des fichiers
non commités d'un autre dépôt git qu'elle a écrits.

Lit la transcription de la session et celles de ses sous-agents, relève les fichiers écrits, à
n'importe quel moment, par des appels réussis de `Write`, `Edit` et `MultiEdit`, et ne garde que
ceux d'un autre dépôt git dont `git status` signale un changement non commité. Il ne cherche pas
qui a écrit quelle ligne : un fichier commité par la session puis modifié par un autre est listé
aussi, et le message demande de lire le `git diff` de chaque fichier pour ne proposer que les
lignes de la session. Le hook ne commite ni ne pousse rien.

Sortie toujours 0 ; toute erreur laisse passer l'arrêt sans rien écrire.
"""

from __future__ import annotations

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


def ecritures(fichiers: list[pathlib.Path], cwd: str) -> set[str]:
    """Rend les chemins résolus écrits par des appels réussis `Write`, `Edit` et `MultiEdit` dans
    les transcriptions données, un chemin relatif étant lu depuis `cwd`.

    Un appel dont le résultat (`tool_result` de même `tool_use_id`) porte `is_error` est écarté.
    Une ligne JSON illisible est sautée ; une transcription illisible lève.
    """
    appels: list[tuple[str | None, str]] = []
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
            for bloc in contenu:
                if not isinstance(bloc, dict):
                    continue
                if bloc.get("type") == "tool_result" and bloc.get("is_error") is True:
                    en_erreur.add(str(bloc.get("tool_use_id")))
                    continue
                if objet.get("type") != "assistant" or bloc.get("type") != "tool_use" or bloc.get("name") not in OUTILS_D_ECRITURE:
                    continue
                chemin = (bloc.get("input") or {}).get("file_path")
                if not chemin:
                    continue
                identifiant = bloc.get("id")
                appels.append((str(identifiant) if identifiant is not None else None,
                               os.path.realpath(os.path.join(cwd, chemin))))
    return {reel for identifiant, reel in appels if identifiant is None or identifiant not in en_erreur}


def non_commite(chemin: str) -> bool:
    """Rend True si `git status` signale un changement non commité sur `chemin`, non suivi compris."""
    dossier, nom = os.path.split(chemin)
    etat = lancer_git(dossier, "--literal-pathspecs", "status", "--porcelain", "--untracked-files=all", "--", nom)
    return etat.returncode == 0 and bool(etat.stdout.strip())


def a_commiter(entree: dict) -> dict[str, list[str]]:
    """Rend, par racine de worktree, les fichiers écrits par la session hors de son dépôt et non
    commités (voir `non_commite`), quel que soit le moment de l'écriture et même si un autre les a
    modifiés depuis. Un worktree du dépôt de la session compte comme ce dépôt.
    """
    cwd = entree.get("cwd") or os.getcwd()
    identite_session = identite_du_depot(cwd)
    par_depot: dict[str, list[str]] = {}
    for chemin in ecritures(transcriptions(entree["transcript_path"]), cwd):
        if not os.path.isfile(chemin):
            continue
        dossier = os.path.dirname(chemin)
        identite = identite_du_depot(dossier)
        if identite is None or identite == identite_session:
            continue
        depot = racine_du_depot(dossier)
        if depot is not None and non_commite(chemin):
            par_depot.setdefault(depot, []).append(chemin)
    return par_depot


def raison(par_depot: dict[str, list[str]]) -> str:
    """Rend le message de blocage : les fichiers par dépôt, puis la consigne de lire leur diff,
    qui peut porter des lignes d'un autre.
    """
    lignes = ["Cette session a écrit, hors de son dépôt, des fichiers encore non commités :"]
    for depot, fichiers in sorted(par_depot.items()):
        lignes.append(f"- dépôt {depot}")
        lignes += [f"  - {chemin}" for chemin in sorted(fichiers)]
    lignes += [
        "",
        "Lis le `git diff` de chaque fichier : il peut porter des lignes écrites par un autre, "
        "voire seulement celles-là. Propose à l'utilisateur de commiter les seules lignes de cette "
        "session, jamais le fichier entier sans les avoir vérifiées, et ne fais rien sans son "
        "accord. Si tu commites, suis les conventions de commit du dépôt cible, lues dans son "
        "`git log`. Ne pousse rien.",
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
