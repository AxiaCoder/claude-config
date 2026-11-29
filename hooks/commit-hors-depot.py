#!/usr/bin/env python3
"""Hook Stop : bloque l'arrêt une fois quand la session laisse, hors de son dépôt, des fichiers
non commités d'un autre dépôt git qu'elle a écrits.

Lit la transcription de la session et celles de ses sous-agents, relève les fichiers écrits par
des appels réussis de `Write`, `Edit` et `MultiEdit`, et ne garde que ceux d'un autre dépôt git
encore non commités. Chaque fichier est dit « commitable » si rejouer sur sa version de `HEAD`
les écritures postérieures à son dernier commit, ou à défaut toutes, redonne le fichier sur
disque ; sinon « partagé » si ses écritures postérieures à son dernier commit, rejouées sur
`HEAD`, en changent le contenu, ou si une ligne écrite par la session est sur disque et absente
de `HEAD` ; il est omis sinon (voir `etat_du_fichier`). Le hook ne commite ni ne pousse rien.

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


def fins_de_ligne_lf(texte: str) -> str:
    """Rend `texte` avec ses fins de ligne CRLF ramenées à LF."""
    return texte.replace("\r\n", "\n")


def rejouer(base: str, entrees: list[dict]) -> str:
    """Rend `base` après les appels `Write`, `Edit` et `MultiEdit` donnés, appliqués dans l'ordre.

    `Write` remplace tout le texte ; chaque edit remplace la première occurrence de `old_string`
    par `new_string`, ou toutes si `replace_all` est vrai. Un edit dont `old_string` est vide ou
    absent du texte courant est sauté. Fins de ligne ramenées à LF partout, avant le rejeu.
    """
    texte = fins_de_ligne_lf(base)
    for entree in entrees:
        if "content" in entree:
            texte = fins_de_ligne_lf(str(entree["content"]))
            continue
        edits = [entree] if "new_string" in entree else [e for e in entree.get("edits", []) if isinstance(e, dict)]
        for edit in edits:
            ancien = fins_de_ligne_lf(str(edit.get("old_string", "")))
            nouveau = fins_de_ligne_lf(str(edit.get("new_string", "")))
            if not ancien or ancien not in texte:
                continue
            texte = texte.replace(ancien, nouveau) if edit.get("replace_all") else texte.replace(ancien, nouveau, 1)
    return texte


def lignes_comparables(texte: str) -> list[str]:
    """Rend les lignes de `texte` sans son en-tête YAML initial (`---` … `---`, s'il est refermé),
    sans leurs blancs de fin et sans les lignes vides.
    """
    lignes = [ligne.rstrip() for ligne in fins_de_ligne_lf(texte).split("\n")]
    if lignes and lignes[0] == "---" and "---" in lignes[1:]:
        lignes = lignes[lignes.index("---", 1) + 1:]
    return [ligne for ligne in lignes if ligne]


def base_du_fichier(chemin: str) -> tuple[str, bool] | None:
    """Rend le contenu de `chemin` dans `HEAD` de son dépôt et True, ("", False) s'il est non suivi
    ou absent de `HEAD`, ou None s'il n'a rien de non commité.
    """
    dossier, nom = os.path.split(chemin)
    etat = lancer_git(dossier, "status", "--porcelain", "--untracked-files=all", "--", nom)
    if etat.returncode != 0 or not etat.stdout.strip():
        return None
    if etat.stdout.startswith("??"):
        return "", False
    commite = lancer_git(dossier, "show", f"HEAD:./{nom}")
    return (commite.stdout, True) if commite.returncode == 0 else ("", False)


def texte_comparable(texte: str) -> str:
    """Rend `texte` réduit à ses `lignes_comparables`, jointes par des sauts de ligne."""
    return "\n".join(lignes_comparables(texte))


def lignes_ecrites(entrees: list[dict]) -> list[str]:
    """Rend les lignes non vides, sans blancs de fin, du texte écrit par les appels donnés :
    `content` d'un `Write`, `new_string` d'un `Edit` ou de chaque edit d'un `MultiEdit`.
    """
    textes: list[str] = []
    for entree in entrees:
        if "content" in entree:
            textes.append(str(entree["content"]))
        elif "new_string" in entree:
            textes.append(str(entree["new_string"]))
        else:
            textes += [str(e.get("new_string", "")) for e in entree.get("edits", []) if isinstance(e, dict)]
    lignes = [ligne.rstrip() for texte in textes for ligne in fins_de_ligne_lf(texte).split("\n")]
    return [ligne for ligne in lignes if ligne]


def etat_du_fichier(chemin: str, base: str, recentes: list[dict], toutes: list[dict]) -> str | None:
    """Rend l'état de `chemin` d'après les écritures de la session, `base` étant sa version de
    `HEAD` ("" s'il en est absent) :

    - « commitable » si rejouer (voir `rejouer`) sur `base` les écritures `recentes` (postérieures
      au dernier commit, essayé seulement si la liste est non vide), ou à défaut `toutes`, redonne
      le fichier sur disque (comparaison par `lignes_comparables`) ;
    - sinon « partagé » si rejouer `recentes` sur `base` en change le contenu (comparaison par
      `lignes_comparables`), ou si une ligne écrite (voir `lignes_ecrites`) figure dans le texte
      du disque et pas dans celui de `base`, tous deux réduits par `texte_comparable` ;
    - sinon None : les écritures postérieures au dernier commit, s'il y en a, redonnent `base`,
      et aucune ligne écrite par la session n'est sur disque hors de `base`.
    """
    disque = pathlib.Path(chemin).read_text(encoding="utf-8", errors="replace")
    attendu = lignes_comparables(disque)
    for entrees in (recentes, toutes):
        if entrees and lignes_comparables(rejouer(base, entrees)) == attendu:
            return "commitable"
    texte_disque, texte_base = texte_comparable(disque), texte_comparable(base)
    recentes_changent_base = bool(recentes) and lignes_comparables(rejouer(base, recentes)) != lignes_comparables(base)
    if recentes_changent_base or any(
        ligne in texte_disque and ligne not in texte_base for ligne in lignes_ecrites(toutes)
    ):
        return "partagé"
    return None


def a_commiter(entree: dict) -> dict[str, list[tuple[str, str]]]:
    """Rend, par racine de worktree, les fichiers écrits hors du dépôt de la session et non
    commités, chacun avec son état. Un worktree du dépôt de la session compte comme ce dépôt.
    Un fichier dont `etat_du_fichier` rend None (écritures après son dernier commit absentes ou
    qui redonnent `HEAD`, et aucune ligne de la session sur disque hors de `HEAD`) n'est pas
    rendu ; pour un fichier absent de
    `HEAD`, sans dernier commit, toutes ses écritures comptent comme récentes.
    """
    cwd = entree.get("cwd") or os.getcwd()
    identite_session = identite_du_depot(cwd)
    par_depot: dict[str, list[tuple[str, str]]] = {}
    for chemin, appels in ecritures(transcriptions(entree["transcript_path"]), cwd).items():
        if not os.path.isfile(chemin):
            continue
        dossier = os.path.dirname(chemin)
        identite = identite_du_depot(dossier)
        if identite is None or identite == identite_session:
            continue
        depot = racine_du_depot(dossier)
        commite = base_du_fichier(chemin)
        if depot is None or commite is None:
            continue
        base, dans_head = commite
        toutes = [e for _, e in appels]
        recentes = apres_le_dernier_commit(chemin, appels) if dans_head else toutes
        etat = etat_du_fichier(chemin, base, recentes, toutes)
        if etat is not None:
            par_depot.setdefault(depot, []).append((chemin, etat))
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
